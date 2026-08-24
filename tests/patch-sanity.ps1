# tests/patch-sanity.ps1
#
# Sanity test for the install/uninstall patch logic. Replicates the relevant
# branches of Install-TokenSaver.ps1 and Uninstall-TokenSaver.ps1 in an
# isolated temp directory, then validates every resulting file with the same
# js-yaml@4 schema DSH loads at boot.
#
# Exit codes:
#   0  every case produces a parse-clean patch file
#   1  at least one case failed
#   2  missing prerequisites (PowerShell < 5 or no node)
#
# Usage (from the repo root):
#   pwsh -File tests/patch-sanity.ps1
#
# This script is intentionally cross-platform PowerShell; the same body runs
# under Windows PowerShell 5.1, PowerShell 7, and pwsh on Linux/macOS.

[CmdletBinding()]
param(
  [string]$RepoRoot = '',
  [string]$Profile = 'web',
  [switch]$Quiet
)

# Default the repo root to the directory two levels up from this script,
# supporting both Windows PowerShell 5 (no $PSScriptRoot) and pwsh 7.
if ($RepoRoot -eq '') {
  $scriptPath = $MyInvocation.MyCommand.Path
  if (-not $scriptPath) {
    # Hard fallback when launched via stdin / where $MyInvocation is empty.
    $scriptPath = Join-Path (Get-Location).Path 'tests\patch-sanity.ps1'
  }
  $RepoRoot = Split-Path -Parent (Split-Path -Parent $scriptPath)
}

if ($PSVersionTable.PSVersion.Major -lt 5) {
  Write-Error 'PowerShell 5 or newer is required.'
  exit 2
}

# Resolve the install-script snippet verbatim so the test cannot drift
# from production. We source the snippet from a sibling test fixture.
$snippet = Get-Content -LiteralPath (Join-Path $RepoRoot 'tests/fixtures/dsh-token-saver-entry.yml') -Raw
if (-not $snippet) {
  Write-Error "Missing tests/fixtures/dsh-token-saver-entry.yml — run from the repo root."
  exit 2
}
$snippet = $snippet.TrimEnd() + "`n"

# `node` must be on PATH. CI provides it; local dev usually does too.
$node = (Get-Command node -ErrorAction SilentlyContinue)
if ($null -eq $node) {
  Write-Error 'node is not on PATH; install Node 18+ before running this test.'
  exit 2
}

# `npm` is required to install js-yaml into the isolated test dir.
$npm = (Get-Command npm -ErrorAction SilentlyContinue)
if ($null -eq $npm) {
  Write-Error 'npm is not on PATH; install Node 18+ before running this test.'
  exit 2
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("dsh-token-saver-test-" + [Guid]::NewGuid().ToString('N'))
$tmpProfiles = Join-Path $tmp 'profiles' | Join-Path -ChildPath $Profile
$tmpNm = Join-Path $tmp 'node_modules'
New-Item -ItemType Directory -Path $tmpProfiles -Force | Out-Null
New-Item -ItemType Directory -Path $tmpNm -Force | Out-Null

# Install js-yaml@4 locally. Network access required; in offline CI, set
# NPM_CONFIG_OFFLINE=true and pre-populate the cache.
& npm install --silent --prefix $tmp 'js-yaml@4.1.0' 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
  Write-Error "npm install js-yaml@4 failed in $tmp (exit $LASTEXITCODE)."
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  exit 2
}

# Node verifier: write the result of parsing `argv[2]` into `argv[3]`.
$verifyJs = Join-Path $tmp 'verify.mjs'
$verifyOut = Join-Path $tmp 'verify-out.txt'
@'
import { readFileSync, writeFileSync } from 'node:fs'
import { argv } from 'node:process'
import * as yaml from 'js-yaml'
const out = []
try {
  const text = readFileSync(argv[2], 'utf8')
  const jsExprType = new yaml.Type('tag:yaml.org,2002:js', {
    kind: 'scalar',
    resolve: data => typeof data === 'string',
    construct: data => ({ __jsExpr: String(data) })
  })
  const schema = yaml.JSON_SCHEMA.extend(jsExprType)
  yaml.load(text, { schema })
  out.push('OK ' + argv[2])
} catch (e) {
  out.push('FAIL ' + argv[2] + ' :: ' + e.message)
  process.exitCode = 1
}
writeFileSync(argv[3], out.join('\n'))
'@ | Set-Content -LiteralPath $verifyJs -Encoding UTF8 -NoNewline

# Each case mirrors a real on-disk state the install script could encounter.
$cases = @(
  @{ Name = 'A_empty_to_block';     Path = (Join-Path $tmpProfiles 'cordis.patch.yml'); Start = '' },
  @{ Name = 'B_legacy_empty_flow';  Path = (Join-Path $tmp 'patchB.yml');               Start = '[]' },
  @{ Name = 'C_legacy_flow_wrapped';Path = (Join-Path $tmp 'patchC.yml');               Start = "[`n- id: someone`n  name: someone`n]" },
  @{ Name = 'D_existing_block';     Path = (Join-Path $tmp 'patchD.yml');               Start = "- id: foo`n  name: foo`n" }
)

# The flow wrapper detection regex used by both install and uninstall.
$flowEmpty = '(?ms)^\[\s*\]\s*$'
$flowWrapped = '(?ms)^\[\s*\n(.+?)\n\]\s*$'

function Apply-InstallTransform {
  param([string]$Existing, [string]$Snippet)
  $trimmed = $Existing.Trim()
  if ($trimmed -match $flowEmpty) {
    $Existing = ''
  } elseif ($trimmed -match $flowWrapped) {
    $Existing = $Matches[1] + "`n"
  }
  if ($Existing -match '(?m)^- id: dsh-token-saver\b') {
    $Existing = [regex]::Replace($Existing, '(?ms)^\- id: dsh-token-saver\b.*?(?=^-\s+id:|\Z)', $Snippet + "`n", 1)
  } else {
    if ($Existing -ne '' -and -not $Existing.EndsWith("`n`n")) {
      if ($Existing.EndsWith("`n")) { $Existing += "`n" } else { $Existing += "`n`n" }
    }
    $Existing += $Snippet + "`n"
  }
  return $Existing
}

function Apply-UninstallTransform {
  param([string]$Existing)
  $trimmed = $Existing.Trim()
  if ($trimmed -match $flowEmpty) { $trimmed = '' }
  elseif ($trimmed -match $flowWrapped) { $trimmed = $Matches[1] + "`n" }
  $Existing = $trimmed
  if ($Existing -match '(?m)^- id: dsh-token-saver\b') {
    $new = [regex]::Replace($Existing, '(?ms)^\- id: dsh-token-saver\b.*?(?=^-\s+id:|\Z)', '', 1)
    $new = [regex]::Replace($new, '\n{3,}', "`n`n")
    $new = $new.TrimEnd() + "`n"
    $Existing = $new
  }
  return $Existing
}

$failed = 0
$results = @()
foreach ($c in $cases) {
  Set-Content -LiteralPath $c.Path -Value $c.Start -Encoding UTF8 -NoNewline
  $before = Get-Content -LiteralPath $c.Path -Raw
  $after = Apply-InstallTransform -Existing $before -Snippet $snippet
  Set-Content -LiteralPath $c.Path -Value $after -Encoding UTF8

  & node $verifyJs $c.Path $verifyOut 2>&1 | Out-Null
  $line = (Get-Content -LiteralPath $verifyOut -Raw).Trim()
  $pass = $line.StartsWith('OK')
  if (-not $pass) { $failed += 1 }
  $results += [pscustomobject]@{ Case = $c.Name; Result = $line; Pass = $pass }

  if (-not $Quiet) {
    Write-Host ""
    Write-Host "=== $($c.Name) (start shape: $(if ($c.Start -eq '') { '(empty file)' } elseif ($c.Start.StartsWith('[')) { 'flow form' } else { 'block form' })) ===" -ForegroundColor Cyan
    Get-Content -LiteralPath $c.Path
    Write-Host "  -> $line"
  }

  # For case D (existing block) we ALSO verify the uninstall path: after
  # uninstall, the file should still parse cleanly and should NOT contain
  # dsh-token-saver.
  if ($c.Name -eq 'D_existing_block') {
    Set-Content -LiteralPath $c.Path -Value $c.Start -Encoding UTF8 -NoNewline
    $before = Get-Content -LiteralPath $c.Path -Raw
    $after = Apply-InstallTransform -Existing $before -Snippet $snippet
    Set-Content -LiteralPath $c.Path -Value $after -Encoding UTF8

    $uninstalled = Apply-UninstallTransform -Existing (Get-Content -LiteralPath $c.Path -Raw)
    Set-Content -LiteralPath $c.Path -Value $uninstalled -Encoding UTF8

    & node $verifyJs $c.Path $verifyOut 2>&1 | Out-Null
    $unLine = (Get-Content -LiteralPath $verifyOut -Raw).Trim()
    $unPass = $unLine.StartsWith('OK') -and -not ($uninstalled -match '(?m)^- id: dsh-token-saver\b')
    if (-not $unPass) { $failed += 1 }
    $results += [pscustomobject]@{ Case = 'D_uninstall_round_trip'; Result = $unLine; Pass = $unPass }
    if (-not $Quiet) {
      Write-Host "  -> uninstall round-trip: $unLine"
    }
  }
}

# Cleanup
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue

# Summary
Write-Host ""
Write-Host "=== Summary ===" -ForegroundColor Cyan
foreach ($r in $results) {
  $tag = if ($r.Pass) { 'PASS' } else { 'FAIL' }
  $color = if ($r.Pass) { 'Green' } else { 'Red' }
  Write-Host ("  [{0}] {1} :: {2}" -f $tag, $r.Case, $r.Result) -ForegroundColor $color
}
if ($failed -gt 0) {
  Write-Host ("{0} case(s) failed." -f $failed) -ForegroundColor Red
  exit 1
}
Write-Host "All cases parsed cleanly." -ForegroundColor Green
exit 0
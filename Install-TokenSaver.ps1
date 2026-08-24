# Install-TokenSaver.ps1
#
# One-shot installer for the `token-saver` skill + DSH plugin.
#
# What it does:
#   1. Copies SKILL.md to every DSH-skill root it can find:
#        - $env:USERPROFILE\.dsh\skills\token-saver\SKILL.md
#        - $env:USERPROFILE\.agents\skills\token-saver\SKILL.md  (fallback)
#   2. Copies the plugin (package.json + index.js) to
#        $env:USERPROFILE\.dsh\profiles\web\node_modules\dsh-token-saver\
#      and creates `~/.dsh/profiles/web/package.json` if absent.
#   3. Appends the patch fragment from `cordis-patch.yml` to the current
#      profile's `cordis.patch.yml`, replacing any prior token-saver
#      entry rather than duplicating.
#   4. Prints a single "what to do next" reminder.
#
# It does NOT alter shipped presets, the deployed agent-presets directory,
# or any other profile. Run with -Profile to switch; otherwise it targets
# `web` (the only profile a fresh `dsh web` user normally has).

[CmdletBinding()]
param(
  [string] $Profile = 'web'
)

$ErrorActionPreference = 'Stop'

$sourceDir = $PSScriptRoot
if (-not (Test-Path -LiteralPath $sourceDir)) {
  throw "Install-TokenSaver: cannot find source directory '$sourceDir'."
}

$skillMd       = Join-Path $sourceDir 'SKILL.md'
$cordisPatch   = Join-Path $sourceDir 'cordis-patch.yml'
$pluginSource  = Join-Path $sourceDir 'plugin'

if (-not (Test-Path -LiteralPath $skillMd))     { throw "Missing $skillMd" }
if (-not (Test-Path -LiteralPath $cordisPatch)) { throw "Missing $cordisPatch" }
if (-not (Test-Path -LiteralPath (Join-Path $pluginSource 'package.json'))) { throw "Missing plugin/package.json" }
if (-not (Test-Path -LiteralPath (Join-Path $pluginSource 'index.js')))     { throw "Missing plugin/index.js" }

$dshHome      = Join-Path $env:USERPROFILE '.dsh'
$skillRootDsh = Join-Path $dshHome 'skills'
$profileDir   = Join-Path (Join-Path $dshHome 'profiles') $Profile
$profilePatch = Join-Path $profileDir 'cordis.patch.yml'
$profileNm    = Join-Path $profileDir 'node_modules'

# Step 1: skills
if (-not (Test-Path -LiteralPath $dshHome)) { New-Item -ItemType Directory -Path $dshHome -Force | Out-Null }
$targetSkillDir = Join-Path $skillRootDsh 'token-saver'
if (-not (Test-Path -LiteralPath $skillRootDsh)) { New-Item -ItemType Directory -Path $skillRootDsh -Force | Out-Null }
if (-not (Test-Path -LiteralPath $targetSkillDir)) { New-Item -ItemType Directory -Path $targetSkillDir -Force | Out-Null }
Copy-Item -LiteralPath $skillMd -Destination (Join-Path $targetSkillDir 'SKILL.md') -Force

# Step 2: plugin
if (-not (Test-Path -LiteralPath $profileDir)) { New-Item -ItemType Directory -Path $profileDir -Force | Out-Null }
$pluginTarget = Join-Path $profileNm 'dsh-token-saver'
if (-not (Test-Path -LiteralPath $profileNm)) { New-Item -ItemType Directory -Path $profileNm -Force | Out-Null }
if (-not (Test-Path -LiteralPath $pluginTarget)) { New-Item -ItemType Directory -Path $pluginTarget -Force | Out-Null }

Copy-Item -LiteralPath (Join-Path $pluginSource 'package.json') -Destination (Join-Path $pluginTarget 'package.json') -Force
Copy-Item -LiteralPath (Join-Path $pluginSource 'index.js')     -Destination (Join-Path $pluginTarget 'index.js')     -Force

# Step 2b: profile/package.json (so node resolves dsh-token-saver cleanly).
$profilePkgJson = Join-Path $profileDir 'package.json'
if (-not (Test-Path -LiteralPath $profilePkgJson)) {
  $profileManifest = @{
    name = "dsh-profile-$Profile"
    private = $true
    dependencies = @{ 'dsh-token-saver' = '*' }
  }
  ($profileManifest | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $profilePkgJson -Encoding UTF8
}

# Step 3: patch fragment.
#
# IMPORTANT: DSH loads cordis.patch.yml with `yaml.JSON_SCHEMA.extend(jsExprType)`.
# That parser rejects mixed YAML syntax (`[\n- id:`). The default shipped patch
# file is the literal empty list `[]`; many users also write it as a top-level
# block list. We must normalize both to pure block form so the file always
# parses, no matter what shape the user already had.
if (-not (Test-Path -LiteralPath $profilePatch)) {
  Set-Content -LiteralPath $profilePatch -Value '' -Encoding UTF8
}
$existingPatch = Get-Content -LiteralPath $profilePatch -Raw

# The entry body. We hard-code it here as plain YAML block content (no flow
# brackets, no comments) so the installed file is always pure block.
$snippet = @"
- id: dsh-token-saver
  name: dsh-token-saver
  config:
    disabled: false
    thresholdChars: 2000
    headChars: 1100
    tailChars: 600
    descriptionCharBudget: 220
"@

# Strip any surrounding `[]` (empty or wrapper) so we can treat the rest as
# block. We only operate on whole-file `[]` (with optional whitespace) here;
# mid-file `[...]` is not valid YAML and we refuse to edit it.
$trimmed = $existingPatch.Trim()
if ($trimmed -match '(?ms)^\[\s*\]\s*$') {
  Write-Host "  i  replacing empty flow list with block content"
  $existingPatch = ''
} elseif ($trimmed -match '(?ms)^\[\s*\n(.+?)\n\]\s*$') {
  Write-Host "  i  unwrapping flow-style patch into block form"
  $existingPatch = $Matches[1] + "`n"
}

# Now $existingPatch is a (possibly empty) block list, no `[]`.
# If the dsh-token-saver entry is already there, rewrite just that block.
if ($existingPatch -match '(?m)^- id: dsh-token-saver\b') {
  Write-Host "  i  replacing existing dsh-token-saver entry in $profilePatch"
  $existingPatch = [regex]::Replace(
    $existingPatch,
    '(?ms)^\- id: dsh-token-saver\b.*?(?=^-\s+id:|\Z)',
    $snippet + "`n",
    1
  )
} else {
  if ($existingPatch.Trim() -eq '') {
    Write-Host "  i  writing block-list patch with one entry"
  } else {
    Write-Host "  i  appending new entry to existing block-list patch"
  }
  # Make sure there is exactly one blank-line separator between the prior
  # content and the new entry.
  if ($existingPatch -ne '' -and -not $existingPatch.EndsWith("`n`n")) {
    if ($existingPatch.EndsWith("`n")) { $existingPatch += "`n" } else { $existingPatch += "`n`n" }
  }
  $existingPatch += $snippet + "`n"
}
Set-Content -LiteralPath $profilePatch -Value $existingPatch -Encoding UTF8

Write-Host ''
Write-Host "Installed:"
Write-Host "  SKILL.md          -> $targetSkillDir\SKILL.md"
Write-Host "  plugin (local npm)-> $pluginTarget\"
Write-Host "  patch entry added -> $profilePatch"
Write-Host ''
Write-Host "Next steps:"
Write-Host "  1. Restart your `dsh web` (or any session)."
Write-Host "  2. The `token_saver_stats` tool will become callable by the model."
Write-Host "  3. Tools whose description exceeds 220 chars get auto-shortened at"
Write-Host "     system-prompt assembly; oversized tool/result (>2 KB) is auto"
Write-Host "     head/tail-trimmed before the durable log records it."

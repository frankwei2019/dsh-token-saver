# Uninstall-TokenSaver.ps1
#
# Reverse of Install-TokenSaver.ps1. Removes:
#   - $DSH_HOME/skills/token-saver/ (the SKILL.md mirror)
#   - $DSH_HOME/profiles/<profile>/node_modules/dsh-token-saver/ (the plugin)
#   - the `dsh-token-saver` entry from cordis.patch.yml
#   - the auto-generated profile package.json dependency, if present
#
# Does NOT touch any shipped presets or any other DSH-managed path.

[CmdletBinding()]
param(
  [string] $Profile = 'web'
)

$ErrorActionPreference = 'Stop'

$dshHome      = Join-Path $env:USERPROFILE '.dsh'
$profileDir   = Join-Path (Join-Path $dshHome 'profiles') $Profile
$profilePatch = Join-Path $profileDir 'cordis.patch.yml'
$skillDir     = Join-Path (Join-Path $dshHome 'skills') 'token-saver'
$pluginDir    = Join-Path (Join-Path $profileDir 'node_modules') 'dsh-token-saver'
$profilePkg   = Join-Path $profileDir 'package.json'

# 1. remove the skill mirror
if (Test-Path -LiteralPath $skillDir) {
  Remove-Item -LiteralPath $skillDir -Recurse -Force
  Write-Host "  i  removed $skillDir"
}

# 2. remove the plugin
if (Test-Path -LiteralPath $pluginDir) {
  Remove-Item -LiteralPath $pluginDir -Recurse -Force
  Write-Host "  i  removed $pluginDir"
}

# 3. remove the entry from the patch file.
#
# The installed file is pure block syntax, but we may also encounter older
# releases that wrote mixed flow + block (`[\n- id:`); refuse to leave that
# pattern behind. Strip any leading `[]` wrapper first.
if (Test-Path -LiteralPath $profilePatch) {
  $text = Get-Content -LiteralPath $profilePatch -Raw
  # Unwrap a whole-file flow wrapper so the rest is purely block content.
  if ($text.Trim() -match '(?ms)^\[\s*\n(.+?)\n\]\s*$') {
    $text = $Matches[1] + "`n"
  }
  if ($text -match '(?ms)^\- id: dsh-token-saver\b.*?(?=^-\s+id:|\Z)') {
    $new = [regex]::Replace($text, '(?ms)^\- id: dsh-token-saver\b.*?(?=^-\s+id:|\Z)', '', 1)
    # Collapse any leftover blank lines we created by the removal.
    $new = [regex]::Replace($new, '\n{3,}', "`n`n")
    $new = $new.TrimEnd() + "`n"
    Set-Content -LiteralPath $profilePatch -Value $new -Encoding UTF8
    Write-Host "  i  removed the dsh-token-saver entry from $profilePatch"
  }
}

# 4. remove the auto-added dependency from profile package.json (if any)
if (Test-Path -LiteralPath $profilePkg) {
  try {
    $pkg = Get-Content -LiteralPath $profilePkg -Raw | ConvertFrom-Json
    if ($pkg.dependencies.PSObject.Properties.Name -contains 'dsh-token-saver') {
      $pkg.dependencies.PSObject.Properties.Remove('dsh-token-saver')
      if ($pkg.dependencies.PSObject.Properties.Count -eq 0) {
        $pkg | Select-Object -Property * -ExcludeProperty dependencies | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $profilePkg -Encoding UTF8
      } else {
        $pkg | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $profilePkg -Encoding UTF8
      }
      Write-Host "  i  removed dsh-token-saver from profile package.json"
    }
  } catch {}
}

Write-Host ''
Write-Host "Uninstalled. Restart your `dsh web` to drop the live Plugin instance."

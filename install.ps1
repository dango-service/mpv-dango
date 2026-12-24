$ErrorActionPreference = "Stop"

$RepoDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$MpvConfigDir = Join-Path $env:APPDATA "mpv"
$ScriptsDir = Join-Path $MpvConfigDir "scripts"
$OptsDir = Join-Path $MpvConfigDir "script-opts"
$TargetPluginDir = Join-Path $ScriptsDir "dango"
$ConfPath = Join-Path $OptsDir "dango.conf"

New-Item -ItemType Directory -Force -Path $ScriptsDir, $OptsDir | Out-Null

if (Test-Path $TargetPluginDir) {
    Remove-Item -Recurse -Force $TargetPluginDir
}
Copy-Item -Recurse -Force (Join-Path $RepoDir "scripts\dango") $TargetPluginDir

if (-not (Test-Path $ConfPath)) {
    Copy-Item (Join-Path $RepoDir "script-opts\dango.conf.example") $ConfPath
    Write-Host "Created $ConfPath - edit server_url and api_key."
} else {
    Write-Host "Kept existing $ConfPath"
}

Write-Host "Installed mpv-dango to $TargetPluginDir"

$ErrorActionPreference = "Stop"

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
}

$Repo = if ($env:MPV_DANGO_REPO) { $env:MPV_DANGO_REPO } else { "dango-service/mpv-dango" }
$Ref = if ($env:MPV_DANGO_REF) { $env:MPV_DANGO_REF } else { "HEAD" }
$BaseUrl = if ($env:MPV_DANGO_BASE_URL) { $env:MPV_DANGO_BASE_URL.TrimEnd("/") } else { "https://raw.githubusercontent.com/$Repo/$Ref" }
$MpvConfigDir = if ($env:MPV_CONFIG_DIR) { $env:MPV_CONFIG_DIR } else { Join-Path $env:APPDATA "mpv" }
$ScriptsDir = Join-Path $MpvConfigDir "scripts"
$OptsDir = Join-Path $MpvConfigDir "script-opts"
$TargetPluginDir = Join-Path $ScriptsDir "dango"
$ConfPath = Join-Path $OptsDir "dango.conf"

$ScriptPath = $MyInvocation.MyCommand.Path
$RepoDir = if (-not [string]::IsNullOrEmpty($ScriptPath)) { Split-Path -Parent $ScriptPath } else { "" }

New-Item -ItemType Directory -Force -Path $ScriptsDir, $OptsDir | Out-Null

$LocalPlugin = if ($RepoDir) { Join-Path $RepoDir "scripts\dango" } else { "" }
$LocalConf = if ($RepoDir) { Join-Path $RepoDir "script-opts\dango.conf.example" } else { "" }

if ($LocalPlugin -and (Test-Path (Join-Path $LocalPlugin "main.lua")) -and (Test-Path $LocalConf)) {
    if (Test-Path $TargetPluginDir) {
        Remove-Item -Recurse -Force $TargetPluginDir
    }
    Copy-Item -Recurse -Force $LocalPlugin $TargetPluginDir

    if (-not (Test-Path $ConfPath)) {
        Copy-Item $LocalConf $ConfPath
        Write-Host "Created $ConfPath - edit server_url and api_key."
    } else {
        Write-Host "Kept existing $ConfPath"
    }
} else {
    $TmpDir = Join-Path ([IO.Path]::GetTempPath()) ("mpv-dango-" + [Guid]::NewGuid().ToString("N"))
    $StagePluginDir = Join-Path $TmpDir "dango"
    $StageConfPath = $null

    try {
        New-Item -ItemType Directory -Force -Path $StagePluginDir | Out-Null
        Write-Host "Downloading mpv-dango from $BaseUrl ..."

        foreach ($File in @("main.lua", "dango_parser.lua", "dango_sidecar.lua", "dango_queue.lua")) {
            Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/scripts/dango/$File" -OutFile (Join-Path $StagePluginDir $File)
        }

        if (-not (Test-Path $ConfPath)) {
            $StageConfPath = Join-Path $TmpDir "dango.conf"
            Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/script-opts/dango.conf.example" -OutFile $StageConfPath
        }

        if (Test-Path $TargetPluginDir) {
            Remove-Item -Recurse -Force $TargetPluginDir
        }
        Copy-Item -Recurse -Force $StagePluginDir $TargetPluginDir

        if ($StageConfPath) {
            Copy-Item $StageConfPath $ConfPath
            Write-Host "Created $ConfPath - edit server_url and api_key."
        } else {
            Write-Host "Kept existing $ConfPath"
        }
    } finally {
        if (Test-Path $TmpDir) {
            Remove-Item -Recurse -Force $TmpDir
        }
    }
}

if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) {
    Write-Warning "curl.exe was not found in PATH. mpv-dango requires curl (preinstalled on Windows 10/11)."
}

Write-Host "Installed mpv-dango to $TargetPluginDir"

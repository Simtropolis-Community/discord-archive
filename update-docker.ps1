$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "Read-EnvFile.ps1")
$envFile = Join-Path $PSScriptRoot ".env"
$config = Read-EnvFile -Path $envFile
foreach ($name in @("ShhHost", "KeyPath", "ComposeDir")) {
    if (-not $config.ContainsKey($name) -or [string]::IsNullOrWhiteSpace($config[$name])) {
        throw "Missing or empty '$name' setting in $envFile"
    }
}

$ShhHost = $config["ShhHost"]
$KeyPath = [Environment]::ExpandEnvironmentVariables($config["KeyPath"])
$ComposeDir = $config["ComposeDir"]

$remoteCommand = @"
cd '$ComposeDir' && sudo docker compose restart frontend-public && sudo docker compose restart frontend-nam-internal
"@

ssh -i $KeyPath -t $ShhHost $remoteCommand
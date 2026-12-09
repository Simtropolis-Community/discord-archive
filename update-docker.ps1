$ErrorActionPreference = "Stop"

. (Join-Path (pwd).Path "read-env.ps1")
$envFile = Join-Path (pwd).Path ".env"
$config = Read-EnvFile -Path $envFile
foreach ($name in @("SshHost", "KeyPath")) {
    if (-not $config.ContainsKey($name) -or [string]::IsNullOrWhiteSpace($config[$name])) {
        throw "Missing or empty '$name' setting in $envFile"
    }
}

$SshHost = $config["SshHost"]
$KeyPath = [Environment]::ExpandEnvironmentVariables($config["KeyPath"])
$remoteCommand = "sudo docker restart discord-frontend-public-1 discord-frontend-nam-internal-1"

ssh -i $KeyPath -t $SshHost $remoteCommand
if ($LASTEXITCODE -ne 0) {
    throw "Remote Docker restart failed (SSH exit code: $LASTEXITCODE)"
}
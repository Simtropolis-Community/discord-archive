# Discord incremental backup script

param(
    [Parameter(Mandatory=$true, Position=0)]
    [string]$ExportsDir
)

. (Join-Path $PSScriptRoot "Read-EnvFile.ps1")
$envFile = Join-Path $PSScriptRoot ".env"
$config = Read-EnvFile -Path $envFile

foreach ($name in @("Token", "CliPath")) {
    if (-not $config.ContainsKey($name) -or [string]::IsNullOrWhiteSpace($config[$name])) {
        throw "Missing or empty '$name' setting in $envFile"
    }
}

$Token = $config["Token"]
$CliPath = $config["CliPath"]

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Web.Extensions

# Read the last 512 KB from the end of the file to avoid OOM on huge files. Messages are ordered, so the last message's "id" field is near the end.
# Use a stream instead of powershell read file or ConvertFrom-Json commands because of the very large file sizes exceed limits for those functions.
function Get-LastMessageId([string]$path) {
    $stream = [System.IO.File]::OpenRead($path)
    try {
        $readSize = [Math]::Min(524288, $stream.Length)
        $stream.Seek(-$readSize, [System.IO.SeekOrigin]::End) | Out-Null
        $buf = New-Object byte[] $readSize
        $stream.Read($buf, 0, $readSize) | Out-Null
    } finally {
        $stream.Dispose()
    }
    $tail = [System.Text.Encoding]::UTF8.GetString($buf)

    # Find message-level IDs only: in DCE JSON every message object starts with "id" immediately
    # followed by "type", distinguishing them from author/role/attachment/embed IDs which use
    # "name" or "url" as the next field.  Using any non-message ID (e.g. a recently-registered
    # user's snowflake) as --after would be newer than real messages and return zero results.
    $ids = [regex]::Matches($tail, '"id"\s*:\s*"(\d{17,20})"\s*,\s*"type"\s*:') | ForEach-Object { $_.Groups[1].Value }
    if (-not $ids) { return $null }

    $maxId = '0'
    foreach ($id in $ids) {
        if ([uint64]$id -gt [uint64]$maxId) { $maxId = $id }
    }
    return $maxId
}

function Get-MessageCount([string]$path) {
    $stream = [System.IO.File]::OpenRead($path)
    try {
        $readSize = [Math]::Min(1024, $stream.Length)
        $stream.Seek(-$readSize, [System.IO.SeekOrigin]::End) | Out-Null
        $buf = New-Object byte[] $readSize
        $stream.Read($buf, 0, $readSize) | Out-Null
    } finally {
        $stream.Dispose()
    }

    $match = [regex]::Match([System.Text.Encoding]::UTF8.GetString($buf), '"messageCount"\s*:\s*(\d+)')
    if ($match.Success) { return [int]$match.Groups[1].Value }
    return $null
}

$tempDir = Join-Path $ExportsDir "_incr_temp"
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

$jsonFiles = Get-ChildItem $ExportsDir -Filter "*.json"

foreach ($file in $jsonFiles) {
    if ($file.Name -notmatch '\[(\d+)\]\.json$') {
        # Silently skip incremental files we created; warn on truly unrecognised files
        if ($file.Name -notmatch '-incr-') {
            Write-Warning "Skipping $($file.Name) - no channel ID found"
        }
        continue
    }
    $channelId = $Matches[1]

    Write-Host $("=" * 100)
    Write-Host $file.Name -ForegroundColor Cyan

    # Scan the base file AND any existing incremental files for this channel to find the
    # true last message ID.  -Filter uses Windows simple-glob (no [ ] special meaning).
    Write-Host "  > Finding last message ID..."
    $lastId = '0'
    $channelFiles = Get-ChildItem $ExportsDir -Filter "*[$channelId]*.json" |
                    Where-Object { -not $_.PSIsContainer }
    foreach ($cf in $channelFiles) {
        $id = Get-LastMessageId $cf.FullName
        if ($id -and [uint64]$id -gt [uint64]$lastId) { $lastId = $id }
    }

    if ($lastId -eq '0') {
        Write-Warning "  > No messages found, skipping"
        continue
    }

    Write-Host "  > Last message ID: $lastId"

    $includeThreads = if ($channelId -eq '1109216796688535582') { 'all' } else { 'none' } # include threads only for the programming channel

    # Export into a per-run temp directory. A template token is required once threads expand
    # the export to multiple channels.
    $baseName   = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
    $timestamp  = Get-Date -Format 'yyyyMMdd-HHmmss'
    $incrName   = "$baseName-incr-$timestamp"
    $runTempDir = Join-Path $tempDir $incrName
    $tempOut    = Join-Path $runTempDir "$incrName-%c.json"

    New-Item -ItemType Directory -Path $runTempDir -Force | Out-Null

    Write-Host "  > Fetching new messages after $lastId ..."
    & $CliPath export -t $Token -f Json -o $tempOut --media --reuse-media --fuck-russia -c $channelId --include-threads $includeThreads --after $lastId

    $jsonOutputs = Get-ChildItem -LiteralPath $runTempDir -File -Filter "*.json" -ErrorAction SilentlyContinue
    if (-not $jsonOutputs) {
        if ([System.IO.Directory]::Exists($runTempDir)) { [System.IO.Directory]::Delete($runTempDir, $true) }
        Write-Host "  > No new messages (no output file created)." -ForegroundColor Yellow
        continue
    }

    $msgCount = 0
    foreach ($jsonOutput in $jsonOutputs) {
        $count = Get-MessageCount $jsonOutput.FullName
        if ($null -ne $count) { $msgCount += $count }
    }

    if ($msgCount -eq 0) {
        if ([System.IO.Directory]::Exists($runTempDir)) { [System.IO.Directory]::Delete($runTempDir, $true) }
        Write-Host "  > No new messages." -ForegroundColor Yellow
        continue
    }

    # Move the incremental outputs (and any media folders) directly into the exports directory.
    # DCE detects new files automatically and merges them by channel ID in its database - no cache clearing or container restart needed.
    foreach ($item in Get-ChildItem -LiteralPath $runTempDir -Force) {
        Move-Item -LiteralPath $item.FullName -Destination $ExportsDir
    }

    [System.IO.Directory]::Delete($runTempDir, $true)

    Write-Host "  > $msgCount new message(s) found."
    Write-Host "  > Saved $($jsonOutputs.Count) file(s)." -ForegroundColor Green
    Write-Host "  > Saved $incrName" -ForegroundColor Green
}

[System.IO.Directory]::Delete($tempDir, $true)
Write-Host ""
Write-Host "Finished updating all channels." -ForegroundColor Cyan

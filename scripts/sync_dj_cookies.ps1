<#
.SYNOPSIS
  Syncs fresh YouTube cookies from your local browser to the Forge DJ VPS.
  Can be run manually or scheduled via Windows Task Scheduler (e.g. every 6 hours).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\sync_dj_cookies.ps1 -Browser firefox
#>
param(
    [ValidateSet("firefox", "chrome", "edge", "brave")]
    [string]$Browser = "firefox",
    [string]$SshHost = "ubuntu@51.161.180.242"
)

$ErrorActionPreference = "Stop"
$tmpFile = Join-Path $env:TEMP "forge-dj-cookies.txt"

if (-not (Get-Command yt-dlp -ErrorAction SilentlyContinue)) {
    Write-Error "yt-dlp is not installed on this PC. Install with: winget install yt-dlp.yt-dlp"
    exit 1
}

Write-Host "[ForgeDJ Sync] Exporting fresh YouTube cookies from $Browser..."
& yt-dlp --cookies-from-browser $Browser --cookies $tmpFile --skip-download "https://www.youtube.com/watch?v=dQw4w9WgXcQ" | Out-Null

if (-not (Test-Path $tmpFile) -or ((Get-Item $tmpFile).Length -lt 200)) {
    Write-Error "Cookie export failed (close $Browser if using Chrome/Edge, or use -Browser firefox)."
    exit 1
}

Write-Host "[ForgeDJ Sync] Uploading to ${SshHost}:/etc/forge-dj-cookies.txt ..."
& scp $tmpFile "${SshHost}:/tmp/forge-dj-cookies.txt"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

& ssh $SshHost "sudo mv /tmp/forge-dj-cookies.txt /etc/forge-dj-cookies.txt && sudo chmod 644 /etc/forge-dj-cookies.txt"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
Write-Host "[ForgeDJ Sync] Done! VPS cookies refreshed."

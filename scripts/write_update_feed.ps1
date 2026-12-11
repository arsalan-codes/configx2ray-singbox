# Generates dist/app-update.json for the in-app updater.
#
# The feed only advertises artifacts that already exist locally. Upload them to
# the matching GitHub release tag before publishing the feed, otherwise the app
# will report a download failure.
param(
    [string]$Version = "0.6.1",
    [string]$Tag = "app-v0.6.1",
    [string]$Repo = "arsalan-codes/configx2ray-singbox",
    [string]$Minimum = "0.5.0",
    [string]$Apk = "",
    [string]$Zip = "",
    [string]$NotesFa = "رفع باگ‌های اتصال و بروزرسانی: اتصال خودکار پایدار در اولین اجرا، لغو اتصال در حال اتصال، بررسی مجدد SHA-256 فایل ذخیره‌شده و تلاش دوباره پس از خطای بررسی نسخه.",
    [string]$NotesEn = "Connection and updater fixes: reliable first-launch auto-connect, cancellable connects, re-verified cached archives and retry after failed update checks.",
    [string]$Out = "dist/app-update.json"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not $Apk) { $Apk = Join-Path $root "app/release/DoomVpn-$Version.apk" }
if (-not $Zip) { $Zip = Join-Path $root "app/release/DoomVpn-$Version-windows-x64.zip" }
$outPath = if ([IO.Path]::IsPathRooted($Out)) { $Out } else { Join-Path $root $Out }

function Get-Artifact([string]$Path, [string]$AssetName) {
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Missing artifact: $Path"
    }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -le 0) { throw "Empty artifact: $Path" }
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    return [ordered]@{
        url    = "https://github.com/$Repo/releases/download/$Tag/$AssetName"
        sha256 = $hash
        size   = [long]$item.Length
    }
}

$android = Get-Artifact $Apk "DoomVpn-$Version.apk"
$windows = Get-Artifact $Zip "DoomVpn-$Version-windows-x64.zip"

$feed = [ordered]@{
    schema_version     = 1
    latest             = $Version
    minimum_supported  = $Minimum
    published_at       = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    release_url        = "https://github.com/$Repo/releases/tag/$Tag"
    notes_fa           = $NotesFa
    notes_en           = $NotesEn
    platforms          = [ordered]@{
        android = $android
        windows = $windows
    }
}

$json = $feed | ConvertTo-Json -Depth 5
$directory = Split-Path -Parent $outPath
if (-not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory | Out-Null
}
# UTF-8 without BOM: the Dart parser must see '{' as the first character.
[IO.File]::WriteAllText($outPath, $json, [Text.UTF8Encoding]::new($false))

Write-Output "Wrote $outPath"
Write-Output "  android $($android.size) bytes $($android.sha256)"
Write-Output "  windows $($windows.size) bytes $($windows.sha256)"

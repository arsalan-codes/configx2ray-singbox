# Generates dist/app-update.json for the in-app updater.
#
# The feed only advertises artifacts that already exist locally. Upload them to
# the matching GitHub release tag before publishing the feed, otherwise the app
# will report a download failure.
param(
    [string]$Version = "0.6.3",
    [string]$Tag = "app-v0.6.3",
    [string]$Repo = "arsalan-codes/configx2ray-singbox",
    [string]$Minimum = "0.5.0",
    [string]$Apk = "",
    [string]$ApkArm64 = "",
    [string]$ApkArmV7 = "",
    [string]$ApkX64 = "",
    [string]$Zip = "",
    [string]$NotesFa = "مدیریت واقعی سرورها: حذف نسخه‌های تکراری، پینگ از مسیر خود سرور، سنجش سرعت واقعی و انتخاب بهترین سرور در حالت خودکار، بهینه‌سازی مصرف باتری و اصلاح نمایش دانلود/آپلود.",
    [string]$NotesEn = "Real server management: duplicate nodes collapsed, per-node latency through the proxy, measured throughput, best-node automatic mode, battery optimisations and a fixed download/upload meter.",
    [string]$Out = "dist/app-update.json"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not $Apk) { $Apk = Join-Path $root "app/release/DoomVpn-$Version.apk" }
if (-not $Zip) { $Zip = Join-Path $root "app/release/DoomVpn-$Version-windows-x64.zip" }
if (-not $ApkArm64) { $ApkArm64 = Join-Path $root "app/release/DoomVpn-$Version-arm64-v8a.apk" }
if (-not $ApkArmV7) { $ApkArmV7 = Join-Path $root "app/release/DoomVpn-$Version-armeabi-v7a.apk" }
if (-not $ApkX64) { $ApkX64 = Join-Path $root "app/release/DoomVpn-$Version-x86_64.apk" }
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

$android = $null
$windows = Get-Artifact $Zip "DoomVpn-$Version-windows-x64.zip"
$lines = @()
if (Test-Path -LiteralPath $Apk) {
    $android = Get-Artifact $Apk "DoomVpn-$Version.apk"
    $lines += "  android $($android.size) bytes $($android.sha256)"
}

# Per-ABI splits are optional: a phone then downloads ~100 MB instead of the
# ~300 MB universal APK, and a 100 MB upload is far less likely to time out.
$platforms = [ordered]@{}
if ($null -ne $android) { $platforms.android = $android }

if (Test-Path -LiteralPath $ApkArm64) {
    $platforms.android_arm64 = Get-Artifact $ApkArm64 "DoomVpn-$Version-arm64-v8a.apk"
    $lines += "  android_arm64 $($platforms.android_arm64.size) bytes $($platforms.android_arm64.sha256)"
}
if (Test-Path -LiteralPath $ApkArmV7) {
    $platforms.android_armv7 = Get-Artifact $ApkArmV7 "DoomVpn-$Version-armeabi-v7a.apk"
    $lines += "  android_armv7 $($platforms.android_armv7.size) bytes $($platforms.android_armv7.sha256)"
}
if (Test-Path -LiteralPath $ApkX64) {
    $platforms.android_x64 = Get-Artifact $ApkX64 "DoomVpn-$Version-x86_64.apk"
    $lines += "  android_x64 $($platforms.android_x64.size) bytes $($platforms.android_x64.sha256)"
}
if ($platforms.Count -eq 0) {
    throw "No Android artifact found for $Version (universal or per-ABI)"
}
$platforms.windows = $windows

$feed = [ordered]@{
    schema_version     = 1
    latest             = $Version
    minimum_supported  = $Minimum
    published_at       = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    release_url        = "https://github.com/$Repo/releases/tag/$Tag"
    notes_fa           = $NotesFa
    notes_en           = $NotesEn
    platforms          = $platforms
}

$json = $feed | ConvertTo-Json -Depth 5
$directory = Split-Path -Parent $outPath
if (-not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory | Out-Null
}
# UTF-8 without BOM: the Dart parser must see '{' as the first character.
[IO.File]::WriteAllText($outPath, $json, [Text.UTF8Encoding]::new($false))

Write-Output "Wrote $outPath"
$lines | ForEach-Object { Write-Output $_ }
Write-Output "  windows $($windows.size) bytes $($windows.sha256)"

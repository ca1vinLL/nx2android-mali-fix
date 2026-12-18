# Mali black-screen fix for nx2android v0.5.0 (GL depth convention without VK_EXT_depth_clip_control).
# Usage (from this folder):  powershell -ExecutionPolicy Bypass -File .\install-fix.ps1
#                    undo:   powershell -ExecutionPolicy Bypass -File .\install-fix.ps1 -Undo
# Optional: -Root 'E:\nx2android'  -Package 'org.nx2a.zeldatearsofthekingdom'
param(
    [string]$Root = 'E:\nx2android',
    [string]$Package = 'org.nx2a.zeldatearsofthekingdom',
    [switch]$Undo
)
$ErrorActionPreference = 'Stop'

$exe = Join-Path $Root 'nx2android.exe'
$dm  = Join-Path $Root 'nxnative\dm'
$adb = "$env:APPDATA\nx2android\toolchains\platform-tools\adb.exe"
$dir = "/sdcard/Android/data/$Package/files"
$src = Join-Path $PSScriptRoot 'patched'

# relative path in nxnative\dm, the file name in .\patched, the SHA-256 of the v0.5.0 original and of the patched file
$files = @(
    @{ rel = 'android\gfx_vk_shader.c';          name = 'gfx_vk_shader.c';
       orig = 'a8e1703f395cfb2165801ddc199521fc74b9a3b3a8b6b5bb870d7d7a25a78896'; new = '3d3a76b9268a30a748d30dc768097b26c4b19010c2ae25587bd43bede027f891' },
    @{ rel = 'android\gfx_vk_exec_pipelines.inc'; name = 'gfx_vk_exec_pipelines.inc';
       orig = '0942dad520463f5528acd508b57bcc0e15966e6812454c7dedc7619a10ee1afe'; new = '71144f7982fea15ad95f629f47e370854b470b7b3e14eab79f4a2210b79189f0' },
    @{ rel = 'settings.tsv';                      name = 'settings.tsv';
       orig = '324943d46da759fa5639df0bfa4538e13a83c7040e048d66b84974b5085920af'; new = '68dbf8fdeb62768b3fa7d438122aac6fb6cb1b8fdf6f408dff444a749ac96607' }
)

function Get-Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }

foreach ($p in @($exe, $dm, $adb)) { if (-not (Test-Path -LiteralPath $p)) { throw "Not found: $p  (pass -Root if nx2android is elsewhere)" } }

if ($Undo) {
    foreach ($f in $files) {
        $t = Join-Path $dm $f.rel; $b = "$t.before-mali-fix"
        if (Test-Path -LiteralPath $b) { Copy-Item -LiteralPath $b -Destination $t -Force; Write-Host "restored $t" }
        else { Write-Host "no backup for $t (left as is)" -ForegroundColor Yellow }
    }
} else {
    # 1. check every file first: change nothing unless all are the expected v0.5.0 originals (or already patched)
    foreach ($f in $files) {
        $t = Join-Path $dm $f.rel
        if (-not (Test-Path -LiteralPath $t)) { throw "Not found: $t" }
        if ((Get-Sha (Join-Path $src $f.name)) -ne $f.new) { throw "The patched copy $($f.name) in $src is not the expected file" }
        $h = Get-Sha $t
        if ($h -ne $f.orig -and $h -ne $f.new) { throw "$t is not the v0.5.0 file this fix was made for (SHA-256 $h). Nothing was changed." }
    }
    # 2. back up and copy
    foreach ($f in $files) {
        $t = Join-Path $dm $f.rel
        if ((Get-Sha $t) -eq $f.new) { Write-Host "already patched: $t"; continue }
        $b = "$t.before-mali-fix"
        if (-not (Test-Path -LiteralPath $b)) { Copy-Item -LiteralPath $t -Destination $b }
        Copy-Item -LiteralPath (Join-Path $src $f.name) -Destination $t -Force
        Write-Host "patched: $t (backup: $b)" -ForegroundColor Green
    }
}

# 3. env.txt back to the profile's rows (drops the test switches: DM_VK_NOCULL, DM_VK_NO_ZEROCOPY, ...)
& $adb shell "if [ -f '$dir/env.txt.before-depth' ]; then cp '$dir/env.txt.before-depth' '$dir/env.txt'; fi; cat '$dir/env.txt'"

# 4. rebuild libdmhost.so from nxnative and install it over the app (game data and saves stay)
& $adb shell am force-stop $Package
& $exe -m porter host --package $Package
if ($LASTEXITCODE -ne 0) { throw "porter host failed (exit code $LASTEXITCODE)" }
if ($Undo) { Write-Host 'Undone: the original host is installed again.' -ForegroundColor Green; exit 0 }

# 5. start the game, wait, pull its log
& $adb shell monkey -p $Package -c android.intent.category.LAUNCHER 1 | Out-Null
Write-Host 'Game started: watch the tablet. Pulling the log in 60 s ...' -ForegroundColor Green
Start-Sleep -Seconds 60
$log = Join-Path ([Environment]::GetFolderPath('Desktop')) 'TOTK-fix-log.txt'
& $adb pull "$dir/log.txt" $log
Select-String -LiteralPath $log -Pattern 'depth: GL-convention|z remap 1|\[RED\]' | Select-Object -First 20
Write-Host "Log: $log" -ForegroundColor Green

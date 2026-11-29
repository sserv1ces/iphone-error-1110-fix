<#
.SYNOPSIS
    Собирает самодостаточный portable-архив для Windows x64 (не требует MSYS2 у конечного пользователя).
#>
[CmdletBinding()]
param(
    [string]$LocalBinDir = "",
    [string]$UcrtBinDir = "C:\msys64\ucrt64\bin",
    [string]$CaBundleSrc = "C:\msys64\ucrt64\etc\ssl\certs\ca-bundle.crt",
    [string]$Version = "v1.0.0"
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir = Split-Path -Parent $ScriptDir

if (-not $LocalBinDir) {
    if (Test-Path (Join-Path $RootDir "local\bin\idevicerestore.exe")) {
        $LocalBinDir = Join-Path $RootDir "local\bin"
    } elseif (Test-Path (Join-Path (Split-Path -Parent $RootDir) "local\bin\idevicerestore.exe")) {
        $LocalBinDir = Join-Path (Split-Path -Parent $RootDir) "local\bin"
    } else {
        throw "Не найден local\bin\idevicerestore.exe. Сначала запусти scripts/build_from_source.sh."
    }
}

$DistRoot = Join-Path $RootDir "dist"
$StageDir = Join-Path $DistRoot "iphone-error-1110-fix-win64"
$BinStage = Join-Path $StageDir "bin"
$ZipPath  = Join-Path $DistRoot "iphone-error-1110-fix-${Version}-win64-portable.zip"

if (Test-Path $StageDir) { Remove-Item $StageDir -Recurse -Force }
if (Test-Path $ZipPath)  { Remove-Item $ZipPath -Force }
New-Item -ItemType Directory -Path $BinStage -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $StageDir "scripts") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $StageDir "docs") -Force | Out-Null

# 1. Исполняемые файлы
$LocalExes = @("idevicerestore.exe", "idevice_id.exe", "libtatsu.dll", "libimobiledevice-1.0.dll")
foreach ($f in $LocalExes) {
    $src = Join-Path $LocalBinDir $f
    if (-not (Test-Path $src)) { throw "Отсутствует файл: $src" }
    Copy-Item $src -Destination $BinStage -Force
}

$UcrtFiles = @(
    "irecovery.exe",
    "libirecovery-1.0.dll",
    "libimobiledevice-glue-1.0.dll",
    "libusbmuxd-2.0.dll",
    "libplist-2.0.dll",
    "libcurl-4.dll",
    "libzip.dll",
    "libz-1.dll",
    "zlib1.dll",
    "libbz2-1.dll",
    "liblzma-5.dll",
    "libzstd.dll",
    "libbrotlidec.dll",
    "libbrotlicommon.dll",
    "libidn2-0.dll",
    "libnghttp2-14.dll",
    "libnghttp3-9.dll",
    "libngtcp2-16.dll",
    "libngtcp2_crypto_ossl-0.dll",
    "libpsl-5.dll",
    "libssh2-1.dll",
    "libcrypto-4-x64.dll",
    "libssl-4-x64.dll",
    "libiconv-2.dll",
    "libunistring-5.dll",
    "libintl-8.dll",
    "libreadline8.dll",
    "libtermcap-0.dll"
)

foreach ($f in $UcrtFiles) {
    $src = Join-Path $UcrtBinDir $f
    if (-not (Test-Path $src)) { throw "Отсутствует DLL в MSYS2 UCRT64: $src" }
    Copy-Item $src -Destination $BinStage -Force
}

# 2. CA-сертификаты для HTTPS-запросов к серверам Apple TSS (gs.apple.com)
if (-not (Test-Path $CaBundleSrc)) {
    throw "Не найден ca-bundle.crt: $CaBundleSrc"
}
Copy-Item $CaBundleSrc -Destination (Join-Path $BinStage "ca-bundle.crt") -Force

# 3. Скрипты и документация
Copy-Item (Join-Path $RootDir "run.bat") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "fix_error_1110.ps1") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "README.md") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "LICENSE") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "scripts\patch_manifest.ps1") -Destination (Join-Path $StageDir "scripts") -Force
Copy-Item (Join-Path $RootDir "docs\HOW_IT_WORKS.md") -Destination (Join-Path $StageDir "docs") -Force

# 4. Изолированный smoke-тест (полностью чистый PATH — проверяем, что MSYS2 НЕ нужен!)
Write-Host "=== Проверка portable-сборки в изолированном PATH (без MSYS2) ===" -ForegroundColor Cyan
$oldPath = $env:PATH
try {
    $env:PATH = "$BinStage;C:\Windows\System32;C:\Windows"
    $verOut = & (Join-Path $BinStage "idevicerestore.exe") --version 2>&1
    if ($LASTEXITCODE -ne 0) { throw "idevicerestore.exe не запустился в изолированном PATH: $verOut" }
    Write-Host "  [OK] $verOut" -ForegroundColor Green

    $irOut = & (Join-Path $BinStage "irecovery.exe") --help 2>&1 | Select-Object -First 1
    if ($LASTEXITCODE -ne 0) { throw "irecovery.exe не запустился в изолированном PATH!" }
    Write-Host "  [OK] irecovery.exe запускается автономно" -ForegroundColor Green
} finally {
    $env:PATH = $oldPath
}

# 5. Упаковка в ZIP
Compress-Archive -Path "$StageDir\*" -DestinationPath $ZipPath -Force
$zipMb = [math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
Write-Host ""
Write-Host "=== PORTABLE-АРХИВ ГОТОВ ===" -ForegroundColor Green
Write-Host "  Файл: $ZipPath ($zipMb МБ)"

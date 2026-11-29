<#
.SYNOPSIS
    Собирает самодостаточный portable-архив для Windows x64 (не требует MSYS2 у конечного пользователя).
    Автоматически собирает все необходимые non-Windows DLL через ldd (если доступен bash) или по списку.
#>
[CmdletBinding()]
param(
    [string]$LocalBinDir = "",
    [string]$MsysRoot = "C:\msys64",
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

$UcrtBinDir = Join-Path $MsysRoot "ucrt64\bin"
$BashExe    = Join-Path $MsysRoot "usr\bin\bash.exe"
$CaBundleSrc = Join-Path $MsysRoot "ucrt64\etc\ssl\certs\ca-bundle.crt"

$DistRoot = Join-Path $RootDir "dist"
$StageDir = Join-Path $DistRoot "iphone-error-1110-fix-win64"
$BinStage = Join-Path $StageDir "bin"
$ZipPath  = Join-Path $DistRoot "iphone-error-1110-fix-${Version}-win64-portable.zip"

if (Test-Path $StageDir) { Remove-Item $StageDir -Recurse -Force }
if (Test-Path $ZipPath)  { Remove-Item $ZipPath -Force }
New-Item -ItemType Directory -Path $BinStage -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $StageDir "scripts") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $StageDir "docs") -Force | Out-Null

# 1. Копируем основные исполняемые файлы
$CoreBinaries = @(
    (Join-Path $LocalBinDir "idevicerestore.exe"),
    (Join-Path $LocalBinDir "idevice_id.exe"),
    (Join-Path $UcrtBinDir  "irecovery.exe")
)
foreach ($exe in $CoreBinaries) {
    if (-not (Test-Path $exe)) { throw "Отсутствует исполняемый файл: $exe" }
    Copy-Item $exe -Destination $BinStage -Force
}

# 2. Автоматически собираем все non-Windows DLL через ldd
if (-not (Test-Path $BashExe)) {
    throw "Не найден bash.exe в $MsysRoot"
}

$localBinPosix = (& $BashExe -lc "cygpath -u '$($LocalBinDir -replace '\\','/')'").Trim()
$binStagePosix = (& $BashExe -lc "cygpath -u '$($BinStage -replace '\\','/')'").Trim()

$lddCmd = @"
export PATH="${localBinPosix}:/ucrt64/bin:/usr/bin:/bin"
for bin in "${localBinPosix}/idevicerestore.exe" "${localBinPosix}/idevice_id.exe" "/ucrt64/bin/irecovery.exe"; do
  ldd "`$bin" | awk '/=>/ {print `$3}'
done | grep -viE '^/c/Windows|^/windows' | sort -u | while read -r dll; do
  if [ -f "`$dll" ]; then
    cp -f "`$dll" "${binStagePosix}/"
  fi
done
"@

$lddScript = Join-Path $env:TEMP "collect_dlls_1110.sh"
[System.IO.File]::WriteAllText($lddScript, ($lddCmd -replace "`r`n", "`n"), (New-Object System.Text.UTF8Encoding($false)))
$lddScriptPosix = (& $BashExe -lc "cygpath -u '$($lddScript -replace '\\','/')'").Trim()
& $BashExe -lc "bash '$lddScriptPosix'"
if ($LASTEXITCODE -ne 0) { throw "Не удалось собрать DLL зависимости через ldd." }
Remove-Item $lddScript -Force -ErrorAction SilentlyContinue

# 3. CA-сертификаты для HTTPS-запросов к серверам Apple TSS (gs.apple.com)
if (-not (Test-Path $CaBundleSrc)) {
    throw "Не найден ca-bundle.crt: $CaBundleSrc"
}
Copy-Item $CaBundleSrc -Destination (Join-Path $BinStage "ca-bundle.crt") -Force

# 4. Скрипты и документация
Copy-Item (Join-Path $RootDir "run.bat") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "fix_error_1110.ps1") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "README.md") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "LICENSE") -Destination $StageDir -Force
Copy-Item (Join-Path $RootDir "scripts\patch_manifest.ps1") -Destination (Join-Path $StageDir "scripts") -Force
Copy-Item (Join-Path $RootDir "docs\HOW_IT_WORKS.md") -Destination (Join-Path $StageDir "docs") -Force

# 5. Изолированный smoke-тест (полностью чистый PATH — проверяем, что MSYS2 НЕ нужен!)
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

# 6. Упаковка в ZIP
Compress-Archive -Path "$StageDir\*" -DestinationPath $ZipPath -Force
$zipMb = [math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
Write-Host ""
Write-Host "=== PORTABLE-АРХИВ ГОТОВ ===" -ForegroundColor Green
Write-Host "  Файл: $ZipPath ($zipMb МБ)"

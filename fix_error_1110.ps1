<#
.SYNOPSIS
    Интерактивный мастер исправления ошибки iPhone 1110 / 06A6.0064 / -100 (install_splat) БЕЗ потери данных.
.DESCRIPTION
    Автоматически проверяет USB-подключение и usbmuxd, определяет модель iPhone в Recovery Mode,
    рассчитывает оптимальный MinimumSystemPartition по логам Apple Devices / iTunes (или использует безопасный +1500),
    патчит BuildManifest.plist строго в секции Customer Upgrade Install (IPSW) и запускает idevicerestore без флага -e.
#>
[CmdletBinding()]
param(
    [string]$IpswPath = "",
    [string]$WorkDir = "",
    [int]$Delta = 0
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$PatchScript = Join-Path $ScriptRoot "scripts\patch_manifest.ps1"

function Write-Header($text) {
    Write-Host ""
    Write-Host ("=" * 68) -ForegroundColor Cyan
    Write-Host "  $text" -ForegroundColor Cyan
    Write-Host ("=" * 68) -ForegroundColor Cyan
}

function Write-Ok($text)   { Write-Host "  [OK] $text" -ForegroundColor Green }
function Write-Warn($text) { Write-Host "  [!]  $text" -ForegroundColor Yellow }
function Write-Err($text)  { Write-Host "  [X]  $text" -ForegroundColor Red }
function Write-Info($text) { Write-Host "  [*]  $text" -ForegroundColor Gray }

Write-Header "iPhone Error 1110 / 06A6.0064 Fix (Без стирания данных)"
Write-Host "  Утилита работает СТРОГО в режиме обновления (Customer Upgrade Install)." -ForegroundColor White
Write-Host "  Флаги стирания (-e / --erase) в скрипте полностью отсутствуют." -ForegroundColor Green

# ------------------------------------------------------------------------------
# ШАГ 0: Поиск бинарников idevicerestore, irecovery и CA-сертификатов
# ------------------------------------------------------------------------------
Write-Header "Шаг 1/6 — Проверка инструментов (idevicerestore и irecovery)"

$BinCandidates = @(
    (Join-Path $ScriptRoot "bin"),
    (Join-Path (Split-Path -Parent $ScriptRoot) "local\bin"),
    "C:\msys64\ucrt64\bin"
)

$IdeviceRestoreExe = $null
$IrecoveryExe = $null
$CaBundlePath = $null

foreach ($dir in $BinCandidates) {
    if (-not $IdeviceRestoreExe -and (Test-Path (Join-Path $dir "idevicerestore.exe"))) {
        $IdeviceRestoreExe = Join-Path $dir "idevicerestore.exe"
    }
    if (-not $IrecoveryExe -and (Test-Path (Join-Path $dir "irecovery.exe"))) {
        $IrecoveryExe = Join-Path $dir "irecovery.exe"
    }
    if (-not $CaBundlePath -and (Test-Path (Join-Path $dir "ca-bundle.crt"))) {
        $CaBundlePath = Join-Path $dir "ca-bundle.crt"
    }
}

if (-not $CaBundlePath -and (Test-Path "C:\msys64\ucrt64\etc\ssl\certs\ca-bundle.crt")) {
    $CaBundlePath = "C:\msys64\ucrt64\etc\ssl\certs\ca-bundle.crt"
}

if (-not $IdeviceRestoreExe -or -not $IrecoveryExe) {
    Write-Err "Не найдены idevicerestore.exe или irecovery.exe!"
    Write-Host ""
    Write-Host "  Вариант А (рекомендуется): скачай готовый portable-архив из раздела GitHub Releases" -ForegroundColor Yellow
    Write-Host "  и распакуй его целиком (вместе с папкой bin/)." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Вариант Б (сборка из исходников): запусти scripts/build_from_source.sh в MSYS2 UCRT64." -ForegroundColor Gray
    exit 1
}

$extraPath = @(
    (Split-Path -Parent $IdeviceRestoreExe),
    (Split-Path -Parent $IrecoveryExe)
) | Select-Object -Unique
$env:PATH = ($extraPath -join ";") + ";" + $env:PATH

if ($CaBundlePath) {
    $env:CURL_CA_BUNDLE = $CaBundlePath
    Write-Ok "CA-сертификаты SSL: $CaBundlePath"
} else {
    Write-Warn "ca-bundle.crt не найден. Если при получении SHSH возникнет ошибка SSL, положи ca-bundle.crt в папку bin/."
}

$ver = (& $IdeviceRestoreExe --version 2>&1) | Select-Object -First 1
Write-Ok "Найден $ver"
if ($ver -match "idevicerestore 1\.0\.0\b" -and $ver -notmatch "git|libtatsu") {
    Write-Err "Обнаружена устаревшая версия idevicerestore 1.0.0 без libtatsu!"
    Write-Host "  Она не поддерживает современные iOS 18 / 26 / 27 (Cryptex/Splat)." -ForegroundColor Yellow
    Write-Host "  Используй portable-сборку из GitHub Releases или собери из git master через scripts/build_from_source.sh." -ForegroundColor Yellow
    exit 1
}

# ------------------------------------------------------------------------------
# ШАГ 1: Проверка конфликтующих программ и службы usbmuxd
# ------------------------------------------------------------------------------
Write-Header "Шаг 2/6 — Проверка USB-стека Windows (usbmuxd и конфликты)"

$blocking = Get-Process | Where-Object { $_.Name -match "^(3uTools|AppleDevices|iTunes)$" }
if ($blocking) {
    Write-Warn "Обнаружены программы, которые перехватывают USB-подключение iPhone:"
    $blocking | ForEach-Object { Write-Host "    - $($_.Name) (PID $($_.Id))" -ForegroundColor Yellow }
    $ans = Read-Host "  Закрыть их автоматически? (Y/n)"
    if ($ans -eq "" -or $ans -match "^[YyДд]") {
        $blocking | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        Write-Ok "Конфликтующие программы закрыты."
    } else {
        Write-Err "Закрой указанные программы вручную (включая трей) и запусти скрипт заново."
        exit 1
    }
} else {
    Write-Ok "Конфликтующие клиенты (3uTools / Apple Devices / iTunes) не запущены."
}

# Проверка порта 27015 (usbmuxd — AppleMobileDeviceProcess / Apple Mobile Device Service)
$mux = Get-NetTCPConnection -LocalPort 27015 -State Listen -ErrorAction SilentlyContinue
if (-not $mux) {
    Write-Err "Служба usbmuxd (порт 127.0.0.1:27015) НЕ запущена!"
    Write-Host "  Без неё idevicerestore зависнет при переходе iPhone в Restore Mode (Ramdisk)." -ForegroundColor Yellow
    Write-Host "  Что сделать:" -ForegroundColor White
    Write-Host "    1. Установи официальное приложение 'Устройства Apple' (Apple Devices) из Microsoft Store (или iTunes)." -ForegroundColor Gray
    Write-Host "    2. Открой его на 5 секунд, затем закрой окно — фоновый процесс AppleMobileDeviceProcess останется работать." -ForegroundColor Gray
    Write-Host "    3. НЕ завершай AppleMobileDeviceProcess в Диспетчере задач!" -ForegroundColor Gray
    exit 1
}
$muxProc = Get-Process -Id $mux.OwningProcess -ErrorAction SilentlyContinue
Write-Ok "usbmuxd активен на 127.0.0.1:27015 ($($muxProc.Name), PID $($mux.OwningProcess)) — НЕ закрывай его!"

# ------------------------------------------------------------------------------
# ШАГ 2: Поиск iPhone в режиме Recovery
# ------------------------------------------------------------------------------
Write-Header "Шаг 3/6 — Подключение iPhone в режиме Recovery"

$devModel = $null
$devProduct = $null
$devName = $null
$devMode = $null

while ($true) {
    $rawInfo = & $IrecoveryExe -q 2>&1
    if ($LASTEXITCODE -eq 0) {
        $devModel   = (($rawInfo | Select-String "^MODEL:")   -replace "^MODEL:\s*", "").Trim()
        $devProduct = (($rawInfo | Select-String "^PRODUCT:") -replace "^PRODUCT:\s*", "").Trim()
        $devName    = (($rawInfo | Select-String "^NAME:")    -replace "^NAME:\s*", "").Trim()
        $devMode    = (($rawInfo | Select-String "^MODE:")    -replace "^MODE:\s*", "").Trim()

        if ($devMode -eq "Recovery" -and $devModel) {
            Write-Ok "Обнаружен: $devName ($devProduct / $devModel) | Режим: $devMode"
            break
        } else {
            Write-Warn "Устройство найдено, но режим: '$devMode' (нужен именно Recovery, НЕ DFU)."
        }
    } else {
        Write-Warn "iPhone в режиме Recovery не обнаружен."
    }

    Write-Host ""
    Write-Host "  Переведи iPhone в Recovery Mode (на экране значок кабеля и ноутбука):" -ForegroundColor White
    Write-Host "    • iPhone 8 и новее: быстро Громкость+, затем Громкость-, затем зажми Боковую кнопку" -ForegroundColor Gray
    Write-Host "      и держи до появления значка кабеля (пропустив логотип Apple)." -ForegroundColor Gray
    Write-Host "    • Подключи напрямую к USB-порту ПК (желательно сзади, без хабов)." -ForegroundColor Gray
    $retry = Read-Host "  Нажми Enter для повторной проверки (или введи 'q' для выхода)"
    if ($retry -match "^[Qq]") { exit 0 }
}

# ------------------------------------------------------------------------------
# ШАГ 3: Выбор файла прошивки .ipsw
# ------------------------------------------------------------------------------
Write-Header "Шаг 4/6 — Выбор файла прошивки (.ipsw)"

if (-not $IpswPath) {
    $searchDirs = @(
        $ScriptRoot,
        [Environment]::GetFolderPath("Desktop"),
        (Join-Path $env:USERPROFILE "Downloads")
    ) | Select-Object -Unique

    $foundIpsw = @()
    foreach ($d in $searchDirs) {
        if (Test-Path $d) {
            $foundIpsw += Get-ChildItem -LiteralPath $d -Filter "*.ipsw" -File -ErrorAction SilentlyContinue
        }
    }
    # Приоритет файлам, в имени которых есть ProductType (например iPhone13,2)
    $foundIpsw = $foundIpsw | Sort-Object @{Expression = { $_.Name -like "*$devProduct*" }; Descending = $true }, LastWriteTime -Descending

    if ($foundIpsw.Count -gt 0) {
        Write-Host "  Найдены файлы прошивок (.ipsw):" -ForegroundColor White
        for ($i = 0; $i -lt $foundIpsw.Count; $i++) {
            $gb = [math]::Round($foundIpsw[$i].Length / 1GB, 2)
            $tag = if ($foundIpsw[$i].Name -like "*$devProduct*") { " [подходит для $devProduct]" } else { "" }
            Write-Host ("    [{0}] {1} ({2} ГБ){3}" -f ($i + 1), $foundIpsw[$i].FullName, $gb, $tag) -ForegroundColor Cyan
        }
        Write-Host "    [0] Выбрать другой файл вручную..." -ForegroundColor Gray
        $choice = Read-Host "  Выбери номер (Enter = 1)"
        if ($choice -eq "") { $choice = "1" }
        if ($choice -match "^\d+$" -and [int]$choice -ge 1 -and [int]$choice -le $foundIpsw.Count) {
            $IpswPath = $foundIpsw[[int]$choice - 1].FullName
        }
    }

    if (-not $IpswPath) {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $dlg = New-Object System.Windows.Forms.OpenFileDialog
            $dlg.Title = "Выбери официальную прошивку .ipsw для $devName ($devProduct)"
            $dlg.Filter = "iOS Firmware (*.ipsw)|*.ipsw|Все файлы (*.*)|*.*"
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $IpswPath = $dlg.FileName
            }
        } catch {
            # Fallback если GUI-диалог недоступен
        }
    }

    if (-not $IpswPath) {
        $IpswPath = (Read-Host "  Введи полный путь к файлу .ipsw (можно перетащить файл в окно)").Trim('"')
    }
}

if (-not (Test-Path -LiteralPath $IpswPath)) {
    Write-Err "Файл прошивки не найден: $IpswPath"
    Write-Host "  Скачай актуальную подписанную прошивку для $devName ($devProduct) с https://ipsw.me" -ForegroundColor Yellow
    exit 1
}

$ipswInfo = Get-Item -LiteralPath $IpswPath
$ipswSizeGb = [math]::Round($ipswInfo.Length / 1GB, 2)
Write-Ok "Выбрана прошивка: $($ipswInfo.Name) ($ipswSizeGb ГБ)"

# ------------------------------------------------------------------------------
# ШАГ 4: Автоанализ логов Apple Devices / iTunes и выбор рабочей папки
# ------------------------------------------------------------------------------
Write-Header "Шаг 5/6 — Расчёт MinimumSystemPartition и подготовка IPSW"

$recommendedDelta = 1500
$logHint = "Логи Apple Devices / iTunes не найдены — используется проверенное значение по умолчанию (+1500)."

$appleLogDirs = @(
    "$env:LOCALAPPDATA\Packages\AppleInc.AppleDevices_*\LocalCache\Roaming\Apple\AMPDevicesAgent\iPhone Updater Logs",
    "$env:APPDATA\Apple Computer\iTunes\iPhone Updater Logs"
)
$latestLogs = @()
foreach ($pattern in $appleLogDirs) {
    $latestLogs += Get-ChildItem -Path $pattern -Filter "*.log" -ErrorAction SilentlyContinue
}
$latestLog = $latestLogs | Sort-Object LastWriteTime -Descending | Select-Object -First 1

if ($latestLog) {
    $spaceLine = Select-String -Path $latestLog.FullName -Pattern "SpaceNeededForRestore:\s*(\d+)\s*MB\s+ContainerFreeSpace:\s*(\d+)\s*MB" | Select-Object -Last 1
    if ($spaceLine -and $spaceLine.Matches.Count -gt 0) {
        $neededMb = [int]$spaceLine.Matches[0].Groups[1].Value
        $freeMb   = [int]$spaceLine.Matches[0].Groups[2].Value
        $gapMb    = $freeMb - $neededMb
        # Цель: сделать SpaceNeededForRestore на ~1400 MB выше ContainerFreeSpace
        $calcDelta = [int][math]::Ceiling(($gapMb + 1400) / 1.05)
        if ($calcDelta -lt 1200) { $calcDelta = 1200 }
        if ($calcDelta -gt 3000) { $calcDelta = 3000 }
        $recommendedDelta = $calcDelta
        $logHint = "Из лога '$($latestLog.Name)': SpaceNeeded=${neededMb} MB, ContainerFree=${freeMb} MB (зазор ${gapMb} MB) -> рекомендуемая прибавка +${recommendedDelta}."
    }
}

Write-Info $logHint

if ($Delta -le 0) {
    $deltaInput = Read-Host "  На сколько увеличить MinimumSystemPartition? (Enter = +$recommendedDelta)"
    if ($deltaInput -eq "") {
        $Delta = $recommendedDelta
    } elseif ($deltaInput -match "^\d+$" -and [int]$deltaInput -gt 0) {
        $Delta = [int]$deltaInput
    } else {
        Write-Err "Нужно ввести положительное целое число (например, 1500)."
        exit 1
    }
}

# Выбор папки для распаковки с проверкой свободного места (>= размер IPSW * 1.35)
if (-not $WorkDir) {
    $WorkDir = Join-Path $ScriptRoot "work_ipsw"
}

$needFreeGb = [math]::Ceiling($ipswSizeGb * 1.35 + 2)
$driveRoot = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($WorkDir)).TrimEnd("\").TrimEnd(":")
$psDrive = Get-PSDrive -Name $driveRoot -ErrorAction SilentlyContinue
$freeGb = if ($psDrive) { [math]::Round($psDrive.Free / 1GB, 2) } else { 0 }

$manifestInWork = Join-Path $WorkDir "BuildManifest.plist"
$origManifestBackup = Join-Path $ScriptRoot "BuildManifest.plist.orig"
$needExtract = $true

if (Test-Path -LiteralPath $manifestInWork) {
    Write-Info "Найдена уже распакованная прошивка в $WorkDir."
    $reuse = Read-Host "  Использовать её без повторной распаковки (сэкономит 1-2 мин)? (Y/n)"
    if ($reuse -eq "" -or $reuse -match "^[YyДд]") {
        $needExtract = $false
        if (Test-Path -LiteralPath $origManifestBackup) {
            Copy-Item -LiteralPath $origManifestBackup -Destination $manifestInWork -Force
            Write-Ok "Восстановлен исходный BuildManifest.plist перед применением нового патча."
        }
    }
}

if ($needExtract) {
    if ($freeGb -lt $needFreeGb) {
        Write-Warn "На диске ${driveRoot}: свободно $freeGb ГБ, а для распаковки нужно минимум ~$needFreeGb ГБ."
        $altDir = (Read-Host "  Укажи папку на другом диске (например, D:\ipsw_work)").Trim('"')
        if (-not $altDir) {
            Write-Err "Недостаточно свободного места для распаковки IPSW."
            exit 1
        }
        $WorkDir = $altDir
        $manifestInWork = Join-Path $WorkDir "BuildManifest.plist"
    }

    if (Test-Path -LiteralPath $WorkDir) {
        Remove-Item -LiteralPath $WorkDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null

    Write-Host "  Распаковка $($ipswInfo.Name) в $WorkDir (обычно 30-90 секунд)..." -ForegroundColor Cyan
    & tar.exe -xf $IpswPath -C $WorkDir
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $manifestInWork)) {
        Write-Err "Ошибка распаковки IPSW. Проверь целостность файла и свободное место на диске."
        exit 1
    }
    if (Test-Path -LiteralPath $origManifestBackup) {
        Remove-Item -LiteralPath $origManifestBackup -Force
    }
    Write-Ok "IPSW успешно распакован."
}

# Применяем безопасный XML-патч
$patchResult = & $PatchScript -ManifestPath $manifestInWork -DeviceClass $devModel -Delta $Delta -BackupPath $origManifestBackup
foreach ($r in $patchResult) {
    Write-Ok ("Патч BuildManifest.plist: {0} | {1} ({2}) | MinimumSystemPartition: {3} -> {4}" -f $r.DeviceClass, $r.Variant, $r.Behavior, $r.OldValue, $r.NewValue)
}

# ------------------------------------------------------------------------------
# ШАГ 5: Финальное подтверждение и запуск idevicerestore
# ------------------------------------------------------------------------------
$logsDir = Join-Path $ScriptRoot "logs"
New-Item -ItemType Directory -Path $logsDir -Force | Out-Null

$currentDelta = $Delta

while ($true) {
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $logFile = Join-Path $logsDir "restore_${devModel}_${timestamp}.log"

    Write-Header "Шаг 6/6 — Запуск обновления БЕЗ стирания данных"
    Write-Host "  Устройство : $devName ($devProduct / $devModel)" -ForegroundColor White
    Write-Host "  Режим      : Customer Upgrade Install (IPSW) — БЕЗ ФЛАГА -e" -ForegroundColor Green
    Write-Host "  Папка IPSW : $WorkDir" -ForegroundColor White
    Write-Host "  Прибавка   : +$currentDelta к MinimumSystemPartition" -ForegroundColor White
    Write-Host "  Лог        : $logFile" -ForegroundColor Gray
    Write-Host ""
    Write-Warn "НЕ отключай кабель и НЕ открывай 3uTools / Устройства Apple до конца процесса!"
    $go = Read-Host "  Нажми Enter для старта (или 'q' для отмены)"
    if ($go -match "^[Qq]") { exit 0 }

    Write-Host ""
    & $IdeviceRestoreExe -d --variant "Customer Upgrade Install (IPSW)" --logfile="$logFile" "$WorkDir"
    $exitCode = $LASTEXITCODE

    $hasFinished = (Test-Path -LiteralPath $logFile) -and [bool](Select-String -Path $logFile -Pattern "Status: Restore Finished" -Quiet)
    $splatOk     = (Test-Path -LiteralPath $logFile) -and [bool](Select-String -Path $logFile -Pattern "0x6A6 \(install_splat\) result=0" -Quiet)
    $splatFail   = (Test-Path -LiteralPath $logFile) -and [bool](Select-String -Path $logFile -Pattern "failed to install splat|install_splat.*result: 100|0x06A6.*100" -Quiet)

    Write-Host ""
    if ($exitCode -eq 0 -and $hasFinished) {
        Write-Header "ГОТОВО! ОБНОВЛЕНИЕ ЗАВЕРШЕНО УСПЕШНО"
        if ($splatOk) { Write-Ok "Этап 0x6A6 (install_splat) пройден с result=0." }
        Write-Ok "Статус: Restore Finished (пользовательские данные сохранены)."
        Write-Host ""
        Write-Host "  ЧТО ДЕЛАТЬ ПРЯМО СЕЙЧАС (КРИТИЧНО):" -ForegroundColor Yellow
        Write-Host "    1. НЕ трогай кабель и НЕ перезагружай телефон вручную." -ForegroundColor White
        Write-Host "       Если появится белый экран 'Попытка восстановления данных' — просто жди (30-90 мин)." -ForegroundColor Gray
        Write-Host "    2. Сразу после ввода пароля удали минимум 5-10 ГБ тяжёлых видео / кэша приложений" -ForegroundColor White
        Write-Host "       (и ОБЯЗАТЕЛЬНО очисти альбом 'Недавно удалённые' в Фото!)." -ForegroundColor Gray
        Write-Host "    3. Сразу сделай резервную копию (iCloud или на ПК)." -ForegroundColor White
        Write-Host "    4. После проверки данных можно удалить временную папку: $WorkDir" -ForegroundColor Gray
        break
    }

    Write-Err "Обновление завершилось с ошибкой (exit code: $exitCode). Лог: $logFile"
    if ($splatFail) {
        $nextDelta = $currentDelta + 400
        Write-Warn "Снова сработала ошибка install_splat (100/1110). Обычно помогает увеличить прибавку ещё на +400."
        $again = Read-Host "  Попробовать снова с прибавкой +$nextDelta (без повторной распаковки IPSW)? (Y/n)"
        if ($again -eq "" -or $again -match "^[YyДд]") {
            if (Test-Path -LiteralPath $origManifestBackup) {
                Copy-Item -LiteralPath $origManifestBackup -Destination $manifestInWork -Force
            }
            $currentDelta = $nextDelta
            $patchResult = & $PatchScript -ManifestPath $manifestInWork -DeviceClass $devModel -Delta $currentDelta
            foreach ($r in $patchResult) {
                Write-Ok ("Обновлён MinimumSystemPartition: {0} -> {1}" -f $r.OldValue, $r.NewValue)
            }
            Write-Info "Убедись, что iPhone снова в Recovery Mode (значок кабеля), затем продолжай."
            continue
        }
    } else {
        Write-Host "  Проверь последние 40 строк лога: $logFile" -ForegroundColor Yellow
        Write-Host "  Частые причины: телефон вышел из Recovery Mode, слабый USB-кабель или нестабильный порт." -ForegroundColor Gray
    }
    break
}

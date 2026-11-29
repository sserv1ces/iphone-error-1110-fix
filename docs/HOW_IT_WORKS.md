# Как работает исправление ошибки 1110 / `06A6.0064` (`install_splat`)

## В чём реальная причина ошибки

Когда внутренняя память iPhone переполнена и пользователь пытается обновиться (по воздуху или через компьютер), прошивка доходит почти до самого конца и падает с кодом:

- В **Устройства Apple (Apple Devices) / iTunes / Finder**: `Неизвестная ошибка (100)`, код **`06A6.0064`** или **`1110`**.
- В **3uTools**: `Unable to restore iDevice (-100)` на этапе `install_splat`.
- В системном логе (`iPhoneUpdater.log`):
  ```text
  SpaceNeededForRestore: 6251 MB ContainerFreeSpace: 6474 MB Sufficient space available for upgrade install
  ...
  Transfer: Failed preallocation of 6184501248 bytes for /mnt9/cryptex1/current/os.dmg: Unknown error: -1.
  Transfer: Failed preallocation due to space. No hope in this succeeding, bailing.
  CHECKPOINT FAILURE:(FAILURE:100) [0x06A6] install_splat [0]D(failed to install splat)
  ```

### Баг расчёта свободного места в iOS

1. На раннем этапе `space_checks` (`0x6A3`) сервисный образ Ramdisk запрашивает у ПК структуру `BuildIdentityDict` (из `BuildManifest.plist`) и берёт из неё число `MinimumSystemPartition`.
2. Устройство оценивает потребность в месте по формуле:
   ```text
   SpaceNeeded ≈ MinimumSystemPartition × 1.05 + CryptexSize − текущий System − текущий Preboot
   ```
3. Если свободного места в APFS-контейнере **чуть больше** расчётного `SpaceNeeded` (например, `6474 MB` против `6251 MB`, зазор всего ~200–400 МБ), проверка ошибочно рапортует **`Sufficient space available`** и **НЕ запускает** глубокую очистку очищаемого системного кэша (`purgeable space`).
4. Позже, на этапе `0x6A6 (install_splat)`, система пытается предварительно зарезервировать ~6 ГБ под образ **Cryptex1 SystemOS (`os.dmg`)**, но из-за фрагментации и метаданных APFS преаллокация срывается с ошибкой `-1`.

## Как работает обход (без потери пользовательских данных)

Мы **не трогаем** пользовательские данные и **не меняем** подписанные криптографически образы (`.dmg` / `.im4p`). Параметр `MinimumSystemPartition` в `BuildManifest.plist` является метаданными и **не входит** в криптоподпись Apple SHSH.

1. В распакованной прошивке в `BuildManifest.plist` мы увеличиваем `MinimumSystemPartition` **строго в секции `Customer Upgrade Install (IPSW)` (`RestoreBehavior = Update`)** для конкретной модели (`DeviceClass`, например `d53gap` для iPhone 12).
2. Прибавка подбирается так, чтобы расчётный `SpaceNeededForRestore` стал на **1–1.5 ГБ выше** реального `ContainerFreeSpace`:
   ```text
   Δ ≈ ⌈ (ContainerFreeSpace − SpaceNeededForRestore + 1400) / 1.05 ⌉
   ```
3. Когда Ramdisk запрашивает `BuildIdentityDict`, проверка `space_checks` гарантированно фиксирует нехватку места и **принудительно запускает внутреннюю очистку кэша / purgeable-данных**.
4. Освободившегося места хватает, чтобы `0x6A6 (install_splat)` успешно зарезервировал и записал `os.dmg` (`result=0`), после чего iPhone завершает обновление и загружается с сохранением всех данных.

## Почему стандартные инструкции на Windows часто не работают

1. **Устаревший пакет в MSYS2 (`idevicerestore 1.0.0`)**: официальный пакет `mingw-w64-ucrt-x86_64-idevicerestore` в MSYS2 собран из релиза `1.0.0` (без `libtatsu` и без поддержки современных Cryptex/Splat для iOS 18 / 26 / 27). Нужна сборка из `git master` вместе со свежими `libtatsu >= 1.0.4`, `libimobiledevice >= 1.4.0` и `libirecovery >= 1.3.0`.
2. **Ошибочный совет «убить все процессы Apple»**: для перехода iPhone из Recovery Mode в Restore Mode (Ramdisk) утилита `idevicerestore` использует `libusbmuxd`, который подключается к локальному порту `127.0.0.1:27015`. На современной Windows этот порт обслуживает **`AppleMobileDeviceProcess`** (из приложения «Устройства Apple» / iTunes). Закрывать нужно только GUI-клиенты (`3uTools`, `AppleDevices`, `iTunes`), а `AppleMobileDeviceProcess` **трогать нельзя**.
3. **Не нужен Zadig / подмена драйверов**: актуальная `libirecovery 1.4.0` на Windows работает напрямую поверх штатного драйвера `Apple Recovery (iBoot) USB Composite Device`.
4. **SSL-сертификаты (`CURL_CA_BUNDLE`)**: при запуске portable-сборки `idevicerestore` на ПК без MSYS2 библиотеке `libcurl` нужен файл `ca-bundle.crt`, иначе запрос SHSH-подписей к `gs.apple.com` упадёт с ошибкой SSL. Наш скрипт автоматически подключает `bin/ca-bundle.crt`.

## Источники

- [libimobiledevice/idevicerestore](https://github.com/libimobiledevice/idevicerestore) (обсуждение [issue #734](https://github.com/libimobiledevice/idevicerestore/issues/734))
- Гайд сообщества на r/applehelp по обходу `06A6.0064` / `install_splat` через `MinimumSystemPartition`

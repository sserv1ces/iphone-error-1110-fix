# iPhone Error 1110 / `06A6.0064` Fix (Windows) — спасение данных без сброса

[![Platform](https://img.shields.io/badge/OS-Windows%2010%2F11%20x64-0078D6?logo=windows)](#быстрый-старт-для-обычного-пользователя)
[![iOS](https://img.shields.io/badge/iOS-18%20%2F%2026%20%2F%2027+-000000?logo=apple)](#когда-это-помогает)
[![Data Safe](https://img.shields.io/badge/Режим-ТОЛЬКО%20обновление%20(без%20-e)-2ea44f)](#безопасность-данных)
[![License](https://img.shields.io/badge/License-LGPL--3.0-blue.svg)](LICENSE)

Автоматическая утилита для Windows, которая выводит iPhone из зависания в режиме восстановления (**Recovery Mode**) с ошибками **`1110`**, **`06A6.0064`**, **`-100`** (`failed to install splat`) **без стирания пользовательских данных**.

> **Проверено на реальном устройстве:** iPhone 12 (`d53gap`, 64 ГБ) с переполненной памятью и ошибкой `06A6.0064` успешно обновился до iOS 27.2.1 (`install_splat result=0`, `Status: Restore Finished`) с полным сохранением всех фото, чатов и приложений.

---

## Когда это помогает

Инструмент решает конкретный баг iOS, когда память устройства была забита под ноль и обновление через **Устройства Apple**, **iTunes** или **3uTools** обрывается в самом конце с ошибкой:

- `Неизвестная ошибка (100)` / **`06A6.0064`** (Устройства Apple / iTunes)
- `Unable to restore iDevice (-100)` / `failed to install splat` (3uTools)
- Ошибка **`1110`** при переполненном хранилище

### Когда метод НЕ сработает
- **Попытка отката (downgrade)** на более старую iOS с сохранением данных — прошивка `.ipsw` **обязательно** должна быть той же версии, что стояла на телефоне, или **новее** (актуальная подписанная версия).
- Если на устройстве физически не осталось даже нескольких сотен мегабайт системного очищаемого кэша (`purgeable space`).

---

## Быстрый старт (для обычного пользователя)

Тебе **не нужно** ставить MSYS2, компилировать код или менять USB-драйверы через Zadig.

### 1. Что нужно заранее
1. Установленное приложение **[Устройства Apple (Apple Devices)](https://apps.microsoft.com/detail/9np83lwlpz9k)** из Microsoft Store (или iTunes) — оно ставит нужные USB-драйверы и фоновую службу `AppleMobileDeviceProcess`.
2. Скачанный файл официальной подписанной прошивки **`.ipsw`** именно для твоей модели iPhone с сайта [ipsw.me](https://ipsw.me) (зелёная галочка = подписывается Apple).
3. Минимум **15 ГБ свободного места** на любом диске ПК для временной распаковки прошивки.

### 2. Скачай и запусти утилиту
1. Открой раздел **[Releases](https://github.com/sserv1ces/iphone-error-1110-fix/releases)** справа и скачай архив `iphone-error-1110-fix-v1.0.0-win64-portable.zip`.
2. Распакуй архив целиком в любую папку на диске, где есть ≥ 15 ГБ свободного места (например, `D:\iphone-fix\`).
3. Подключи iPhone к компьютеру **напрямую** в USB-порт (без переходников и хабов) и переведи его в **Recovery Mode** (на экране горит значок кабеля и ноутбука).
4. Запусти двойным кликом **`run.bat`**.

### 3. Что сделает мастер автоматически
1. Проверит и закроет конфликтующие программы (`3uTools`, `Устройства Apple`, `iTunes`), **не трогая** нужную службу `AppleMobileDeviceProcess` (`usbmuxd`).
2. Сам определит точную модель iPhone (`DeviceClass`, например `d53gap`) через `irecovery`.
3. Найдёт твои последние логи `Устройства Apple` / `iTunes` и **сам рассчитает оптимальное значение `MinimumSystemPartition`** (если логов нет — предложит безопасное `+1500`).
4. Распакует `.ipsw` и аккуратно пропатчит `BuildManifest.plist` **строго в секции `Customer Upgrade Install (IPSW)` (`RestoreBehavior = Update`)**.
5. Запустит актуальный `idevicerestore` (`git master` с `libtatsu`) **строго без флага `-e`**.
6. Если с первой попытки кэша очистилось чуть меньше нужного — предложит поднять значение ещё на `+400` и повторить без повторной распаковки прошивки.

---

## Что делать сразу после успешной прошивки (КРИТИЧНО!)

1. **Не отключай кабель и не перезагружай iPhone вручную.** После `Status: Restore Finished` телефон перезагрузится и может показать белый экран **«Попытка восстановления данных»** (`Attempting data recovery`). Он может идти **от 10 до 90 минут** — просто дождись экрана ввода пароля.
2. **Сразу после входа освободи минимум 5–10 ГБ памяти:**
   - Удали несколько тяжёлых видео и **обязательно очисти альбом «Недавно удалённые»** в «Фото».
   - Либо очисти кэш Telegram / удали тяжёлые приложения.
   - *Если перезагрузить телефон, не освободив память, он снова может упасть в ошибку 1110.*
3. **Сразу сделай резервную копию** (в iCloud или на компьютер).

---

## Безопасность данных

- В `fix_error_1110.ps1` **физически отсутствуют** флаги `-e` / `--erase`.
- Утилита всегда запускает `idevicerestore` с явным параметром `--variant "Customer Upgrade Install (IPSW)"`.
- XML-патчер [`scripts/patch_manifest.ps1`](scripts/patch_manifest.ps1) проверяет одновременно `DeviceClass`, `RestoreBehavior == "Update"` и `Variant == "Customer Upgrade Install (IPSW)"` — секции `Erase` никогда не затрагиваются.
- Исходный файл `.ipsw` не изменяется, а оригинал `BuildManifest.plist` сохраняется в `BuildManifest.plist.orig`.

> **Дисклеймер:** любые манипуляции с прошивкой выполняются на свой страх и риск. Инструмент создан для спасения данных в ситуации, когда официальные утилиты Apple предлагают только полное стирание устройства.

---

## Сборка из исходников (для разработчиков)

Если ты не хочешь использовать готовые бинарники из Releases и предпочитаешь собрать всё самостоятельно:

1. Установи [MSYS2](https://www.msys2.org/) и открой терминал **MSYS2 UCRT64**.
2. Выполни сборку свежего `libtatsu` + `libimobiledevice 1.4+` + `idevicerestore` (`git master`):
   ```bash
   bash scripts/build_from_source.sh
   ```
3. *(Опционально)* Собери автономный portable-архив для Windows:
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/package_portable.ps1
   ```

Подробнее о внутренней механике бага `06A6.0064`, формуле `MinimumSystemPartition × 1.05` и особенностях Windows USB-стека читай в [`docs/HOW_IT_WORKS.md`](docs/HOW_IT_WORKS.md).

---

## Структура проекта

```text
├── run.bat                      # Запуск мастера в один клик (Windows)
├── fix_error_1110.ps1           # Интерактивный мастер восстановления без потери данных
├── scripts/
│   ├── patch_manifest.ps1       # Безопасный XML-патчер BuildManifest.plist (только Update)
│   ├── build_from_source.sh     # Сборка свежего idevicerestore в MSYS2 UCRT64
│   └── package_portable.ps1     # Сборка portable ZIP (бинарники + DLL + ca-bundle.crt)
├── docs/
│   └── HOW_IT_WORKS.md          # Технический разбор бага 06A6.0064 / install_splat
├── LICENSE                      # LGPL-3.0
└── README.md
```

---

## Благодарности и лицензия

- Проект использует открытые инструменты экосистемы **[libimobiledevice](https://github.com/libimobiledevice)** (`idevicerestore`, `libimobiledevice`, `libtatsu`, `libirecovery`, `libusbmuxd`, `libplist`, `libimobiledevice-glue`), распространяемые по лицензиям GPL-2.0 / LGPL-2.1 / LGPL-3.0.
- Метод обхода `0x6A6 (install_splat)` через `MinimumSystemPartition` основан на исследовании сообщества в [libimobiledevice/idevicerestore#734](https://github.com/libimobiledevice/idevicerestore/issues/734).
- Лицензия данного репозитория — **GNU Lesser General Public License v3.0** ([LICENSE](LICENSE)).

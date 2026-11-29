#!/usr/bin/env bash
# ==============================================================================
# Сборка актуального idevicerestore (с libtatsu и libimobiledevice 1.4+)
# в среде MSYS2 UCRT64 на Windows.
#
# Официальный пакет idevicerestore в MSYS2 (1.0.0) устарел и не поддерживает
# Cryptex / Splat современных iOS 18 / 26 / 27. Этот скрипт собирает свежий
# master из репозиториев libimobiledevice в локальную папку ./local.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_DIR="$ROOT_DIR/src"
PREFIX="$ROOT_DIR/local"

export MSYSTEM=UCRT64
export PATH="$PREFIX/bin:/ucrt64/bin:/usr/bin:/bin:/c/Program Files/Git/cmd:$PATH"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:/ucrt64/lib/pkgconfig"
export CPPFLAGS="-I$PREFIX/include -I/ucrt64/include"
export LDFLAGS="-L$PREFIX/lib -L/ucrt64/lib"
# GCC 14-16 по умолчанию использует C23 и строгие проверки; libsrp6a-sha512 требует gnu11 + STDC_HEADERS
export CFLAGS="-O2 -std=gnu11 -DSTDC_HEADERS=1"

if [ "${SKIP_PACMAN:-0}" != "1" ]; then
  echo "=== 1/5: Установка зависимостей в MSYS2 UCRT64 ==="
  pacman -Sy --needed --noconfirm \
    make autoconf automake-wrapper libtool pkgconf git \
    mingw-w64-ucrt-x86_64-gcc \
    mingw-w64-ucrt-x86_64-libplist \
    mingw-w64-ucrt-x86_64-libusbmuxd \
    mingw-w64-ucrt-x86_64-libimobiledevice-glue \
    mingw-w64-ucrt-x86_64-libirecovery \
    mingw-w64-ucrt-x86_64-libzip \
    mingw-w64-ucrt-x86_64-curl \
    mingw-w64-ucrt-x86_64-openssl \
    mingw-w64-ucrt-x86_64-zlib \
    mingw-w64-ucrt-x86_64-ca-certificates \
    mingw-w64-ucrt-x86_64-pkgconf
fi

mkdir -p "$SRC_DIR" "$PREFIX"
NPROC="$(nproc)"

clone_or_update() {
  local name="$1"
  local url="https://github.com/libimobiledevice/${name}.git"
  if [ ! -d "$SRC_DIR/$name" ]; then
    git -c core.autocrlf=false clone --depth 50 "$url" "$SRC_DIR/$name"
  else
    git -C "$SRC_DIR/$name" pull --ff-only || true
  fi
  git -C "$SRC_DIR/$name" config core.autocrlf false
  git -C "$SRC_DIR/$name" config core.eol lf
  git -C "$SRC_DIR/$name" checkout-index -f -a
  chmod +x "$SRC_DIR/$name/autogen.sh" "$SRC_DIR/$name/git-version-gen" 2>/dev/null || true
}

echo "=== 2/5: Клонирование репозиториев libimobiledevice ==="
clone_or_update "libtatsu"
clone_or_update "libimobiledevice"
clone_or_update "idevicerestore"

echo "=== 3/5: Сборка libtatsu ==="
cd "$SRC_DIR/libtatsu"
RELEASE_VERSION=1.0.5 NOCONFIGURE=1 ./autogen.sh
./configure --prefix="$PREFIX"
make -j"$NPROC"
make install

echo "=== 4/5: Сборка libimobiledevice ==="
cd "$SRC_DIR/libimobiledevice"
RELEASE_VERSION=1.4.0 NOCONFIGURE=1 ./autogen.sh
./configure --prefix="$PREFIX" --without-cython --with-openssl
make -j"$NPROC"
make install

echo "=== 5/5: Сборка idevicerestore ==="
cd "$SRC_DIR/idevicerestore"
RELEASE_VERSION=1.0.0-git NOCONFIGURE=1 ./autogen.sh
./configure --prefix="$PREFIX"
make -j"$NPROC"
make install

echo ""
echo "=== СБОРКА ЗАВЕРШЕНА ==="
"$PREFIX/bin/idevicerestore.exe" --version
echo "Для создания portable-архива запусти: powershell -File scripts/package_portable.ps1"

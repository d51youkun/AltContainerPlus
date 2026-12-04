#!/bin/bash
# AltContainerPlus 7.9.0: build the C libraries that the prebuilt
# minimuxer (SideStore/minimuxer, release tag "build") links against:
# libimobiledevice + libplist + libusbmuxd + OpenSSL (static, iOS
# arm64). The minimuxer release ships only its own archive, and
# SideStore's historical builds compiled these from source as well.
# Output is installed into Vendor/imobiledevice (cached by CI).
set -euo pipefail

PREFIX="$PWD/Vendor/imobiledevice"
if [ -f "$PREFIX/lib/libimobiledevice-1.0.a" ]; then
    echo "imobiledevice deps already present, skipping build"
    exit 0
fi

WORK="$PWD/.deps-src"
mkdir -p "$WORK" "$PREFIX"
cd "$WORK"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
MIN_IOS="15.0"
HOST_TRIPLE="aarch64-apple-darwin"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"

# OpenSSL configures itself via its ios64-xcrun target; keep our
# cross flags out of its way and build it in a clean subshell.
if [ ! -f "$PREFIX/lib/libssl.a" ]; then
    curl -fL -o openssl.tar.gz https://www.openssl.org/source/openssl-1.1.1w.tar.gz
    tar xzf openssl.tar.gz
    (cd openssl-1.1.1w && \
        env -i PATH="$PATH" HOME="$HOME" ./Configure ios64-xcrun \
            -no-shared -no-dso -no-hw -no-engine -no-asm \
            --prefix="$PREFIX" --openssldir="$PREFIX/ssl" && \
        env -i PATH="$PATH" HOME="$HOME" make -j4 build_libs && \
        env -i PATH="$PATH" HOME="$HOME" make install_dev)
fi

export CC="$(xcrun --find clang)"
export CXX="$(xcrun --find clang++)"
# Legacy C code (2020-era releases) under a modern clang: keep the
# old implicit-declaration diagnostics as warnings, not errors.
export CFLAGS="-arch arm64 -isysroot $SDK -miphoneos-version-min=$MIN_IOS -O2 -Wno-implicit-function-declaration -Wno-implicit-int -Wno-int-conversion -Wno-return-mismatch -Wno-deprecated-declarations -Wno-unused-variable -Wno-unused-but-set-variable"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-arch arm64 -isysroot $SDK -miphoneos-version-min=$MIN_IOS"
export CPPFLAGS="-I$PREFIX/include"
export LIBS="-L$PREFIX/lib"

build_autotools() {
    local name="$1" url="$2" tarball="$3" extra_flags="$4"
    if [ -f "$PREFIX/lib/$5" ]; then
        echo "$name already built"
        return
    fi
    curl -fL -o "$tarball" "$url"
    tar xf "$tarball"
    (cd "${tarball%.tar.bz2}" && \
        ./configure --host="$HOST_TRIPLE" --prefix="$PREFIX" \
            --enable-static --disable-shared $extra_flags && \
        make -j4 && make install)
}

build_autotools libplist \
    https://github.com/libimobiledevice/libplist/releases/download/2.2.0/libplist-2.2.0.tar.bz2 \
    libplist-2.2.0.tar.bz2 "--without-cython" "libplist-2.0.a"

build_autotools libusbmuxd \
    https://github.com/libimobiledevice/libusbmuxd/releases/download/2.0.2/libusbmuxd-2.0.2.tar.bz2 \
    libusbmuxd-2.0.2.tar.bz2 "" "libusbmuxd-2.0.a"

build_autotools libimobiledevice \
    https://github.com/libimobiledevice/libimobiledevice/releases/download/1.3.0/libimobiledevice-1.3.0.tar.bz2 \
    libimobiledevice-1.3.0.tar.bz2 "" "libimobiledevice-1.0.a"

ls -la "$PREFIX/lib"

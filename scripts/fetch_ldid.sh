#!/usr/bin/env bash
#
# fetch_ldid.sh — modern ldid for LdidSigner (9.4.8)
#
# Usage: fetch_ldid.sh <storeapp dir> <AltSign build products dir> <AltSign checkout dir>
#
# The pinned AltSign (2020) bundles an equally old ldid whose
# signatures (SHA-1 primary CodeDirectory, no DER entitlements)
# installd on iOS 27.3 rejects with 0xe8008029. The store now
# signs with a current ldid (SideStore/ldid, pinned below —
# the same signer SideStore ships) compiled into StoreApp via
# LdidSigner.mm. This script:
#   1. fetches SideStore/ldid + its libplist submodule and
#      copies the sources into storeapp/Vendor/ldid
#   2. prepares an AltOpenSSL.framework link copy from the
#      AltSign build products (AltSign's own OpenSSL 1.0.2,
#      renamed to match the copy packaging embeds in the host
#      app) so LdidSigner can link it directly
#   3. normalizes the OpenSSL headers into
#      storeapp/Vendor/AltOpenSSLHeaders/openssl/*.h
#
set -euo pipefail

STOREAPP_DIR="$1"
ALTSIGN_PRODUCTS="$2"
ALTSIGN_CHECKOUT="$3"
LDID_COMMIT="040463e328a4daf4756e49bf4682092a065c0f34"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone https://github.com/SideStore/ldid.git "$WORK/ldid"
git -C "$WORK/ldid" checkout "$LDID_COMMIT"
git -C "$WORK/ldid" submodule update --init libplist

LDID_DIR="$STOREAPP_DIR/Vendor/ldid"
rm -rf "$LDID_DIR"
mkdir -p "$LDID_DIR/libplist-src" \
         "$LDID_DIR/libplist/include" \
         "$LDID_DIR/libplist/src" \
         "$LDID_DIR/libplist/libcnary/include"
cp "$WORK/ldid/ldid.cpp" "$WORK/ldid/ldid.hpp" "$WORK/ldid/lookup2.c" "$LDID_DIR/"
# Same libplist source list SideStore's Package.swift compiles.
for f in base64 bplist bytearray common hashtable jplist jsmn oplist \
         out-default out-limd out-plutil plist ptrarray time64 xplist; do
    cp "$WORK/ldid/libplist/src/$f.c" "$LDID_DIR/libplist-src/"
done
cp "$WORK/ldid/libplist/libcnary/node.c" \
   "$WORK/ldid/libplist/libcnary/node_list.c" \
   "$LDID_DIR/libplist-src/"
cp -r "$WORK/ldid/libplist/include/." "$LDID_DIR/libplist/include/"
cp "$WORK/ldid/libplist/src/"*.h "$LDID_DIR/libplist/src/"
cp -r "$WORK/ldid/libplist/libcnary/include/." "$LDID_DIR/libplist/libcnary/include/"
echo "ldid sources copied to $LDID_DIR"

# AltOpenSSL link copy: same rename packaging applies to the
# embedded copy (binary name, install name, Info.plist), so
# StoreApp's @rpath/AltOpenSSL.framework/AltOpenSSL reference
# resolves to the single embedded copy at runtime.
FW="$STOREAPP_DIR/Vendor/AltSignBuild/AltOpenSSL.framework"
rm -rf "$FW"
cp -r "$ALTSIGN_PRODUCTS/openssl.framework" "$FW"
mv "$FW/openssl" "$FW/AltOpenSSL"
install_name_tool -id @rpath/AltOpenSSL.framework/AltOpenSSL "$FW/AltOpenSSL"
PLISTBUDDY=/usr/libexec/PlistBuddy
$PLISTBUDDY -c "Set :CFBundleExecutable AltOpenSSL" "$FW/Info.plist" || true
$PLISTBUDDY -c "Set :CFBundleName AltOpenSSL" "$FW/Info.plist" || true
$PLISTBUDDY -c "Set :CFBundleIdentifier com.d51youkun.AltOpenSSL" "$FW/Info.plist" || true
file "$FW/AltOpenSSL"

# OpenSSL headers, normalized to Vendor/AltOpenSSLHeaders/openssl/
HEADERS_DIR="$STOREAPP_DIR/Vendor/AltOpenSSLHeaders"
rm -rf "$HEADERS_DIR"
mkdir -p "$HEADERS_DIR"
if [ -f "$FW/Headers/openssl/pkcs12.h" ]; then
    cp -r "$FW/Headers/openssl" "$HEADERS_DIR/"
elif [ -f "$FW/Headers/pkcs12.h" ]; then
    cp -r "$FW/Headers" "$HEADERS_DIR/openssl"
else
    HEADER="$(find "$ALTSIGN_CHECKOUT/Dependencies/OpenSSL" -name pkcs12.h | head -n 1)"
    if [ -z "$HEADER" ]; then
        echo "エラー: OpenSSL ヘッダ（pkcs12.h）が見つかりません" >&2
        exit 1
    fi
    cp -r "$(dirname "$HEADER")" "$HEADERS_DIR/openssl"
fi
test -f "$HEADERS_DIR/openssl/pkcs12.h"
# opensslconf.h in this OpenSSL build dispatches to a
# per-architecture opensslconf-<arch>.h that does not sit
# beside pkcs12.h; gather any such headers from the framework
# and the AltSign checkout so the include resolves.
find "$FW" "$ALTSIGN_CHECKOUT/Dependencies/OpenSSL" -name 'opensslconf-*.h' -print 2>/dev/null | while read -r conf; do
    echo "copying $conf"
    cp "$conf" "$HEADERS_DIR/openssl/"
done
ls "$HEADERS_DIR/openssl" | grep -i conf || true
echo "OpenSSL headers ready: $HEADERS_DIR/openssl"

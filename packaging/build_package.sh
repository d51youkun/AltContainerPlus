#!/bin/bash
# StickContainer 9.4.4 (rebuild) packaging.
# Mirrors upstream LiveContainer nightly (f7965ef) packaging, with:
#   - host rebranded to "StickContainer", version 9.4.4
#   - the SideStore-based built-in store REMOVED entirely (no
#     SideStoreApp.framework, no SideStoreSupport.framework, no
#     sidestore URL schemes / app groups / settings toggle)
#   - the new integrated store app (AltStore signing + StikDebug
#     idevice, built from ../storeapp) embedded as StoreApp.framework
#   - full package additionally embeds StikDebug (pinned 3.2.2)
#
# Usage: build_package.sh <archive.xcarchive> <packaging dir> <StoreApp.app> <output dir>
# Produces: StickContainer-Lite.ipa (host + integrated store), StickContainer.ipa (+ StikDebug)
set -x

ARCHIVE="$1"
PACKAGING_DIR="$2"
STORE_APP="$3"
OUT_DIR="$4"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
PACKAGING_DIR="$(cd "$PACKAGING_DIR" && pwd)"
STORE_APP="$(cd "$(dirname "$STORE_APP")" && pwd)/$(basename "$STORE_APP")"

cd "$(mktemp -d)"
echo "Working in $(pwd)"

wget -q https://github.com/LiveContainer/dylibify/releases/download/1.0/dylibify
chmod +x dylibify
brew install ldid >/dev/null 2>&1 || true

# move lc to working folder
cp -r "$ARCHIVE/Products/Applications" Payload
INFO_PLIST=Payload/LiveContainer.app/Info.plist
PLISTBUDDY=/usr/libexec/PlistBuddy

# host rebrand + version
$PLISTBUDDY -c "Set :CFBundleDisplayName StickContainer" "$INFO_PLIST"
$PLISTBUDDY -c "Set :CFBundleShortVersionString 9.4.4" "$INFO_PLIST"
$PLISTBUDDY -c "Set :CFBundleVersion 9.4.4" "$INFO_PLIST"

# App Intents metadata: the "Refresh All Apps" intent and its
# AppShortcutsProvider live in LiveContainerSwiftUI.framework,
# and Xcode only generated Metadata.appintents inside the
# framework — the app bundle itself had none in 9.0.0, so
# Shortcuts only offered the generic "Launch App" action.
# Copy the framework's metadata to the app level so the intent
# is registered for the app.
if [ ! -d Payload/LiveContainer.app/Metadata.appintents ] && [ -d Payload/LiveContainer.app/Frameworks/LiveContainerSwiftUI.framework/Metadata.appintents ]; then
  cp -r Payload/LiveContainer.app/Frameworks/LiveContainerSwiftUI.framework/Metadata.appintents Payload/LiveContainer.app/Metadata.appintents
fi

# Remove the SideStore support framework shipped in the archive: the
# SideStore-based store is gone in 8.1.0 and nothing may load it.
rm -rf Payload/LiveContainer.app/Frameworks/SideStoreSupport.framework
rm -rf Payload/LiveContainer.app/Frameworks/SideStoreApp.framework

# apple.pem (Apple root chain ALTSigner reads from the bundle
# containing its class): place it in the host app bundle and the
# host SwiftUI framework as well as the store framework below,
# so signing works whichever copy of the class the runtime
# registered first. The build scripts copy it into the
# packaging directory from the AltSign checkout.
if [ -f "$PACKAGING_DIR/apple.pem" ]; then
  cp "$PACKAGING_DIR/apple.pem" Payload/LiveContainer.app/apple.pem
  if [ -d Payload/LiveContainer.app/Frameworks/LiveContainerSwiftUI.framework ]; then
    cp "$PACKAGING_DIR/apple.pem" Payload/LiveContainer.app/Frameworks/LiveContainerSwiftUI.framework/apple.pem
  fi
fi

# AltSign: ONE dynamic copy in the host app's Frameworks.
# The host framework and StoreApp both link it via
# @executable_path/Frameworks. Until 9.4.1 AltSign (and its
# OpenSSL/ldid) was statically linked into both, duplicating
# every ObjC class in the process.
# 9.4.3: dynamic AltSign also needs ITS OWN OpenSSL 1.0.2-era
# openssl.framework (lowercase) beside it. 9.4.2 omitted it and
# dyld resolved @rpath/openssl.framework/openssl to upstream's
# OpenSSL.framework 3.6.x (case-insensitive match), which lacks
# symbols AltSign imports, crashing the host instantly at launch.
# The two OpenSSL copies cannot keep names that differ only by
# case: on the case-insensitive filesystem they collide (copying
# openssl.framework over the archive's OpenSSL.framework deletes
# the copy ZSign.dylib needs). So AltSign's copy is renamed to
# AltOpenSSL.framework and both install names are rewritten.
if [ -d "$PACKAGING_DIR/AltSign.framework" ]; then
  if [ ! -d "$PACKAGING_DIR/openssl.framework" ]; then
    echo "ERROR: packaging/openssl.framework is missing; AltSign would crash at launch" >&2
    exit 1
  fi
  rm -rf Payload/LiveContainer.app/Frameworks/AltSign.framework
  cp -r "$PACKAGING_DIR/AltSign.framework" Payload/LiveContainer.app/Frameworks/AltSign.framework
  rm -rf Payload/LiveContainer.app/Frameworks/AltOpenSSL.framework
  cp -r "$PACKAGING_DIR/openssl.framework" Payload/LiveContainer.app/Frameworks/AltOpenSSL.framework
  mv Payload/LiveContainer.app/Frameworks/AltOpenSSL.framework/openssl Payload/LiveContainer.app/Frameworks/AltOpenSSL.framework/AltOpenSSL
  # 9.4.4: keep the renamed framework internally consistent.
  # 9.4.3 renamed the binary but left Info.plist untouched, so
  # CFBundleExecutable still said "openssl" (and the bundle ID
  # still duplicated upstream OpenSSL.framework's). External
  # signers (isideload/iloader) read CFBundleExecutable to find
  # the binary to sign and failed with "AltOpenSSL.framework/
  # openssl: No such file or directory". Executable name,
  # CFBundleExecutable, CFBundleName and the install name tail
  # must all agree, and the bundle ID must be its own.
  ALTOPENSSL_PLIST=Payload/LiveContainer.app/Frameworks/AltOpenSSL.framework/Info.plist
  $PLISTBUDDY -c "Set :CFBundleExecutable AltOpenSSL" "$ALTOPENSSL_PLIST"
  $PLISTBUDDY -c "Set :CFBundleName AltOpenSSL" "$ALTOPENSSL_PLIST"
  $PLISTBUDDY -c "Set :CFBundleIdentifier com.d51youkun.AltOpenSSL" "$ALTOPENSSL_PLIST"
  install_name_tool -id @rpath/AltOpenSSL.framework/AltOpenSSL Payload/LiveContainer.app/Frameworks/AltOpenSSL.framework/AltOpenSSL
  install_name_tool -change @rpath/openssl.framework/openssl @rpath/AltOpenSSL.framework/AltOpenSSL Payload/LiveContainer.app/Frameworks/AltSign.framework/AltSign
  ldid -S"" Payload/LiveContainer.app/Frameworks/AltSign.framework/AltSign
  ldid -S"" Payload/LiveContainer.app/Frameworks/AltOpenSSL.framework/AltOpenSSL
fi

# Integrated store app -> StoreApp.framework
cp -r "$STORE_APP" ./Payload/LiveContainer.app/Frameworks/StoreApp.framework
FW=Payload/LiveContainer.app/Frameworks/StoreApp.framework
./dylibify ./$FW/StoreApp ./$FW/StoreApp.dylib
rm ./$FW/StoreApp
mv ./$FW/StoreApp.dylib ./$FW/StoreApp
ldid -S"" ./$FW/StoreApp
cp "$PACKAGING_DIR/LCAppInfo-Store.plist" ./$FW/LCAppInfo.plist
if [ -f "$PACKAGING_DIR/apple.pem" ]; then
  cp "$PACKAGING_DIR/apple.pem" ./$FW/apple.pem
fi

# package Lite (host + integrated store)
zip -qry "$OUT_DIR/StickContainer-Lite.ipa" Payload -x "._*" -x ".DS_Store" -x "__MACOSX"

# Full package: add embedded StikDebug (pinned 3.2.2)
wget -q https://github.com/StikDebug/StikDebug/releases/download/3.2.2/StikDebug-3.2.2.ipa -O StikDebug.ipa
mkdir sd
(cd sd && unzip -q ../StikDebug.ipa)
mv sd/Payload/StikDebug.app ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework
SFW=Payload/LiveContainer.app/Frameworks/StikDebugApp.framework
./dylibify ./$SFW/StikDebug ./$SFW/StikDebug.dylib
rm ./$SFW/StikDebug
mv ./$SFW/StikDebug.dylib ./$SFW/StikDebug
ldid -S"" ./$SFW/StikDebug
cp "$PACKAGING_DIR/LCAppInfo-StikDebug.plist" ./$SFW/LCAppInfo.plist

zip -qry "$OUT_DIR/StickContainer.ipa" Payload -x "._*" -x ".DS_Store" -x "__MACOSX"

ls -la "$OUT_DIR"

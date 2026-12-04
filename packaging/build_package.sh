#!/bin/bash
# AltContainerPlus 8.0.0 (rebuild) packaging.
# Adapted from upstream LiveContainer 3.8.0 .github/build_github.sh.
#
# Usage: build_package.sh <LiveContainer.app> <packaging dir> <store-ja dir> <output dir>
# Produces in <output dir>:
#   AltContainer-Lite.ipa  (host + built-in store "AltContainer" (SideStore-based))
#   AltContainer.ipa       (Lite + built-in StikDebug)
set -e
set -x

APP_PATH="$1"
PACKAGING_DIR="$2"
STORE_JA_DIR="$3"
OUT_DIR="$4"
mkdir -p "$OUT_DIR"

cd "$(mktemp -d)"
echo "Working in $(pwd)"

# dylibify tool (same pinned asset upstream uses)
wget -q https://github.com/LiveContainer/LiveContainer/releases/download/v2.0.0/dylibify.zip
unzip -q dylibify.zip
mv dylibify/dylibify .
chmod +x dylibify

# SideStore (LiveContainer fork) nightly IPA -> SideStoreApp.framework
wget -q https://github.com/LiveContainer/SideStore/releases/download/nightly/SideStore.ipa
unzip -q SideStore.ipa
./dylibify Payload/SideStore.app SideStoreApp.framework/SideStore --skip-signing
ldid -S"" SideStoreApp.framework/SideStore
cp "$PACKAGING_DIR/LCAppInfo-SideStore.plist" SideStoreApp.framework/LCAppInfo.plist
# Rebrand the built-in store to "AltContainer" and inject Japanese resources.
PLISTBUDDY=/usr/libexec/PlistBuddy
$PLISTBUDDY -c "Set :CFBundleDisplayName AltContainer" SideStoreApp.framework/Info.plist
$PLISTBUDDY -c "Set :CFBundleName AltContainer" SideStoreApp.framework/Info.plist || true
mkdir -p SideStoreApp.framework/ja.lproj
cp "$STORE_JA_DIR/Localizable.strings" SideStoreApp.framework/ja.lproj/Localizable.strings

# Host app
mkdir Payload
cp -r "$APP_PATH" Payload/LiveContainer.app
INFO_PLIST=Payload/LiveContainer.app/Info.plist
$PLISTBUDDY -c "Set :CFBundleDisplayName AltContainer" "$INFO_PLIST"
$PLISTBUDDY -c "Set :CFBundleShortVersionString 8.0.0" "$INFO_PLIST"
$PLISTBUDDY -c "Set :CFBundleVersion 8.0.0" "$INFO_PLIST"
$PLISTBUDDY -c "Add :ALTAppGroups array" "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :ALTAppGroups:0 string group.com.SideStore.SideStore" "$INFO_PLIST" || true
$PLISTBUDDY -c "Delete :UIApplicationSceneManifest" "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :CFBundleURLTypes:1 dict" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:1:CFBundleURLName string com.SideStore.SideStore" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes array" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes:0 string sidestore" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2 dict" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2:CFBundleURLName string com.kdt.livecontainer" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes array" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes:0 string sidestore-com.kdt.livecontainer" "$INFO_PLIST"
$PLISTBUDDY -c "Add :INIntentsSupported array" "$INFO_PLIST"
$PLISTBUDDY -c "Add :INIntentsSupported:0 string INSendMessageIntent" "$INFO_PLIST"
$PLISTBUDDY -c "Add :INIntentsSupported:1 string INSearchForMessagesIntent" "$INFO_PLIST"
$PLISTBUDDY -c "Add :INIntentsSupported:2 string INSetMessageAttributeIntent" "$INFO_PLIST"
$PLISTBUDDY -c "Add :NSSupportsLiveActivities bool true" "$INFO_PLIST"
$PLISTBUDDY -c "Add :NSBonjourServices array" "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :NSBonjourServices:0 string _altserver._tcp" "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :NSBonjourServices:1 string _lovett._tcp" "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :NSCameraUsageDescription string AltContainer needs camera access for the built-in store." "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :NSMicrophoneUsageDescription string AltContainer needs microphone access for the built-in store." "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :NSLocalNetworkUsageDescription string AltContainer uses the local network to communicate with the built-in store and enable JIT." "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :NSLocationWhenInUseUsageDescription string AltContainer uses your location for the built-in store." "$INFO_PLIST" || true
$PLISTBUDDY -c "Add :NSLocationAlwaysAndWhenInUseUsageDescription string AltContainer uses your location for the built-in store." "$INFO_PLIST" || true

cp -r SideStoreApp.framework Payload/LiveContainer.app/Frameworks/
zip -qry "$OUT_DIR/AltContainer-Lite.ipa" Payload

# Full package: add built-in StikDebug (pinned 3.2.2)
wget -q https://github.com/StikDebug/StikDebug/releases/download/3.2.2/StikDebug-3.2.2.ipa -O StikDebug.ipa
mkdir sd && cd sd && unzip -q ../StikDebug.ipa && cd ..
./dylibify sd/Payload/StikDebug.app StikDebugApp.framework/StikDebug --skip-signing
ldid -S"" StikDebugApp.framework/StikDebug
cp "$PACKAGING_DIR/LCAppInfo-StikDebug.plist" StikDebugApp.framework/LCAppInfo.plist
cp -r StikDebugApp.framework Payload/LiveContainer.app/Frameworks/
zip -qry "$OUT_DIR/AltContainer.ipa" Payload

ls -la "$OUT_DIR"

#!/bin/bash
# AltContainerPlus 8.0.0 (rebuild) packaging.
# Mirrors upstream LiveContainer nightly (f7965ef) .github/build_github.sh, with:
#   - host rebranded to "AltContainer", version 8.0.0
#   - built-in store rebranded to "AltContainer" + ja.lproj injected
#   - full package additionally embeds StikDebug (pinned 3.2.2)
#
# Usage: build_package.sh <archive.xcarchive> <packaging dir> <store-ja dir> <output dir>
# Produces: AltContainer-Lite.ipa (host + built-in store), AltContainer.ipa (+ StikDebug)
set -x

ARCHIVE="$1"
PACKAGING_DIR="$2"
STORE_JA_DIR="$3"
OUT_DIR="$4"
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
PACKAGING_DIR="$(cd "$PACKAGING_DIR" && pwd)"
STORE_JA_DIR="$(cd "$STORE_JA_DIR" && pwd)"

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
$PLISTBUDDY -c "Set :CFBundleDisplayName AltContainer" "$INFO_PLIST"
$PLISTBUDDY -c "Set :CFBundleShortVersionString 8.0.0" "$INFO_PLIST"
$PLISTBUDDY -c "Set :CFBundleVersion 8.0.0" "$INFO_PLIST"

# temporarily move sidestore support framework to tmp
mkdir tmp
mv Payload/LiveContainer.app/Frameworks/SideStoreSupport.framework ./tmp

# put sidestore related keys into Info.plist and settings bundle (upstream)
$PLISTBUDDY -c 'Add :ALTAppGroups array' "$INFO_PLIST"
$PLISTBUDDY -c 'Add :ALTAppGroups: string group.com.SideStore.SideStore' "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:1 dict" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:1:CFBundleURLName string com.kdt.livecontainer.sidestoreurlscheme" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes array" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes:0 string sidestore" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2 dict" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2:CFBundleURLName string com.kdt.livecontainer.sidestorebackupurlscheme" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes array" "$INFO_PLIST"
$PLISTBUDDY -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes:0 string sidestore-com.kdt.livecontainer" "$INFO_PLIST"
$PLISTBUDDY -c "Add :INIntentsSupported array" "$INFO_PLIST"
$PLISTBUDDY -c "Add :INIntentsSupported:0 string RefreshAllIntent" "$INFO_PLIST"
$PLISTBUDDY -c "Add :INIntentsSupported:1 string ViewAppIntent" "$INFO_PLIST"
$PLISTBUDDY -c "Add :NSUserActivityTypes array" "$INFO_PLIST"
$PLISTBUDDY -c "Add :NSUserActivityTypes:0 string RefreshAllIntent" "$INFO_PLIST"
$PLISTBUDDY -c "Add :NSUserActivityTypes:1 string ViewAppIntent" "$INFO_PLIST"
$PLISTBUDDY -c "Add :PreferenceSpecifiers:3:Type string PSToggleSwitchSpecifier" Payload/LiveContainer.app/Settings.bundle/Root.plist
$PLISTBUDDY -c "Add :PreferenceSpecifiers:3:Title string Open SideStore" Payload/LiveContainer.app/Settings.bundle/Root.plist
$PLISTBUDDY -c "Add :PreferenceSpecifiers:3:Key string LCOpenSideStore" Payload/LiveContainer.app/Settings.bundle/Root.plist
$PLISTBUDDY -c "Add :PreferenceSpecifiers:3:DefaultValue bool false" Payload/LiveContainer.app/Settings.bundle/Root.plist

# download SideStore (LiveContainer fork nightly)
cd tmp
wget -q https://github.com/LiveContainer/SideStore/releases/download/nightly/SideStore.ipa
unzip -q SideStore.ipa
cd ..

# SideStore -> SideStoreApp.framework
mv ./tmp/Payload/SideStore.app ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework
FW=Payload/LiveContainer.app/Frameworks/SideStoreApp.framework
./dylibify ./$FW/SideStore ./$FW/SideStore.dylib
rm ./$FW/SideStore
mv ./$FW/SideStore.dylib ./$FW/SideStore
ldid -S"" ./$FW/SideStore
cp "$PACKAGING_DIR/LCAppInfo-SideStore.plist" ./$FW/LCAppInfo.plist

# rebrand the built-in store to "AltContainer" and inject Japanese resources
$PLISTBUDDY -c "Set :CFBundleDisplayName AltContainer" ./$FW/Info.plist || $PLISTBUDDY -c "Add :CFBundleDisplayName string AltContainer" ./$FW/Info.plist
$PLISTBUDDY -c "Set :CFBundleName AltContainer" ./$FW/Info.plist || $PLISTBUDDY -c "Add :CFBundleName string AltContainer" ./$FW/Info.plist || true
mkdir -p ./$FW/ja.lproj
cp "$STORE_JA_DIR/Localizable.strings" ./$FW/ja.lproj/Localizable.strings

# restore the sidestore support framework
mv ./tmp/SideStoreSupport.framework Payload/LiveContainer.app/Frameworks

# copy intents
cp ./$FW/Intents.intentdefinition ./Payload/LiveContainer.app/ || true
cp ./$FW/ViewApp.intentdefinition ./Payload/LiveContainer.app/ || true
cp -r ./$FW/Metadata.appintents ./Payload/LiveContainer.app/Metadata.appintents || true
sed -i '' 's/9SideStore20RefreshAllAppsIntentV/16SideStoreSupport20RefreshAllAppsIntentV/g' ./Payload/LiveContainer.app/Metadata.appintents/extract.actionsdata || true
sed -i '' 's/9SideStore26RefreshAllAppsWidgetIntentV/16SideStoreSupport26RefreshAllAppsWidgetIntentV/g' ./Payload/LiveContainer.app/Metadata.appintents/extract.actionsdata || true

# AltWidgetExtension -> LiveWidgetExtension
mv ./$FW/PlugIns/AltWidgetExtension.appex ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex
$PLISTBUDDY -c "Set :CFBundleIdentifier com.kdt.livecontainer.LiveWidget" ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/Info.plist
$PLISTBUDDY -c "Set :CFBundleExecutable LiveWidgetExtension" ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/Info.plist
mv ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/AltWidgetExtension ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension
ldid -S"$PACKAGING_DIR/LiveWidgetExtension_adhoc.xml" ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension

# package Lite (host + built-in store)
zip -qry "$OUT_DIR/AltContainer-Lite.ipa" Payload -x "._*" -x ".DS_Store" -x "__MACOSX"

# Full package: add built-in StikDebug (pinned 3.2.2)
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

zip -qry "$OUT_DIR/AltContainer.ipa" Payload -x "._*" -x ".DS_Store" -x "__MACOSX"

ls -la "$OUT_DIR"

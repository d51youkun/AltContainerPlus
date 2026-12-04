# copy lc
wget https://github.com/LiveContainer/dylibify/releases/download/1.0/dylibify
chmod +x dylibify
brew install ldid

# move lc to working folder
mv "$archive_path.xcarchive/Products/Applications" Payload

# temporarily move sidestore support framrwork to tmp before zip
mkdir tmp
mv Payload/LiveContainer.app/Frameworks/SideStoreSupport.framework ./tmp

# AltContainerPlus: bundle StikDebug so it is pre-installed on first launch
mkdir -p Payload/LiveContainer.app/BundledApps
STIK_URL=$(python3 -c "
import json, urllib.request
try:
    req = urllib.request.Request('https://api.github.com/repos/StikDebug/StikDebug/releases/latest', headers={'User-Agent': 'AltContainerPlus-CI'})
    d = json.load(urllib.request.urlopen(req, timeout=30))
    print(next(a['browser_download_url'] for a in d['assets'] if a['name'].endswith('.ipa')))
except Exception:
    print('https://github.com/StikDebug/StikDebug/releases/download/3.2.2/StikDebug-3.2.2.ipa')
")
wget -O Payload/LiveContainer.app/BundledApps/StikDebug.ipa "$STIK_URL"

zip -r "$scheme.ipa" "Payload" -x "._*" -x ".DS_Store" -x "__MACOSX"

mv ./tmp/SideStoreSupport.framework Payload/LiveContainer.app/Frameworks

# put sidestore related keys into Info.plist and settings bundle
/usr/libexec/PlistBuddy -c 'Add :ALTAppGroups array' ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c 'Add :ALTAppGroups: string group.com.rileytestut.AltStore' ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLName string com.kdt.livecontainer.sidestoreurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes:0 string sidestore" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLName string com.kdt.livecontainer.sidestorebackupurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes:0 string sidestore-com.kdt.livecontainer" ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:3 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:3:CFBundleURLName string com.kdt.livecontainer.altstoreurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:3:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:3:CFBundleURLSchemes:0 string altstore" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:4 dict" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:4:CFBundleURLName string com.kdt.livecontainer.altstoreclassicurlscheme" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:4:CFBundleURLSchemes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:4:CFBundleURLSchemes:0 string altstore-classic" ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :INIntentsSupported array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :INIntentsSupported:0 string RefreshAllIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :INIntentsSupported:1 string ViewAppIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes array" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes:0 string RefreshAllIntent" ./Payload/LiveContainer.app/Info.plist
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes:1 string ViewAppIntent" ./Payload/LiveContainer.app/Info.plist

/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Type string PSToggleSwitchSpecifier" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Title string Open AltStore" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Key string LCOpenSideStore" ./Payload/LiveContainer.app/Settings.bundle/Root.plist
/usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:DefaultValue bool false" ./Payload/LiveContainer.app/Settings.bundle/Root.plist

# AltStore: the official 2.3.3 IPA, pinned (downloaded and cached by the
# workflow; fetched directly here when this script runs outside CI).
cd tmp
if [ -f ../AltStoreOfficial.ipa ]; then
  echo "AltStore IPA: official 2.3.3 (cached download)"
  cp ../AltStoreOfficial.ipa AltStore.ipa
else
  echo "AltStore IPA: official 2.3.3 (direct download)"
  wget -O AltStore.ipa "https://cdn.altstore.io/file/altstore/apps/altstore/2_3_3.ipa"
fi
unzip AltStore.ipa
cd ..

# AltStore (embedded in place of SideStore; internal folder/id names are kept
# stable so the host-side builtin machinery keeps working unchanged)
mv ./tmp/Payload/AltStore.app ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework
./dylibify ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/AltStore ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/AltStore.dylib
rm ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/AltStore
mv ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/AltStore.dylib ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/AltStore
ldid -S"" ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/AltStore
cp ./.github/sidelc/LCAppInfo.plist ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/

# The official IPA is iPhone-only and ships no Japanese resources:
# widen it to iPad and transplant the ja.lproj folders from the
# classic-ja tree (the same two locations the on-device store
# replacement transplants when a user installs an official IPA).
/usr/libexec/PlistBuddy -c "Add :UIDeviceFamily:1 integer 2" ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Info.plist
# AltContainerPlus: rebrand the builtin store's display name (bundle ID
# and internal names are unchanged for compatibility).
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName AltContainer" ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleName AltContainer" ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Info.plist
cp -R ./altstore-ja/AltStore/ja.lproj ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/ja.lproj
cp -R ./altstore-ja/AltStoreCore/ja.lproj ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Frameworks/AltStoreCore.framework/ja.lproj

# copy intents
cp ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Intents.intentdefinition ./Payload/LiveContainer.app/
cp ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/ViewApp.intentdefinition ./Payload/LiveContainer.app/
cp -r ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/Metadata.appintents ./Payload/LiveContainer.app/Metadata.appintents
sed -i '' 's/8AltStore20RefreshAllAppsIntentV/16SideStoreSupport20RefreshAllAppsIntentV/g' ./Payload/LiveContainer.app/Metadata.appintents/extract.actionsdata
sed -i '' 's/8AltStore26RefreshAllAppsWidgetIntentV/16SideStoreSupport26RefreshAllAppsWidgetIntentV/g' ./Payload/LiveContainer.app/Metadata.appintents/extract.actionsdata

# StikDebug (embedded with the same principle as the builtin store:
# framework-ized and run in-process with dontSign, instead of being
# provisioned as a signed guest app on first launch. The Lite build
# keeps the guest provisioning from BundledApps; the full build does
# not need the bundled IPA anymore, so drop it to save space.)
mkdir -p tmp/stik
cp ./Payload/LiveContainer.app/BundledApps/StikDebug.ipa tmp/stik/StikDebug.ipa
rm -f ./Payload/LiveContainer.app/BundledApps/StikDebug.ipa
cd tmp/stik
unzip -q StikDebug.ipa
cd ../..
mv ./tmp/stik/Payload/StikDebug.app ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework
./dylibify ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug.dylib
rm ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug
mv ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug.dylib ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug
ldid -S"" ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/StikDebug
cp ./.github/sidelc/LCAppInfo-StikDebug.plist ./Payload/LiveContainer.app/Frameworks/StikDebugApp.framework/LCAppInfo.plist
rm -rf ./tmp/stik

# AltWidgetExtension
mv ./Payload/LiveContainer.app/Frameworks/SideStoreApp.framework/PlugIns/AltWidgetExtension.appex ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.kdt.livecontainer.LiveWidget"  ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable LiveWidgetExtension"  ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/Info.plist
mv ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/AltWidgetExtension ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension

# Sign
rm -r .zsign_cache
find payloadlc/Payload -type d -name "_CodeSignature" -exec rm -r {} +

ldid -S.github/sidelc/LiveWidgetExtension_adhoc.xml ./Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex/LiveWidgetExtension

# package
zip -r "$scheme+SideStore.ipa" "Payload" -x "._*" -x ".DS_Store" -x "__MACOSX" 

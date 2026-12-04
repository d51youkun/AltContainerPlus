//
//  SideStoreHooks.m
//  LiveContainer
//
//  Created by s s on 2026/8/6.
//
#include "../LiveContainer/utils.h"
#include "../LiveContainer/LCSharedUtils.h"
#include "XPCServer.h"
#import <sys/sysctl.h>
#import <Security/Security.h>
#import <CoreData/CoreData.h>
@import UserNotifications;
@import UIKit;

@interface LCAuthorizedNotificationSettings : UNNotificationSettings
@end

@implementation LCAuthorizedNotificationSettings

- (UNAuthorizationStatus)authorizationStatus {
    return UNAuthorizationStatusAuthorized;
}

@end

static NSMutableDictionary<NSString *, UIWindow *> *SSVersionWindows;
static id SSSceneObserver;

@interface PassthroughWindow : UIWindow
@end

@implementation PassthroughWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event
{
    return nil;
}

@end

@implementation UNUserNotificationCenter(SideStoreHooks)

- (void)lc_addNotificationRequest:(UNNotificationRequest*)request
            withCompletionHandler:(void (^)(NSError* error))completionHandler {
    LiveProcessSideStoreHandler* handler = [PrivClass(LiveProcessSideStoreHandler) shared];
    [handler.server addNotificationRequest:request];
    if (completionHandler) {
        completionHandler(nil);
    }
}

- (void)lc_removePendingNotificationRequestsWithIdentifiers:(NSArray<NSString*>*)identifiers {
    LiveProcessSideStoreHandler* handler = [PrivClass(LiveProcessSideStoreHandler) shared];
    [handler.server removePendingNotificationRequestsWithIdentifiers:identifiers];
}

- (void)lc_getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings* settings))completionHandler {
    if (!completionHandler) {
        return;
    }

    UNNotificationSettings* settings = class_createInstance(LCAuthorizedNotificationSettings.class, 0);
    completionHandler(settings);
}

@end

@implementation NSBundle(SideStoreHooks)

+ (NSString*)hook_baseAltStoreAppGroupID {
    // Present the store's real app group, as an AltServer install would.
    // The builtin store is AltStore Classic (fork classic-ja branch),
    // whose base group is group.com.rileytestut.AltStore.
    return @"group.com.rileytestut.AltStore";
}

+ (NSString*)hook_appbundleIdentifier {
    return @"com.kdt.livecontainer";
}

+ (NSString*)hook_storeAppBundleIdentifier {
    return @"com.kdt.livecontainer";
}

- (NSString*)hook_altstoreAppGroup {
    // Match hook_baseAltStoreAppGroupID: the store believes it was
    // installed by AltServer with its own app group. The matching
    // container is emulated by the NSFileManager hook below.
    return @"group.com.rileytestut.AltStore";
}

+ (NSBundle*)hook_realMainBundle {
    if (!NSUserDefaults.isLiveProcess) return NSUserDefaults.lcMainBundle;
    
    static NSBundle* lcAppBundle = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lcAppBundle = [NSBundle bundleWithURL: NSUserDefaults.lcMainBundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent];
    });
    return lcAppBundle;
}

@end

@implementation NSFileManager(SideStoreHooks)

- (nullable NSURL *)hook_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
    if ([groupIdentifier isEqualToString:@"group.io.altstore.AltStore"] || [groupIdentifier isEqualToString:@"group.com.rileytestut.AltStore"]) {
        // Emulate the app group container an AltServer install would
        // have: a dedicated directory inside the store's data area,
        // distinct from Library/Application Support. Without this,
        // AltStore's first-launch migration targets its own legacy
        // Apps directory and fails with EINVAL ("Unable to Launch").
        // (TweakLoader normally provides this emulation for guests,
        // but the store must not load TweakLoader — see LCBootstrap.)
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"AppGroup/%@", groupIdentifier]];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        return [NSURL fileURLWithPath:dir isDirectory:YES];
    }
    if ([groupIdentifier isEqualToString:[NSClassFromString(@"LCSharedUtils") appGroupID]] && NSUserDefaults.lcAppGroupPath.length > 0) {
        return [NSURL fileURLWithPath:NSUserDefaults.lcAppGroupPath isDirectory:YES];
    }
    return [self hook_containerURLForSecurityApplicationGroupIdentifier:groupIdentifier];
}

@end

NSURL* SideStoreSource_hook_altStoreSourceURL(id self, SEL cmd) {
    static NSURL* sourceURL = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sourceURL = [NSURL URLWithString:@"https://github.com/d51youkun/AltContainerPlus/releases/download/1.0/apps_ss_lc.json"];
    });
    return sourceURL;
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
void (*SideStoreMyAppsViewController_orig_viewDidload)(UICollectionViewController* self, SEL cmd) = nil;
void SideStoreMyAppsViewController_hook_viewDidload(UICollectionViewController* self, SEL cmd) {
    if(!SideStoreMyAppsViewController_orig_viewDidload) return;
    SideStoreMyAppsViewController_orig_viewDidload(self, cmd);
    
    UIImage *escapeImage = [UIImage systemImageNamed:@"escape"];
    UIBarButtonItem *escapeItem = [[UIBarButtonItem alloc] initWithImage:escapeImage
                                                                   style:UIBarButtonItemStylePlain
                                                                  target:self
                                                                  action:@selector(escapeButtonTapped:)];
        
    NSMutableArray* oldToolBarItems = [self.navigationItem.leftBarButtonItems mutableCopy];
    if (!oldToolBarItems) oldToolBarItems = [NSMutableArray array];
    [oldToolBarItems addObject:escapeItem];
    self.navigationItem.leftBarButtonItems = oldToolBarItems;
}

void SideStoreMyAppsViewController_hook_escapeButtonTapped(UICollectionViewController* self, SEL cmd, id target) {
    // Force quit the guest (user request): terminate this process outright
    // instead of the graceful switch back. The host runs in its own
    // process, so the user lands back on the container; in classic
    // in-process mode the app exits and reopens on the container home.
    exit(0);
}





static void SSInstallEscapeButton(void) {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;
    // The builtin store's MyAppsViewController is a Swift class, so the
    // bare name lookup fails for AltStore ("AltStore.MyAppsViewController").
    Class myAppsClass = PrivClass(MyAppsViewController);
    if (!myAppsClass) myAppsClass = objc_lookUpClass("AltStore.MyAppsViewController");
    if (!myAppsClass) myAppsClass = objc_lookUpClass("SideStore.MyAppsViewController");
    if (myAppsClass) {
        Method viewDidLoadMethod = class_getInstanceMethod(myAppsClass, @selector(viewDidLoad));
        SideStoreMyAppsViewController_orig_viewDidload = (void (*)(UICollectionViewController *, SEL))method_getImplementation(viewDidLoadMethod);
        method_setImplementation(viewDidLoadMethod, (IMP)SideStoreMyAppsViewController_hook_viewDidload);
        class_addMethod(myAppsClass, @selector(escapeButtonTapped:), (IMP)SideStoreMyAppsViewController_hook_escapeButtonTapped, "v@:@");
    }
}

static void SSInstallVersionWindow(UIWindowScene *windowScene)
{
    NSString *identifier = windowScene.session.persistentIdentifier;
    if (identifier.length == 0 || SSVersionWindows[identifier] != nil) {
        return;
    }
    
    
    NSString* LCVersion = [NSString stringWithFormat:@"%@-%@",
                         NSUserDefaults.lcMainBundle.infoDictionary[@"CFBundleShortVersionString"],
                         NSUserDefaults.lcMainBundle.infoDictionary[@"LCVersionInfo"]];
    
    NSString* SSVersion = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    
    NSString *osVersion = [[UIDevice currentDevice] systemVersion];
    size_t size = 32;
    char iosBuild[32];
    sysctlbyname("kern.osversion", iosBuild, &size, NULL, 0);
    bool isPhone = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone;
    NSString* allVersionString = [NSString stringWithFormat:isPhone ? @"LC %@, SS %@\niOS %@ (%s)" : @"LC %@, SS %@, iOS %@ (%s)", LCVersion, SSVersion, osVersion, iosBuild];

    UILabel* versionLabel = [UILabel new];
    versionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    versionLabel.font = [UIFont systemFontOfSize:9 weight:UIFontWeightRegular];
    versionLabel.textColor = UIColor.labelColor;
    versionLabel.textAlignment = NSTextAlignmentCenter;
    versionLabel.userInteractionEnabled = NO;
    versionLabel.text = allVersionString;
    versionLabel.numberOfLines = 0;
    versionLabel.lineBreakMode = NSLineBreakByWordWrapping;
    
    UIViewController *rootController = [[UIViewController alloc] init];
    rootController.view.backgroundColor = UIColor.clearColor;
    [rootController.view addSubview:versionLabel];
    
    if(windowScene.keyWindow.safeAreaInsets.bottom == 0) {
        // old devices with no bottom safe area
        [NSLayoutConstraint activateConstraints:@[
            [versionLabel.centerXAnchor constraintEqualToAnchor:rootController.view.centerXAnchor],
            [versionLabel.topAnchor constraintEqualToAnchor: rootController.view.safeAreaLayoutGuide.topAnchor]
        ]];
    } else {
        // new devices
        [NSLayoutConstraint activateConstraints:@[
            [versionLabel.centerXAnchor constraintEqualToAnchor:rootController.view.centerXAnchor],
            [versionLabel.bottomAnchor constraintEqualToAnchor: rootController.view.safeAreaLayoutGuide.bottomAnchor
                                                      constant: isPhone ? 22 : 0]
        ]];
    }
    PassthroughWindow *window = [[PassthroughWindow alloc] initWithWindowScene:windowScene];

    window.rootViewController = rootController;
    window.backgroundColor = UIColor.clearColor;

    window.windowLevel = UIWindowLevelAlert;

    window.hidden = NO;

    SSVersionWindows[identifier] = window;
}


// AltStore Classic keeps its device pairing file in the keychain
// (KeychainAccess local keychain: service "com.rileytestut.AltStore.Local",
// account "devicePairingFile", value = raw pairing plist). Seed it from
// the pairing file the user already provided to AltContainer
// (host Documents pairing folder, maintained by LCPairingFileSync),
// so the store's on-device minimuxer flow (install/refresh over the local
// VPN) works without the manual Settings pairing/import step.
static void SSSeedPairingFileSync(void) {
    // Find the newest valid pairing file in the host's pairing folder
    // (kept in sync with the StikDebug guest by LCPairingFileSync).
    // Guest home is <container>/Documents/SideStore; host Documents is its parent.
    NSString *hostDocs = NSHomeDirectory().stringByDeletingLastPathComponent;
    NSData *bestData = nil;
    NSDate *bestDate = nil;
    // Current folder name, plus the pre-7.4.1 name for migration.
    for (NSString *dirName in @[@"ペアリングファイル", @"AltContainerPairing"]) {
        NSString *dir = [hostDocs stringByAppendingPathComponent:dirName];
        NSArray<NSString *> *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *name in files) {
            if (![name.pathExtension.lowercaseString isEqualToString:@"plist"]) continue;
            NSString *path = [dir stringByAppendingPathComponent:name];
            NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
            NSDate *mtime = attrs[NSFileModificationDate] ?: [NSDate distantPast];
            if (bestDate && [mtime compare:bestDate] != NSOrderedDescending) continue;
            NSData *data = [NSData dataWithContentsOfFile:path];
            if (!data) continue;
            // Mirror AltStore's own import validation: a plist carrying a
            // lockdown UDID or an RP-pairing private_key.
            NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
            if (![plist isKindOfClass:NSDictionary.class]) continue;
            if (!plist[@"UDID"] && !plist[@"private_key"]) continue;
            bestData = data;
            bestDate = mtime;
        }
    }
    // AltContainerPlus: a pairing file the user explicitly imported
    // (e.g. created by LL Pair and uploaded in AltContainer's Settings)
    // is pinned by name in the shared defaults. A pinned file wins over
    // the date-based choice above and is applied to the keychain even
    // when the keychain item looks newer, so the store's Remote
    // AltServer pairing is exactly the file the user picked. The pin is
    // cleared once the keychain holds the pinned content.
    NSUserDefaults *sharedDefaults = nil;
    BOOL hasPin = NO;
    {
        NSString *suiteName = [NSClassFromString(@"LCSharedUtils") appGroupID];
        if (suiteName) {
            sharedDefaults = [[NSUserDefaults alloc] initWithSuiteName:suiteName];
        }
        NSString *pinnedName = [sharedDefaults stringForKey:@"ACPPairingFilePinnedName"];
        if (pinnedName.length) {
            for (NSString *dirName in @[@"ペアリングファイル", @"AltContainerPairing"]) {
                NSString *path = [[hostDocs stringByAppendingPathComponent:dirName] stringByAppendingPathComponent:pinnedName];
                NSData *data = [NSData dataWithContentsOfFile:path];
                if (!data) continue;
                NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
                if (![plist isKindOfClass:NSDictionary.class]) continue;
                if (!plist[@"UDID"] && !plist[@"private_key"]) continue;
                bestData = data;
                bestDate = [NSDate date];
                hasPin = YES;
                break;
            }
            if (!hasPin) {
                // The pinned file is gone or invalid; drop the stale pin.
                [sharedDefaults removeObjectForKey:@"ACPPairingFilePinnedName"];
            }
        }
    }
    if (!bestData) return;

    // Replace the stored pairing file only when the synced one is
    // newer, so a pairing created by the store itself is never
    // clobbered by an older StikDebug file (and vice versa).
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: @"com.rileytestut.AltStore.Local",
        (__bridge id)kSecAttrAccount: @"devicePairingFile",
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecReturnAttributes: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) == errSecSuccess && result) {
        NSDictionary *item = (__bridge NSDictionary *)result;
        NSData *existing = item[(__bridge id)kSecValueData];
        NSDate *modified = item[(__bridge id)kSecAttrModificationDate];
        if ([existing isEqualToData:bestData]) {
            if (hasPin) {
                [sharedDefaults removeObjectForKey:@"ACPPairingFilePinnedName"];
            }
            CFRelease(result);
            return;
        }
        // A pinned (explicitly uploaded) file bypasses the date check.
        if (!hasPin && modified && [bestDate compare:modified] != NSOrderedDescending) {
            CFRelease(result);
            return;
        }
        NSDictionary *search = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService: @"com.rileytestut.AltStore.Local",
            (__bridge id)kSecAttrAccount: @"devicePairingFile",
        };
        NSDictionary *update = @{ (__bridge id)kSecValueData: bestData };
        SecItemUpdate((__bridge CFDictionaryRef)search, (__bridge CFDictionaryRef)update);
        if (hasPin) {
            [sharedDefaults removeObjectForKey:@"ACPPairingFilePinnedName"];
        }
        CFRelease(result);
        return;
    }
    if (result) CFRelease(result);
    NSDictionary *add = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: @"com.rileytestut.AltStore.Local",
        (__bridge id)kSecAttrAccount: @"devicePairingFile",
        (__bridge id)kSecValueData: bestData,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlock,
    };
    SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    if (hasPin) {
        [sharedDefaults removeObjectForKey:@"ACPPairingFilePinnedName"];
    }
}

// AltContainerPlus: hooks for the embedded StikDebug. StikDebug is
// framework-ized and run in-process with dontSign (the same principle
// as the builtin store), so it must not load TweakLoader — the two
// things it still needs are emulated here instead:
//  - its app group containers (group.com.stik.sj is used for the icon
//    cache and shared defaults; without a container the features
//    silently degrade), mapped to a folder inside its own HOME, the
//    same emulation the store gets above;
//  - a way back to the container UI: a small floating escape button
//    that terminates the process, like the store's escape button.
@interface SDKEscapeButtonTarget : NSObject
@end

@implementation SDKEscapeButtonTarget

+ (instancetype)shared {
    static SDKEscapeButtonTarget *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [SDKEscapeButtonTarget new];
    });
    return shared;
}

- (void)sdk_escapeButtonTapped:(id)sender {
    exit(0);
}

@end

@implementation NSFileManager(StikDebugHooks)

- (nullable NSURL *)sdk_containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier {
    if ([groupIdentifier isEqualToString:@"group.com.stik.sj"] || [groupIdentifier isEqualToString:@"group.com.stik.stikdebug"]) {
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"AppGroup/%@", groupIdentifier]];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        return [NSURL fileURLWithPath:dir isDirectory:YES];
    }
    if ([groupIdentifier isEqualToString:[NSClassFromString(@"LCSharedUtils") appGroupID]] && NSUserDefaults.lcAppGroupPath.length > 0) {
        return [NSURL fileURLWithPath:NSUserDefaults.lcAppGroupPath isDirectory:YES];
    }
    return [self sdk_containerURLForSecurityApplicationGroupIdentifier:groupIdentifier];
}

@end

static NSMutableDictionary<NSString *, UIButton *> *SDKEscapeButtons;
static id SDKEscapeSceneObserver;

static void SDKInstallEscapeButton(UIWindowScene *windowScene) {
    NSString *identifier = windowScene.session.persistentIdentifier;
    if (identifier.length == 0 || SDKEscapeButtons[identifier] != nil) {
        return;
    }
    UIWindow *keyWindow = nil;
    for (UIWindow *window in windowScene.windows) {
        if (window.isKeyWindow) {
            keyWindow = window;
            break;
        }
    }
    if (!keyWindow) {
        keyWindow = windowScene.windows.firstObject;
    }
    if (!keyWindow) {
        return;
    }
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    button.tintColor = UIColor.whiteColor;
    button.layer.cornerRadius = 16;
    [button setImage:[UIImage systemImageNamed:@"escape"] forState:UIControlStateNormal];
    [button addTarget:SDKEscapeButtonTarget.shared action:@selector(sdk_escapeButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
    [keyWindow addSubview:button];
    [NSLayoutConstraint activateConstraints:@[
        [button.widthAnchor constraintEqualToConstant:32],
        [button.heightAnchor constraintEqualToConstant:32],
        [button.leadingAnchor constraintEqualToAnchor:keyWindow.safeAreaLayoutGuide.leadingAnchor constant:10],
        [button.topAnchor constraintEqualToAnchor:keyWindow.safeAreaLayoutGuide.topAnchor constant:54],
    ]];
    SDKEscapeButtons[identifier] = button;
}

void installStikDebugHooks(void) {
    swizzle(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:), @selector(sdk_containerURLForSecurityApplicationGroupIdentifier:));

    if (!NSUserDefaults.isLiveProcess) {
        SDKEscapeButtons = [NSMutableDictionary dictionary];
        SDKEscapeSceneObserver =
        [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *notification) {
            UIScene *scene = notification.object;
            if ([scene isKindOfClass:UIWindowScene.class]) {
                SDKInstallEscapeButton((UIWindowScene *)scene);
            }
        }];
    }
}

// AltContainerPlus: the on-device connection (Remote AltServer:
// pairing file + LocalDevVPN) is what lets the builtin store install
// and refresh apps — including AltContainer itself — without a
// computer. AltStore ships with it turned off, so enable it the first
// time the store launches, before the user has made an explicit
// choice either way (an explicit off in the store's settings is
// respected afterwards).
static void SSEnsureRemoteAltServerPreferred(void) {
    NSString *suiteName = nil;
    id appGroups = [NSBundle.mainBundle objectForInfoDictionaryKey:@"ALTAppGroups"];
    if ([appGroups isKindOfClass:NSArray.class]) {
        for (id group in (NSArray *)appGroups) {
            if ([group isKindOfClass:NSString.class] && [group containsString:@"group.com.rileytestut.AltStore"]) {
                suiteName = group;
                break;
            }
        }
    }
    if (!suiteName) {
        suiteName = @"group.com.rileytestut.AltStore";
    }
    NSUserDefaults *shared = [[NSUserDefaults alloc] initWithSuiteName:suiteName];
    if ([shared objectForKey:@"prefersRemoteAltServer"] == nil) {
        [shared setBool:YES forKey:@"prefersRemoteAltServer"];
    }
}

// MARK: - AltContainerPlus 7.8.1: layout guard, store sources, store status

// The builtin source's URL, as replaced by the altStoreSourceURL hook
// above (Source.altStoreSourceURL). DatabaseManager.prepareDatabase
// force-resets the builtin source record to this URL at every launch.
static NSString *const ACPBuiltinSourceURLString = @"https://github.com/d51youkun/AltContainerPlus/releases/download/1.0/apps_ss_lc.json";
static NSString *const ACPAltContainerSourceURLString = @"https://github.com/d51youkun/AltContainerPlus/releases/download/nightly/apps_altcontainerplus.json";

// (A) Browse tab crash: the official AltStore binary does not have the
// NaN guards the classic-ja source build had in
// AppCardCollectionViewCell.makeLayout. A source screenshot with a
// pathological aspect ratio (e.g. a 0x0 size) makes the computed
// contentWidth NaN, the carousel group's contentInsets.leading becomes
// NaN, and UICollectionViewCompositionalLayout throws ("This group
// cannot fit even a single item"), leaving Browse unusable. Sanitize
// at the setter instead: any non-finite inset component becomes 0,
// which reproduces the source-level guard's effect for any caller.
static NSDirectionalEdgeInsets ACPSanitizedEdgeInsets(NSDirectionalEdgeInsets insets) {
    if (!isfinite(insets.top)) insets.top = 0;
    if (!isfinite(insets.leading)) insets.leading = 0;
    if (!isfinite(insets.bottom)) insets.bottom = 0;
    if (!isfinite(insets.trailing)) insets.trailing = 0;
    return insets;
}

@implementation NSCollectionLayoutItem (ACPLayoutGuard)

- (void)acp_setContentInsets:(NSDirectionalEdgeInsets)insets {
    [self acp_setContentInsets:ACPSanitizedEdgeInsets(insets)];
}

@end

@implementation NSCollectionLayoutSection (ACPLayoutGuard)

- (void)acp_setContentInsets:(NSDirectionalEdgeInsets)insets {
    [self acp_setContentInsets:ACPSanitizedEdgeInsets(insets)];
}

@end

// Snapshot of the builtin store's own view of the Remote AltServer
// prerequisites, written to the shared (app group) defaults so
// AltContainer's Settings tab can show it under "Built-in Store".
// sourcesCount is only known once a managed object context is at
// hand (see ACPSetupStoreSources); when nil, the previous value is
// preserved.
static void ACPWriteBuiltinStoreStatus(NSNumber *sourcesCount) {
    @try {
        NSMutableDictionary *status = [NSMutableDictionary dictionary];
        NSUserDefaults *storeDefaults = [[NSUserDefaults alloc] initWithSuiteName:@"group.com.rileytestut.AltStore"];
        status[@"prefersRemoteAltServer"] = @([storeDefaults boolForKey:@"prefersRemoteAltServer"]);
        NSDictionary *query = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService: @"com.rileytestut.AltStore.Local",
            (__bridge id)kSecAttrAccount: @"devicePairingFile",
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
        };
        CFTypeRef result = NULL;
        if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) == errSecSuccess && result) {
            NSDictionary *item = (__bridge NSDictionary *)result;
            NSData *data = item[(__bridge id)kSecValueData];
            status[@"pairingExists"] = @YES;
            status[@"pairingSize"] = @(data.length);
            NSDate *modified = item[(__bridge id)kSecAttrModificationDate];
            if (modified) {
                status[@"pairingModified"] = @(modified.timeIntervalSince1970);
            }
            CFRelease(result);
        } else {
            status[@"pairingExists"] = @NO;
        }
        NSString *suiteName = [NSClassFromString(@"LCSharedUtils") appGroupID];
        if (!suiteName) {
            return;
        }
        NSUserDefaults *shared = [[NSUserDefaults alloc] initWithSuiteName:suiteName];
        if (sourcesCount) {
            status[@"sourcesCount"] = sourcesCount;
        } else {
            NSNumber *oldCount = [shared dictionaryForKey:@"ACPBuiltinStoreStatus"][@"sourcesCount"];
            if (oldCount) {
                status[@"sourcesCount"] = oldCount;
            }
        }
        status[@"updatedAt"] = @([NSDate date].timeIntervalSince1970);
        [shared setObject:status forKey:@"ACPBuiltinStoreStatus"];
    } @catch (NSException *exception) {
        NSLog(@"[ACP] failed to write builtin store status: %@", exception);
    }
}

static IMP ACPOriginalSetSourceURL = NULL;
static SEL ACPSetSourceURLSelector = NULL;

// Runs on the builtin source's managed object context (prepareDatabase
// calls setSourceURL: from inside its performAndWait). One-time setup
// (flag in the shared defaults, so a source the user deliberately
// re-adds or removes afterwards is left alone):
//  - remove the official AltStore source (apps.altstore.io): its
//    "AltStore" entry is the store app, which does not exist as an
//    installed app inside the container, so updating it can only fail
//    partway and burn App ID registrations (AltStore + its widget).
//  - register the AltContainer source, so AltContainer itself is
//    listed in the store and can be installed/refreshed from My Apps.
// Every launch, the current source count is snapshotted for Settings.
static void ACPSetupStoreSources(id builtinSource) {
    NSManagedObjectContext *context = [builtinSource valueForKey:@"managedObjectContext"];
    if (!context) {
        return;
    }
    [context performBlockAndWait:^{
        @try {
            NSFetchRequest *request = [[NSFetchRequest alloc] initWithEntityName:@"Source"];
            NSArray *sources = [context executeFetchRequest:request error:nil] ?: @[];
            NSString *suiteName = [NSClassFromString(@"LCSharedUtils") appGroupID];
            NSUserDefaults *shared = suiteName ? [[NSUserDefaults alloc] initWithSuiteName:suiteName] : nil;
            BOOL setupDone = [shared boolForKey:@"ACPStoreSourceSetupDone"];
            BOOL hasOurs = NO;
            for (id source in sources) {
                NSURL *url = [source valueForKey:@"sourceURL"];
                if ([url.absoluteString isEqualToString:ACPAltContainerSourceURLString]) {
                    hasOurs = YES;
                }
                if (!setupDone && source != builtinSource &&
                    [url.host isEqualToString:@"apps.altstore.io"]) {
                    [context deleteObject:source];
                }
            }
            if (!setupDone && !hasOurs) {
                id source = [NSEntityDescription insertNewObjectForEntityForName:@"Source"
                                                            inManagedObjectContext:context];
                [source setValue:@"AltContainer" forKey:@"name"];
                NSError *error = nil;
                ((BOOL (*)(id, SEL, NSURL *, NSError **))ACPOriginalSetSourceURL)(
                    source, ACPSetSourceURLSelector,
                    [NSURL URLWithString:ACPAltContainerSourceURLString], &error);
            }
            if (context.hasChanges) {
                [context save:nil];
            }
            if (!setupDone) {
                [shared setBool:YES forKey:@"ACPStoreSourceSetupDone"];
            }
            NSUInteger count = [context countForFetchRequest:request error:nil];
            if (count != NSNotFound) {
                ACPWriteBuiltinStoreStatus(@(count));
            }
        } @catch (NSException *exception) {
            NSLog(@"[ACP] store source setup failed: %@", exception);
        }
    }];
}

// The Swift original is `setSourceURL(_:) throws`, which bridges to
// ObjC as returning BOOL with an NSError out-parameter — and
// prepareDatabase calls it with try!, so the hook must faithfully
// propagate the original's return value.
static BOOL ACPHookSetSourceURL(id self, SEL _cmd, NSURL *url, NSError **error) {
    BOOL result = YES;
    if (ACPOriginalSetSourceURL) {
        result = ((BOOL (*)(id, SEL, NSURL *, NSError **))ACPOriginalSetSourceURL)(self, _cmd, url, error);
    }
    if ([url.absoluteString isEqualToString:ACPBuiltinSourceURLString]) {
        ACPSetupStoreSources(self);
    }
    return result;
}

void installSideStoreHooks(void) {

    SSSeedPairingFileSync();
    SSEnsureRemoteAltServerPreferred();

    // (A) Compositional layout NaN guard (see ACPLayoutGuard above).
    if (class_getInstanceMethod(NSCollectionLayoutItem.class, @selector(setContentInsets:))) {
        swizzle(NSCollectionLayoutItem.class, @selector(setContentInsets:), @selector(acp_setContentInsets:));
    }
    if (class_getInstanceMethod(NSCollectionLayoutSection.class, @selector(setContentInsets:))) {
        swizzle(NSCollectionLayoutSection.class, @selector(setContentInsets:), @selector(acp_setContentInsets:));
    }

    // (E) Store source setup + status snapshot, piggybacking on the
    // builtin source's setSourceURL: (called by prepareDatabase at
    // every launch with a valid context). Selector spelling differs
    // between the throwing (Swift `throws`) and plain forms; try both.
    {
        Class sourceClass = PrivClass(Source);
        Method method = class_getInstanceMethod(sourceClass, NSSelectorFromString(@"setSourceURL:error:"));
        if (method) {
            ACPSetSourceURLSelector = NSSelectorFromString(@"setSourceURL:error:");
        } else {
            method = class_getInstanceMethod(sourceClass, NSSelectorFromString(@"setSourceURL:"));
            if (method) {
                ACPSetSourceURLSelector = NSSelectorFromString(@"setSourceURL:");
            }
        }
        if (method) {
            ACPOriginalSetSourceURL = method_getImplementation(method);
            method_setImplementation(method, (IMP)ACPHookSetSourceURL);
        }
    }
    ACPWriteBuiltinStoreStatus(nil);

    swizzleClassMethod(NSBundle.class, @selector(baseAltStoreAppGroupID), @selector(hook_baseAltStoreAppGroupID));
    swizzleClassMethod(NSBundle.class, @selector(appbundleIdentifier), @selector(hook_appbundleIdentifier));
    swizzleClassMethod(NSBundle.class, @selector(storeAppBundleIdentifier), @selector(hook_storeAppBundleIdentifier));
    swizzle(NSBundle.class, @selector(altstoreAppGroup), @selector(hook_altstoreAppGroup));
    swizzleClassMethod(NSBundle.class, @selector(realMainBundle), @selector(hook_realMainBundle));
    swizzle(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:), @selector(hook_containerURLForSecurityApplicationGroupIdentifier:));
    
    // replace altStoreSourceURL
    Method altStoreSourceURLMethod = class_getClassMethod(PrivClass(Source), @selector(altStoreSourceURL));
    method_setImplementation(altStoreSourceURLMethod, (IMP)SideStoreSource_hook_altStoreSourceURL);
    
    // AltContainerPlus: the back (escape) button must exist in
    // LiveProcess mode too; it was previously only installed in
    // classic mode, leaving no way back from the store.
    SSInstallEscapeButton();
    
    if (!NSUserDefaults.isLiveProcess) {
        
        // add version number
        SSVersionWindows = [NSMutableDictionary dictionary];

        SSSceneObserver =
        [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *notification) {
            UIScene *scene = notification.object;
            
            if ([scene isKindOfClass:UIWindowScene.class]) {
                SSInstallVersionWindow((UIWindowScene *)scene);
            }
        }];
        
        
        
    }
    

}
#pragma clang diagnostic pop

void installSideStoreNotificationHooks(void) {
    swizzle(UNUserNotificationCenter.class,
            @selector(addNotificationRequest:withCompletionHandler:),
            @selector(lc_addNotificationRequest:withCompletionHandler:));
    swizzle(UNUserNotificationCenter.class,
            @selector(removePendingNotificationRequestsWithIdentifiers:),
            @selector(lc_removePendingNotificationRequestsWithIdentifiers:));
    swizzle(UNUserNotificationCenter.class,
            @selector(getNotificationSettingsWithCompletionHandler:),
            @selector(lc_getNotificationSettingsWithCompletionHandler:));
}

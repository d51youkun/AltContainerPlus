//
//  LCSelfUpdateStore.m
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.10.0: see header. Plain Security-framework
//  generic-password items, mirroring how the pairing file is placed
//  into the store's keychain elsewhere in the host.
//

#import "LCSelfUpdateStore.h"

#import <Security/Security.h>

static NSString *const ACPSessionService = @"com.altcontainer.selfupdate";
static NSString *const ACPSessionAccount = @"appleSession";
static NSString *const ACPStoreService = @"com.rileytestut.AltStore";
static NSString *const ACPCertificateAccount = @"signingCertificate";
static NSString *const ACPCertificatePasswordAccount = @"signingCertificatePassword";

static BOOL ACPKeychainSet(NSString *service, NSString *account, NSData *data, BOOL synchronizable) {
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    query[(id)kSecClass] = (id)kSecClassGenericPassword;
    query[(id)kSecAttrService] = service;
    query[(id)kSecAttrAccount] = account;
    if (synchronizable) {
        query[(id)kSecAttrSynchronizable] = (id)kCFBooleanTrue;
    }
    NSMutableDictionary *update = [NSMutableDictionary dictionary];
    update[(id)kSecValueData] = data;
    OSStatus status = SecItemUpdate((CFDictionaryRef)query, (CFDictionaryRef)update);
    if (status == errSecItemNotFound) {
        NSMutableDictionary *add = [query mutableCopy];
        add[(id)kSecValueData] = data;
        add[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlock;
        status = SecItemAdd((CFDictionaryRef)add, NULL);
    }
    return status == errSecSuccess;
}

static NSData *ACPKeychainGet(NSString *service, NSString *account, BOOL synchronizable) {
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    query[(id)kSecClass] = (id)kSecClassGenericPassword;
    query[(id)kSecAttrService] = service;
    query[(id)kSecAttrAccount] = account;
    query[(id)kSecReturnData] = (id)kCFBooleanTrue;
    query[(id)kSecMatchLimit] = (id)kSecMatchLimitOne;
    if (synchronizable) {
        query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
    }
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) {
        return nil;
    }
    return (NSData *)CFBridgingRelease(result);
}

static void ACPKeychainDelete(NSString *service, NSString *account) {
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    query[(id)kSecClass] = (id)kSecClassGenericPassword;
    query[(id)kSecAttrService] = service;
    query[(id)kSecAttrAccount] = account;
    query[(id)kSecAttrSynchronizable] = (id)kSecAttrSynchronizableAny;
    SecItemDelete((CFDictionaryRef)query);
}

@implementation LCSelfUpdateStore

+ (void)saveSession:(LCAppleSession *)session {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:session.dictionaryRepresentation format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (data) {
        ACPKeychainSet(ACPSessionService, ACPSessionAccount, data, NO);
    }
}

+ (LCAppleSession *)loadSession {
    NSData *data = ACPKeychainGet(ACPSessionService, ACPSessionAccount, NO);
    if (!data) {
        return nil;
    }
    id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    if (![plist isKindOfClass:NSDictionary.class]) {
        return nil;
    }
    return [[LCAppleSession alloc] initWithDictionary:plist];
}

+ (void)clearSession {
    ACPKeychainDelete(ACPSessionService, ACPSessionAccount);
}

+ (NSData *)sharedSigningCertificate {
    return ACPKeychainGet(ACPStoreService, ACPCertificateAccount, YES);
}

+ (NSString *)sharedSigningCertificateMachineID {
    NSData *data = ACPKeychainGet(ACPStoreService, ACPCertificatePasswordAccount, YES);
    if (!data) {
        return nil;
    }
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

+ (void)saveSharedSigningCertificate:(NSData *)p12Data machineID:(NSString *)machineID {
    ACPKeychainSet(ACPStoreService, ACPCertificateAccount, p12Data, YES);
    NSData *machineData = [machineID dataUsingEncoding:NSUTF8StringEncoding];
    if (machineData) {
        ACPKeychainSet(ACPStoreService, ACPCertificatePasswordAccount, machineData, YES);
    }
}

@end

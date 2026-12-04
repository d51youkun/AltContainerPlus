//
//  LCSelfUpdateStore.h
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.10.0: keychain storage for the host self-update
//  flow. Two stores:
//  - The Apple ID *session* (dsid + app token + expiry — never the
//    password) under this app's own service, so later updates can skip
//    sign-in until the token expires.
//  - The development signing certificate (PKCS#12, empty password) and
//    its machine ID under the built-in store's service
//    (com.rileytestut.AltStore / signingCertificate /
//    signingCertificatePassword, synchronizable), the exact items the
//    store and the JIT-less importer already read, so a certificate
//    created here is shared with them.
//

#import <Foundation/Foundation.h>
#import "LCAppleAuth.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCSelfUpdateStore : NSObject

+ (void)saveSession:(LCAppleSession *)session;
+ (nullable LCAppleSession *)loadSession;
+ (void)clearSession;

/// The shared signing certificate (PKCS#12) data, if any. Whether it
/// opens with the empty password and which team it belongs to is for
/// the caller to check (e.g. via LCUtils.getCertTeamId).
+ (nullable NSData *)sharedSigningCertificate;
/// The stored machine ID string paired with the shared certificate
/// (the store keeps it in the signingCertificatePassword item).
+ (nullable NSString *)sharedSigningCertificateMachineID;
+ (void)saveSharedSigningCertificate:(NSData *)p12Data machineID:(NSString *)machineID;

@end

NS_ASSUME_NONNULL_END

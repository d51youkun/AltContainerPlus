//
//  zsigner.h
//  LiveContainer
//
//  Created by s s on 2024/11/10.
//
#import <Foundation/Foundation.h>


@interface ZSigner : NSObject
+ (NSProgress*)signWithAppPath:(NSString *)appPath bundleId:(NSString *)bundleId cert:(NSData *)key pass:(NSString *)pass completionHandler:(void (^)(BOOL success, NSError *error))completionHandler;
// AltContainerPlus 7.10.0: sign an app bundle with provisioning profiles
// (SideStore-style self-update). `profiles` maps a bundle path relative
// to the .app ("" for the main app, "PlugIns/Foo.appex" for an
// extension) to that bundle's .mobileprovision data. Each profile is
// embedded as embedded.mobileprovision inside its bundle, and the
// profile's entitlements are applied to that bundle's executable when
// signing. Mach-O files in bundles without a profile entry are signed
// without entitlements, as before.
+ (NSProgress*)signWithAppPath:(NSString *)appPath cert:(NSData *)key pass:(NSString *)pass profiles:(NSDictionary<NSString *, NSData *> *)profiles completionHandler:(void (^)(BOOL success, NSError *error))completionHandler;
// AltContainerPlus 7.10.0: generate an RSA 2048 key pair and a PEM
// certificate signing request for the Apple Developer API
// (ios/submitDevelopmentCSR). Outputs are PEM strings.
+ (BOOL)generateCertificateRequest:(NSString **)csrPEM privateKeyPEM:(NSString **)privateKeyPEM;
// AltContainerPlus 7.10.0: assemble a PKCS#12 (certificate DER data +
// PEM private key) protected by `password` (AltStore convention: "").
+ (NSData *)p12DataWithCertificateData:(NSData *)certificateData privateKeyPEM:(NSString *)privateKeyPEM password:(NSString *)password;
+ (BOOL)adhocSignMachOAtPath:(NSString *)path bundleId:(NSString*)bundleId entitlementData:(NSData *)entitlementData;
+ (NSProgress*)signMachOPathArr:(NSArray<NSString*>*)machoPathArr bundleId:(NSString *)bundleId cert:(NSData *)key
                           pass:(NSString *)pass completionHandler:(void(^)(BOOL success, NSError *error))completionHandler;
// this method is used to get teamId for ADP/Enterprise certs ,don't use it in normal jitless
+ (NSString*)getTeamIdWithCert:(NSData *)cert pass:(NSString *)pass;
+ (int)checkCert:(NSData *)cert pass:(NSString *)pass completionHandler:(void(^)(int status, NSDate* expirationDate, NSString* organizationalUnitName, NSString *error))completionHandler;
@end

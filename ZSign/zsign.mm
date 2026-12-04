#include "zsign.hpp"
#import "zsigner.h"
#include "common/common.h"
#include "common/json.h"
#include "openssl.h"
#include "macho.h"
#include <libgen.h>
#include <dirent.h>
#include <getopt.h>
#include <stdlib.h>
#include <openssl/ocsp.h>
#include <openssl/pkcs12.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>
#include <openssl/pem.h>
#include <openssl/bio.h>
#include <openssl/ssl.h>
#include <openssl/err.h>
#include <openssl/asn1.h>
#include "timer.h"
#include "common/log.h"


extern "C" {

NSError* makeErrorFromLog(const std::vector<std::string>& vec) {
    NSMutableString *result = [NSMutableString string];
    
    for (size_t i = 0; i < vec.size(); ++i) {
        // Convert each std::string to NSString
        NSString *str = [NSString stringWithUTF8String:vec[i].c_str()];
        [result appendString:str];
        
        // Append newline if it's not the last element
        if (i != vec.size() - 1) {
            [result appendString:@"\n"];
        }
    }
    
    NSDictionary* userInfo = @{
        NSLocalizedDescriptionKey : result
    };
    return [NSError errorWithDomain:@"Failed to Sign" code:-1 userInfo:userInfo];
}

NSError* makePartialSignError(const std::string& failedFiles, const std::vector<std::string>& logs) {
    NSMutableString *result = [NSMutableString string];

    if (!failedFiles.empty()) {
        [result appendString:[NSString stringWithUTF8String:failedFiles.c_str()]];
    }

    if (!logs.empty()) {
        if (result.length > 0) {
            [result appendString:@"\n\n"];
        }
        for (size_t i = 0; i < logs.size(); ++i) {
            NSString *str = [NSString stringWithUTF8String:logs[i].c_str()];
            [result appendString:str];
            if (![str hasSuffix:@"\n"] && i != logs.size() - 1) {
                [result appendString:@"\n"];
            }
        }
    }

    NSDictionary* userInfo = @{
        NSLocalizedDescriptionKey : result
    };
    return [NSError errorWithDomain:@"Failed to Sign" code:-1 userInfo:userInfo];
}

// copy, remove and rename back the file to prevent crash due to kernel signature cache
// see https://developer.apple.com/documentation/security/updating-mac-software
void refreshFile(NSString* path) {
    if(![NSFileManager.defaultManager fileExistsAtPath:path]) {
        return;
    }
    NSString* newPath = [NSString stringWithFormat:@"%@.tmp", path];
    NSError* error;
    [NSFileManager.defaultManager copyItemAtPath:path toPath:newPath error:&error];
    [NSFileManager.defaultManager removeItemAtPath:path error:&error];
    [NSFileManager.defaultManager moveItemAtPath:newPath toPath:path error:&error];
}

int checkCert(NSData *key,
              NSString *pass,
              void(^completionHandler)(int status, NSDate* expirationDate, NSString* organizationalUnitName, NSString *error)) {
    const char* strPKeyFileData = (const char*)[key bytes];

    string strPassword = [pass cStringUsingEncoding:NSUTF8StringEncoding];
    
    ZLog::logs.clear();

    __block ZSignAsset zSignAsset;
    
    if (!zSignAsset.InitSimple(strPKeyFileData, (int)[key length], nil, 0, strPassword)) {
        ZLog::logs.clear();
        completionHandler(2, nil, nil, @"Unable to read the certificate (unsupported PKCS#12 format or wrong password).");
        return -1;
    }
    
    X509* cert = (X509*)zSignAsset.m_x509Cert;
    BIO *brother1;
    unsigned long issuerHash = X509_issuer_name_hash((X509*)cert);
    if (0x817d2f7a == issuerHash) {
        brother1 = BIO_new_mem_buf(ZSignAsset::s_szAppleDevCACert, (int)strlen(ZSignAsset::s_szAppleDevCACert));
    } else if (0x9b16b75c == issuerHash) {
        brother1 = BIO_new_mem_buf(ZSignAsset::s_szAppleDevCACertG3, (int)strlen(ZSignAsset::s_szAppleDevCACertG3));
    } else {
        completionHandler(2, nil, nil, @"Unable to determine issuer of the certificate. Is it signed by Apple Developer?");
        return -2;
    }
    
    if (!brother1)
    {
        completionHandler(2, nil, nil, @"Unable to initialize issuer certificate.");
        return -3;
    }
    
    X509 *issuer = PEM_read_bio_X509(brother1, NULL, 0, NULL);
    
    if (!cert || !issuer) {
        completionHandler(2, nil, nil, @"Error loading cert or issuer");
        return -4;
    }

    
    // Extract OCSP URL from cert
    STACK_OF(ACCESS_DESCRIPTION)* aia = (STACK_OF(ACCESS_DESCRIPTION)*)X509_get_ext_d2i((X509*)cert, NID_info_access, 0, 0);
    if (!aia) {
        completionHandler(2, nil, nil, @"No AIA (OCSP) extension found in certificate");
        return -5;
    }
    
    ASN1_IA5STRING* uri = nullptr;
    for (int i = 0; i < sk_ACCESS_DESCRIPTION_num(aia); i++) {
        ACCESS_DESCRIPTION* ad = sk_ACCESS_DESCRIPTION_value(aia, i);
        if (OBJ_obj2nid(ad->method) == NID_ad_OCSP &&
            ad->location->type == GEN_URI) {
            uri = ad->location->d.uniformResourceIdentifier;
            
            break;
        }
    }

    
    if (!uri) {
        completionHandler(2, nil, nil, @"No OCSP URI found in certificate.");
        return -6;
    }

    OCSP_REQUEST* req = OCSP_REQUEST_new();
    OCSP_CERTID* cert_id = OCSP_cert_to_id(nullptr, (X509*)cert, issuer);
    OCSP_request_add0_id(req, cert_id);  // Ownership transferred to request
    cert_id = OCSP_cert_to_id(nullptr, (X509*)cert, issuer);
    unsigned char* der = 0;
    int len = i2d_OCSP_REQUEST(req, &der);

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithUTF8String:(const char *)uri->data]]];
    [request setHTTPMethod:@"POST"];
    [request setHTTPBody:[NSData dataWithBytes:der length:len]];
    [request setValue:@"application/ocsp-request" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/ocsp-response" forHTTPHeaderField:@"Accept"];
    // AltContainerPlus: never let a slow/blocked OCSP responder hang
    // the certificate check indefinitely.
    request.timeoutInterval = 20;
    
    OPENSSL_free(der);
    if (aia) {
        sk_ACCESS_DESCRIPTION_pop_free(aia, ACCESS_DESCRIPTION_free);
    }
    OCSP_REQUEST_free(req);
    X509_free(issuer);
    BIO_free(brother1);

    NSURLSession *session = [NSURLSession sharedSession];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
                                            completionHandler:^(NSData * _Nullable data,
                                                                NSURLResponse * _Nullable response,
                                                                NSError * _Nullable error) {
        if (error) {
            completionHandler(2, nil, nil, error.localizedDescription);
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        if (httpResponse.statusCode == 200 && data) {
            // You can save `data` or parse the response
            const void *respBytes = [data bytes];
            OCSP_RESPONSE *resp = 0;
            d2i_OCSP_RESPONSE(&resp, (const unsigned char**)&respBytes, data.length);
            if(!resp) {
                completionHandler(2, nil, nil, @"Failed to decode OCSP response.");
                return;
            }
            OCSP_BASICRESP *basic = OCSP_response_get1_basic(resp);
            ASN1_TIME *expirationDateAsn1 = X509_get_notAfter(cert);
            NSString* organizationalUnitName = nil;
            X509_NAME* subject_name = X509_get_subject_name(cert);
            int ouIndex = X509_NAME_get_index_by_NID(subject_name, NID_organizationalUnitName, -1);
            if(ouIndex >= 0) {
                X509_NAME_ENTRY* ext = X509_NAME_get_entry(subject_name, ouIndex);
                ASN1_STRING* ouAsn1Str = X509_NAME_ENTRY_get_data(ext);
                organizationalUnitName = @((const char*)ASN1_STRING_get0_data(ouAsn1Str));
            }
            NSLog(@"organizationalUnitName = %@", organizationalUnitName);
            NSString *fullDateString = [NSString stringWithFormat:@"20%s", expirationDateAsn1->data];

            NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
            formatter.dateFormat = @"yyyyMMddHHmmss'Z'";
            formatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
            formatter.locale = NSLocale.currentLocale;
            NSDate *expirationDate = [formatter dateFromString:fullDateString];

            int status, reason;
            if (OCSP_resp_find_status(basic, cert_id, &status, &reason, NULL, NULL, NULL)) {
                completionHandler(status, expirationDate, organizationalUnitName, nil);
            } else {
                completionHandler(2, expirationDate, organizationalUnitName, nil);
            }
            
            OCSP_CERTID_free(cert_id);
            OCSP_BASICRESP_free(basic);
            OCSP_RESPONSE_free(resp);
            
            
        } else {
            completionHandler(2, nil, nil, @"Invalid response or no data");
            return;
        }
    }];

    // AltContainerPlus: report the locally-extractable facts (Team ID
    // from the subject OU, and the expiration date) immediately,
    // without waiting for the OCSP network round-trip. Previously the
    // completion handler only ever fired from the OCSP response path,
    // so a hanging OCSP request left the JIT-less diagnosis stuck on
    // "checking" with Team ID "unknown" even though the certificate
    // itself parsed fine — making "cannot read the certificate"
    // indistinguishable from "certificate team != app team". Status
    // -1 keeps the caller in its "checking" state; the OCSP verdict
    // follows through the same handler when the response arrives.
    {
        NSString *earlyOU = nil;
        X509_NAME *subjectName = X509_get_subject_name(cert);
        int ouIndex = X509_NAME_get_index_by_NID(subjectName, NID_organizationalUnitName, -1);
        if (ouIndex >= 0) {
            X509_NAME_ENTRY *entry = X509_NAME_get_entry(subjectName, ouIndex);
            ASN1_STRING *ouString = X509_NAME_ENTRY_get_data(entry);
            earlyOU = @((const char *)ASN1_STRING_get0_data(ouString));
        }
        NSDate *earlyExpiry = nil;
        ASN1_TIME *notAfter = X509_get_notAfter(cert);
        if (notAfter) {
            NSString *fullDateString = [NSString stringWithFormat:@"20%s", notAfter->data];
            NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
            formatter.dateFormat = @"yyyyMMddHHmmss'Z'";
            formatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
            earlyExpiry = [formatter dateFromString:fullDateString];
        }
        completionHandler(-1, earlyExpiry, earlyOU, nil);
    }

    [task resume];
    return 1;
}

@implementation ZSigner
+ (NSProgress*)signMachOPathArr:(NSArray<NSString*>*)machoPathArr bundleId:(NSString *)bundleId cert:(NSData *)key
                            pass:(NSString *)pass completionHandler:(void(^)(BOOL success, NSError *error))completionHandler {
    return [self signMachOPathArr:machoPathArr bundleId:bundleId cert:key pass:pass provisionData:nil completionHandler:completionHandler];
}

+ (NSProgress*)signMachOPathArr:(NSArray<NSString*>*)machoPathArr bundleId:(NSString *)bundleId cert:(NSData *)key
                            pass:(NSString *)pass provisionData:(NSData *)provisionData completionHandler:(void(^)(BOOL success, NSError *error))completionHandler {
    NSProgress* progress = [NSProgress progressWithTotalUnitCount:(int64_t)machoPathArr.count];
    ZLog::logs.clear();
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        ZSignAsset* pSignAsset = new ZSignAsset();
        const char* strPKeyFileData = (const char*)[key bytes];
        const char* strPassword = [pass cStringUsingEncoding:NSUTF8StringEncoding];
        string strBundleId(bundleId.UTF8String);

        bool ret = pSignAsset->InitSimple(strPKeyFileData, (int)[key length], [provisionData bytes], (int)[provisionData length], strPassword);
        if (!ret) {
            delete pSignAsset;
            NSError* initError = [NSError errorWithDomain:@"Failed to Sign" code:-1 userInfo:@{
                NSLocalizedDescriptionKey: @"Failed to initialize zSignAsset. Maybe wrong password?"
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                completionHandler(NO, initError);
            });
            return;
        }

        NSMutableArray<NSString *>* errorList = [NSMutableArray new];
        // serialQueue serializes errorList writes and progress updates from concurrent tasks
        dispatch_queue_t serialQueue = dispatch_queue_create("com.zsign.signqueue", DISPATCH_QUEUE_SERIAL);
        dispatch_group_t group = dispatch_group_create();
        dispatch_queue_t concurrentQueue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);

        for (NSString* machoPath in machoPathArr) {
            dispatch_group_async(group, concurrentQueue, ^{
                ZMachO* macho = new ZMachO();
                NSString* errorMsg = nil;
                refreshFile(machoPath);
                if (!macho->Init(machoPath.UTF8String)) {
                    ZLog::ErrorV(">>> Invalid mach-o file! %s\n", machoPath.UTF8String);
                    errorMsg = [NSString stringWithFormat:@"Invalid mach-o file! %@", machoPath];
                } else {
                    bool bRet = macho->Sign(pSignAsset, true, strBundleId, "", "", "");
                    if (!bRet) {
                        errorMsg = [NSString stringWithFormat:@"Failed to Sign %@", machoPath];
                    } else {
                        refreshFile(machoPath);
                    }
                }
                delete macho;

                // Serialize errorList mutation and progress counter increment
                dispatch_sync(serialQueue, ^{
                    if (errorMsg) {
                        [errorList addObject:errorMsg];
                    }
                    progress.completedUnitCount++;
                });
            });
        }

        dispatch_group_wait(group, DISPATCH_TIME_FOREVER);

        delete pSignAsset;
        if (errorList.count > 0) {
            NSError* signingError = [NSError errorWithDomain:@"Failed to Sign" code:-1 userInfo:@{
                NSLocalizedDescriptionKey: [errorList componentsJoinedByString:@"\n"]
            }];
            completionHandler(NO, signingError);
        } else {
            completionHandler(YES, nil);
        }

    });

    return progress;
}

+ (NSProgress*)signWithAppPath:(NSString *)appPath bundleId:(NSString *)bundleId cert:(NSData *)key pass:(NSString *)pass
             completionHandler:(void (^)(BOOL success, NSError *error))completionHandler {

    NSURL* bundleURL = [NSURL fileURLWithPath:appPath];
        
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtURL:bundleURL includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
    NSMutableArray* filesToSign = [NSMutableArray new];
    
    NSError* error;
    
    for (NSURL *fileURL in enumerator) {
        NSNumber *isRegularFile = nil;
        NSNumber *isSymlink = nil;
        [fileURL getResourceValue:&isRegularFile forKey:NSURLIsRegularFileKey error:&error];
        [fileURL getResourceValue:&isSymlink forKey:NSURLIsSymbolicLinkKey error:&error];
        // Versioned framework binaries (e.g. Foo.framework/Foo -> Versions/Current/Foo ->
        // Versions/A/Foo, common in vendored/XCFramework-derived deps like OpenSSL.framework)
        // are symlinks, not regular files. Previously they were silently skipped here, so
        // they never got re-signed with our cert/team and kept their original (now invalid)
        // signature, causing dyld to refuse loading them at launch. is_64bit_macho() below
        // uses fopen(), which follows the symlink to the real mach-o payload.
        if (![isRegularFile boolValue] && ![isSymlink boolValue]) {
            continue;
        }
        if(!is_64bit_macho(fileURL.path.UTF8String)) {
            continue;
        }
        [filesToSign addObject:fileURL.path];
    }
    
    return [ZSigner signMachOPathArr:filesToSign bundleId:bundleId cert:key pass:pass completionHandler:completionHandler];
}

// AltContainerPlus 7.10.0: enumerate the signable Mach-O files of an
// app bundle (same rule as signWithAppPath: regular files and symlinks
// whose target is a 64-bit Mach-O).
+ (NSArray<NSString *> *)machoFilesInAppPath:(NSString *)appPath {
    NSURL* bundleURL = [NSURL fileURLWithPath:appPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtURL:bundleURL includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
    NSMutableArray* filesToSign = [NSMutableArray new];
    NSError* error;
    for (NSURL *fileURL in enumerator) {
        NSNumber *isRegularFile = nil;
        NSNumber *isSymlink = nil;
        [fileURL getResourceValue:&isRegularFile forKey:NSURLIsRegularFileKey error:&error];
        [fileURL getResourceValue:&isSymlink forKey:NSURLIsSymbolicLinkKey error:&error];
        if (![isRegularFile boolValue] && ![isSymlink boolValue]) {
            continue;
        }
        if(!is_64bit_macho(fileURL.path.UTF8String)) {
            continue;
        }
        [filesToSign addObject:fileURL.path];
    }
    return filesToSign;
}

+ (NSProgress*)signWithAppPath:(NSString *)appPath cert:(NSData *)key pass:(NSString *)pass profiles:(NSDictionary<NSString *, NSData *> *)profiles completionHandler:(void (^)(BOOL success, NSError *error))completionHandler {
    NSFileManager *fm = [NSFileManager defaultManager];

    // Embed each provisioning profile into its bundle first, so the
    // installed bundle is sealed around the final profile bytes.
    for (NSString *relativeBundlePath in profiles) {
        NSString *bundlePath = relativeBundlePath.length ? [appPath stringByAppendingPathComponent:relativeBundlePath] : appPath;
        NSString *profilePath = [bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"];
        if (![profiles[relativeBundlePath] writeToFile:profilePath atomically:YES]) {
            completionHandler(NO, [NSError errorWithDomain:@"Failed to Sign" code:-1 userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to write embedded.mobileprovision for %@", relativeBundlePath.length ? relativeBundlePath : @"main app"]
            }]);
            return nil;
        }
    }

    // Group the Mach-O files by their owning bundle: the innermost
    // .app/.appex ancestor (the main app itself is ""). A bundle's
    // executable is signed with that bundle's profile entitlements;
    // libraries inside it carry no entitlements either way.
    NSArray<NSString *> *files = [self machoFilesInAppPath:appPath];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *groups = [NSMutableDictionary new];
    for (NSString *file in files) {
        NSString *relative = [file substringFromIndex:appPath.length];
        NSArray<NSString *> *components = [relative pathComponents];
        NSString *owner = @"";
        NSMutableArray<NSString *> *prefix = [NSMutableArray new];
        for (NSString *component in components) {
            [prefix addObject:component];
            if ([component hasSuffix:@".appex"]) {
                owner = [NSString pathWithComponents:prefix];
                break;
            }
        }
        if (!groups[owner]) {
            groups[owner] = [NSMutableArray new];
        }
        [groups[owner] addObject:file];
    }

    // The bundle ID each group's CodeDirectory should claim: the one in
    // that bundle's own Info.plist.
    NSString *mainBundleId = nil;
    {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
        mainBundleId = info[@"CFBundleIdentifier"] ?: @"";
    }
    NSMutableDictionary<NSString *, NSString *> *groupBundleIds = [NSMutableDictionary new];
    for (NSString *owner in groups) {
        NSString *infoPath = owner.length ? [[appPath stringByAppendingPathComponent:owner] stringByAppendingPathComponent:@"Info.plist"]
                                          : [appPath stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
        groupBundleIds[owner] = info[@"CFBundleIdentifier"] ?: mainBundleId;
    }

    NSProgress *overall = [NSProgress progressWithTotalUnitCount:(int64_t)files.count];
    [self signProfileGroups:groups.allKeys index:0 groups:groups groupBundleIds:groupBundleIds cert:key pass:pass profiles:profiles overall:overall completionHandler:completionHandler];
    return overall;
}

+ (void)signProfileGroups:(NSArray<NSString *> *)owners index:(NSUInteger)index
                   groups:(NSDictionary<NSString *, NSArray<NSString *> *> *)groups
           groupBundleIds:(NSDictionary<NSString *, NSString *> *)groupBundleIds
                     cert:(NSData *)key pass:(NSString *)pass
                 profiles:(NSDictionary<NSString *, NSData *> *)profiles
                  overall:(NSProgress *)overall
        completionHandler:(void (^)(BOOL success, NSError *error))completionHandler {
    if (index >= owners.count) {
        completionHandler(YES, nil);
        return;
    }
    NSString *owner = owners[index];
    NSProgress *groupProgress = [self signMachOPathArr:groups[owner] bundleId:groupBundleIds[owner] cert:key pass:pass provisionData:profiles[owner] completionHandler:^(BOOL success, NSError *error) {
        if (!success) {
            completionHandler(NO, error);
            return;
        }
        [self signProfileGroups:owners index:index + 1 groups:groups groupBundleIds:groupBundleIds cert:key pass:pass profiles:profiles overall:overall completionHandler:completionHandler];
    }];
    [overall addChild:groupProgress withPendingUnitCount:(int64_t)groups[owner].count];
}

+ (BOOL)generateCertificateRequest:(NSString **)csrPEM privateKeyPEM:(NSString **)privateKeyPEM {
    BIGNUM *bignum = BN_new();
    RSA *rsa = RSA_new();
    EVP_PKEY *pkey = EVP_PKEY_new();
    X509_REQ *request = NULL;
    BIO *csrBio = NULL;
    BIO *keyBio = NULL;
    BOOL success = NO;
    if (!bignum || !rsa || !pkey) {
        goto finish;
    }
    if (BN_set_word(bignum, RSA_F4) != 1) {
        goto finish;
    }
    if (RSA_generate_key_ex(rsa, 2048, bignum, NULL) != 1) {
        goto finish;
    }
    if (EVP_PKEY_assign_RSA(pkey, rsa) != 1) {
        // pkey does not own rsa on failure.
        goto finish;
    }
    rsa = NULL; // owned by pkey now
    request = X509_REQ_new();
    if (!request) {
        goto finish;
    }
    if (X509_REQ_set_version(request, 1) != 1) {
        goto finish;
    }
    {
        X509_NAME *subject = X509_REQ_get_subject_name(request);
        X509_NAME_add_entry_by_txt(subject, "C", MBSTRING_ASC, (const unsigned char *)"US", -1, -1, 0);
        X509_NAME_add_entry_by_txt(subject, "ST", MBSTRING_ASC, (const unsigned char *)"CA", -1, -1, 0);
        X509_NAME_add_entry_by_txt(subject, "L", MBSTRING_ASC, (const unsigned char *)"Los Angeles", -1, -1, 0);
        X509_NAME_add_entry_by_txt(subject, "O", MBSTRING_ASC, (const unsigned char *)"AltContainer", -1, -1, 0);
        X509_NAME_add_entry_by_txt(subject, "CN", MBSTRING_ASC, (const unsigned char *)"AltContainer", -1, -1, 0);
    }
    if (X509_REQ_set_pubkey(request, pkey) != 1) {
        goto finish;
    }
    if (X509_REQ_sign(request, pkey, EVP_sha256()) <= 0) {
        goto finish;
    }
    csrBio = BIO_new(BIO_s_mem());
    keyBio = BIO_new(BIO_s_mem());
    if (!csrBio || !keyBio) {
        goto finish;
    }
    if (PEM_write_bio_X509_REQ(csrBio, request) != 1) {
        goto finish;
    }
    if (PEM_write_bio_PrivateKey(keyBio, pkey, NULL, NULL, 0, NULL, NULL) != 1) {
        goto finish;
    }
    {
        char *bytes = NULL;
        long size = BIO_get_mem_data(csrBio, &bytes);
        if (csrPEM) {
            *csrPEM = [[NSString alloc] initWithBytes:bytes length:(NSUInteger)size encoding:NSUTF8StringEncoding];
        }
        bytes = NULL;
        size = BIO_get_mem_data(keyBio, &bytes);
        if (privateKeyPEM) {
            *privateKeyPEM = [[NSString alloc] initWithBytes:bytes length:(NSUInteger)size encoding:NSUTF8StringEncoding];
        }
    }
    success = (csrPEM ? *csrPEM != nil : YES) && (privateKeyPEM ? *privateKeyPEM != nil : YES);
finish:
    if (request) X509_REQ_free(request);
    if (csrBio) BIO_free(csrBio);
    if (keyBio) BIO_free(keyBio);
    if (pkey) EVP_PKEY_free(pkey);
    if (rsa) RSA_free(rsa);
    if (bignum) BN_free(bignum);
    return success;
}

+ (NSData *)p12DataWithCertificateData:(NSData *)certificateData privateKeyPEM:(NSString *)privateKeyPEM password:(NSString *)password {
    if (!certificateData.length || !privateKeyPEM.length) {
        return nil;
    }
    BIO *keyBio = BIO_new_mem_buf(privateKeyPEM.UTF8String, -1);
    EVP_PKEY *pkey = keyBio ? PEM_read_bio_PrivateKey(keyBio, NULL, NULL, NULL) : NULL;
    if (keyBio) BIO_free(keyBio);
    const unsigned char *certBytes = (const unsigned char *)certificateData.bytes;
    X509 *cert = d2i_X509(NULL, &certBytes, (long)certificateData.length);
    if (!pkey || !cert) {
        if (pkey) EVP_PKEY_free(pkey);
        if (cert) X509_free(cert);
        return nil;
    }
    if (X509_check_private_key(cert, pkey) != 1) {
        EVP_PKEY_free(pkey);
        X509_free(cert);
        return nil;
    }
    PKCS12 *p12 = PKCS12_create((char *)(password.UTF8String ?: ""), "", pkey, cert, NULL, 0, 0, 0, 0, 0);
    EVP_PKEY_free(pkey);
    X509_free(cert);
    if (!p12) {
        return nil;
    }
    BIO *outBio = BIO_new(BIO_s_mem());
    NSData *result = nil;
    if (outBio && i2d_PKCS12_bio(outBio, p12) == 1) {
        char *bytes = NULL;
        long size = BIO_get_mem_data(outBio, &bytes);
        if (size > 0) {
            result = [NSData dataWithBytes:bytes length:(NSUInteger)size];
        }
    }
    if (outBio) BIO_free(outBio);
    PKCS12_free(p12);
    return result;
}

+ (BOOL)adhocSignMachOAtPath:(NSString *)path bundleId:(NSString*)bundleId entitlementData:(NSData *)entitlementData {
    ZLog::logs.clear();
    
    ZSignAsset zSignAsset;
    zSignAsset.InitAdhoc([entitlementData bytes], (int)[entitlementData length]);
    
    ZMachO* macho = new ZMachO();
    if (!macho->Init(path.UTF8String)) {
        ZLog::ErrorV(">>> Invalid mach-o file! %s\n", path.UTF8String);
        return false;
    }

    string strInfoSHA1;
    string strInfoSHA256;
    string strCodeResourcesData;
    string strBundleId(bundleId.UTF8String);
    bool bRet = macho->Sign(&zSignAsset, true, strBundleId, strInfoSHA1, strInfoSHA256, strCodeResourcesData);
    return bRet;
}

// this method is used to get teamId for ADP/Enterprise certs ,don't use it in normal jitless
+ (NSString*)getTeamIdWithCert:(NSData *)cert pass:(NSString *)pass {
    string strPassword;

    const char* strPKeyFileData = (const char*)[cert bytes];

    strPassword = [pass cStringUsingEncoding:NSUTF8StringEncoding];
    
    ZLog::logs.clear();

    __block ZSignAsset zSignAsset;
    
    if (!zSignAsset.InitSimple(strPKeyFileData, (int)[cert length], nil, 0, strPassword)) {
        ZLog::logs.clear();
        return nil;
    }
    NSString* teamId = [NSString stringWithUTF8String:zSignAsset.m_strTeamId.c_str()];
    return teamId;
}

+ (int)checkCert:(NSData *)cert pass:(NSString *)pass completionHandler:(void(^)(int status, NSDate* expirationDate, NSString* organizationalUnitName, NSString *error))completionHandler {
    return checkCert(cert, pass, completionHandler);
}
@end

}

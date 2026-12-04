//
//  LCAppleAuth.m
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.10.0: Grand Slam (GSA) SRP sign-in, written for
//  AltContainer's host-side self-update from the published protocol
//  (the same flow SideStore/AltSign implement): SRP-6a over the
//  RFC 5054 2048-bit group with SHA-256 (corecrypto's ccsrp), PBKDF2
//  password stretching, AES-256-CBC "extra data" decryption, optional
//  trusted-device 2FA, and an AES-GCM app-token exchange. Anisette
//  data comes from an anisette server as JSON (SideStore's default
//  server is used unless overridden).
//

#import "LCAppleAuth.h"
#import "LiveContainerSwiftUI-Swift.h"

#import <CommonCrypto/CommonCrypto.h>
#import <CommonCrypto/CommonHMAC.h>
#import <CommonCrypto/CommonKeyDerivation.h>

// corecrypto's ccsrp client. Only the C entry points are declared
// here (the context is opaque and allocated generously); the ABI is
// stable across iOS versions and this mirrors how SRP bridges embed
// ccsrp elsewhere.
struct ccdigest_info;
struct ccsrp_gp;
typedef const struct ccsrp_gp *ACP_ccsrp_const_gp_t;
struct ccsrp_ctx;
typedef struct ccsrp_ctx *ACP_ccsrp_ctx_t;
struct ccrng_state;

extern ACP_ccsrp_const_gp_t ccsrp_gp_rfc5054_2048(void);
extern const struct ccdigest_info *ccsha256_di(void);
extern void ccsrp_ctx_init(ACP_ccsrp_ctx_t ctx, const struct ccdigest_info *di, ACP_ccsrp_const_gp_t gp);
extern void ccsrp_client_set_noUsernameInX(ACP_ccsrp_ctx_t ctx, bool noUsername);
extern size_t ccsrp_exchange_size(ACP_ccsrp_ctx_t ctx);
extern int ccsrp_client_start_authentication(ACP_ccsrp_ctx_t ctx, struct ccrng_state *rng, void *publicKey);
extern int ccsrp_client_process_challenge(ACP_ccsrp_ctx_t ctx, const char *username, size_t passwordLength, const void *password, size_t saltLength, const void *salt, const void *serverPublicKey, void *proof);
extern bool ccsrp_client_verify_session(ACP_ccsrp_ctx_t ctx, const uint8_t *serverProof);
extern const void *ccsrp_get_session_key(ACP_ccsrp_ctx_t ctx, size_t *length);
extern size_t ccsrp_get_session_key_length(ACP_ccsrp_ctx_t ctx);
extern struct ccrng_state *ccrng(int *error);

NSString *const LCAppleAPIErrorDomain = @"LCAppleAPIError";

static NSError *ACPError(LCAppleAPIError code, NSString *description) {
    return [NSError errorWithDomain:LCAppleAPIErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: description ?: @"Unknown error"}];
}

static NSDateFormatter *ACPISO8601Formatter(void) {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    return formatter;
}

#pragma mark - LCAnisetteData

@implementation LCAnisetteData

- (nullable instancetype)initWithJSON:(NSDictionary *)json {
    self = [super init];
    if (self) {
        id machineID = json[@"machineID"];
        id oneTimePassword = json[@"oneTimePassword"];
        id localUserID = json[@"localUserID"];
        id routingInfo = json[@"routingInfo"];
        id deviceUniqueIdentifier = json[@"deviceUniqueIdentifier"];
        id deviceSerialNumber = json[@"deviceSerialNumber"];
        id deviceDescription = json[@"deviceDescription"];
        id dateString = json[@"date"];
        if (![machineID isKindOfClass:NSString.class] || ![oneTimePassword isKindOfClass:NSString.class] ||
            ![localUserID isKindOfClass:NSString.class] || ![deviceUniqueIdentifier isKindOfClass:NSString.class] ||
            ![deviceSerialNumber isKindOfClass:NSString.class] || ![deviceDescription isKindOfClass:NSString.class] ||
            ![dateString isKindOfClass:NSString.class]) {
            return nil;
        }
        _machineID = [machineID copy];
        _oneTimePassword = [oneTimePassword copy];
        _localUserID = [localUserID copy];
        if ([routingInfo isKindOfClass:NSNumber.class]) {
            _routingInfo = [routingInfo unsignedLongLongValue];
        } else if ([routingInfo isKindOfClass:NSString.class]) {
            _routingInfo = strtoull([routingInfo UTF8String], NULL, 10);
        }
        _deviceUniqueIdentifier = [deviceUniqueIdentifier copy];
        _deviceSerialNumber = [deviceSerialNumber copy];
        _deviceDescription = [deviceDescription copy];

        NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
        _date = [iso dateFromString:dateString] ?: [ACPISO8601Formatter() dateFromString:dateString] ?: [NSDate date];
        NSString *localeIdentifier = [json[@"locale"] isKindOfClass:NSString.class] ? json[@"locale"] : @"en_US";
        _locale = [NSLocale localeWithLocaleIdentifier:localeIdentifier];
        NSString *timeZoneAbbreviation = [json[@"timeZone"] isKindOfClass:NSString.class] ? json[@"timeZone"] : nil;
        _timeZone = timeZoneAbbreviation ? ([NSTimeZone timeZoneWithAbbreviation:timeZoneAbbreviation] ?: [NSTimeZone localTimeZone]) : [NSTimeZone localTimeZone];
    }
    return self;
}

@end

#pragma mark - LCAppleSession

@implementation LCAppleSession

- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
    dictionary[@"appleID"] = self.appleID;
    dictionary[@"dsid"] = self.dsid;
    dictionary[@"authToken"] = self.authToken;
    if (self.expiry) {
        dictionary[@"expiry"] = @([self.expiry timeIntervalSince1970]);
    }
    return dictionary;
}

- (nullable instancetype)initWithDictionary:(NSDictionary *)dictionary {
    self = [super init];
    if (self) {
        if (![dictionary[@"appleID"] isKindOfClass:NSString.class] ||
            ![dictionary[@"dsid"] isKindOfClass:NSString.class] ||
            ![dictionary[@"authToken"] isKindOfClass:NSString.class]) {
            return nil;
        }
        _appleID = [dictionary[@"appleID"] copy];
        _dsid = [dictionary[@"dsid"] copy];
        _authToken = [dictionary[@"authToken"] copy];
        if ([dictionary[@"expiry"] isKindOfClass:NSNumber.class]) {
            _expiry = [NSDate dateWithTimeIntervalSince1970:[dictionary[@"expiry"] doubleValue]];
        }
    }
    return self;
}

- (instancetype)refreshedWithAnisetteData:(LCAnisetteData *)anisetteData {
    LCAppleSession *copy = [[LCAppleSession alloc] init];
    copy.appleID = self.appleID;
    copy.dsid = self.dsid;
    copy.authToken = self.authToken;
    copy.expiry = self.expiry;
    copy.anisetteData = anisetteData;
    return copy;
}

@end

#pragma mark - Authenticator

@interface LCAppleAuthenticator : NSObject
@property (nonatomic, copy) NSString *appleID;
@property (nonatomic, copy) NSString *password;
@property (nonatomic, copy, nullable) LCVerificationHandler verificationHandler;
@property (nonatomic, copy) void (^completion)(LCAppleSession * _Nullable, NSError * _Nullable);
@property (nonatomic, strong) LCAnisetteData *anisetteData;
@property (nonatomic, strong) NSURLSession *urlSession;
@property (nonatomic, assign) void *srpContext;
@property (nonatomic, assign) CC_SHA256_CTX digestContext;
@property (nonatomic, copy, nullable) NSString *challenge;
@property (nonatomic, copy, nullable) NSString *adsid;
@property (nonatomic, copy, nullable) NSString *idmsToken;
@property (nonatomic, strong, nullable) NSData *sessionKey;
@property (nonatomic, assign) BOOL didPassTwoFactor;
- (void)start;
@end

static NSMutableSet<LCAppleAuthenticator *> *ACPInFlightAuthenticators;

@implementation LCAppleAuthenticator

- (void)dealloc {
    if (_srpContext) {
        free(_srpContext);
    }
}

- (void)finishWithSession:(LCAppleSession *)session error:(NSError *)error {
    void (^completion)(LCAppleSession *, NSError *) = self.completion;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (completion) {
            completion(session, error);
        }
        [ACPInFlightAuthenticators removeObject:self];
    });
}

- (void)start {
    [LCAppleAuth fetchAnisetteDataWithCompletion:^(LCAnisetteData *anisetteData, NSError *error) {
        if (!anisetteData) {
            [self finishWithSession:nil error:error ?: ACPError(LCAppleAPIErrorAnisetteUnavailable, @"Could not fetch anisette data.")];
            return;
        }
        self.anisetteData = anisetteData;
        [self beginHandshake];
    }];
}

- (NSDictionary *)clientInformation {
    LCAnisetteData *anisette = self.anisetteData;
    NSMutableDictionary *cpd = [NSMutableDictionary dictionary];
    cpd[@"bootstrap"] = @YES;
    cpd[@"icscrec"] = @YES;
    cpd[@"loc"] = [NSLocale currentLocale].localeIdentifier;
    cpd[@"pbe"] = @NO;
    cpd[@"prkgen"] = @YES;
    cpd[@"svct"] = @"iCloud";
    NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
    cpd[@"X-Apple-I-Client-Time"] = [iso stringFromDate:anisette.date];
    cpd[@"X-Apple-Locale"] = [NSLocale currentLocale].localeIdentifier;
    cpd[@"X-Apple-I-TimeZone"] = [NSTimeZone localTimeZone].abbreviation ?: @"UTC";
    cpd[@"X-Apple-I-MD"] = anisette.oneTimePassword;
    cpd[@"X-Apple-I-MD-LU"] = anisette.localUserID;
    cpd[@"X-Apple-I-MD-M"] = anisette.machineID;
    cpd[@"X-Apple-I-MD-RINFO"] = @(anisette.routingInfo);
    cpd[@"X-Mme-Device-Id"] = anisette.deviceUniqueIdentifier;
    cpd[@"X-Apple-I-SRL-NO"] = anisette.deviceSerialNumber;
    return cpd;
}

- (void)sendAuthenticationRequestWithParameters:(NSDictionary *)parameters
                                     completion:(void (^)(NSDictionary * _Nullable response, NSError * _Nullable error))completion {
    NSDictionary *requestDictionary = @{@"Header": @{@"Version": @"1.0.1"}, @"Request": parameters};
    NSError *plistError = nil;
    NSData *body = [NSPropertyListSerialization dataWithPropertyList:requestDictionary format:NSPropertyListXMLFormat_v1_0 options:0 error:&plistError];
    if (!body) {
        completion(nil, plistError);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://gsa.apple.com/grandslam/GsService2"]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"text/x-xml-plist" forHTTPHeaderField:@"Content-Type"];
    [request setValue:self.anisetteData.deviceDescription forHTTPHeaderField:@"X-MMe-Client-Info"];
    [request setValue:@"akd/1.0 CFNetwork/978.0.7 Darwin/18.7.0" forHTTPHeaderField:@"User-Agent"];
    [[self.urlSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *urlResponse, NSError *error) {
        if (!data) {
            completion(nil, error ?: ACPError(LCAppleAPIErrorUnknown, @"No response from Apple."));
            return;
        }
        id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:&error];
        NSDictionary *response = [plist isKindOfClass:NSDictionary.class] ? plist[@"Response"] : nil;
        if (![response isKindOfClass:NSDictionary.class]) {
            completion(nil, ACPError(LCAppleAPIErrorUnknown, @"Invalid response from Apple."));
            return;
        }
        NSDictionary *status = response[@"Status"];
        NSInteger statusCode = [status[@"ec"] respondsToSelector:@selector(integerValue)] ? [status[@"ec"] integerValue] : 0;
        if (statusCode != 0) {
            NSString *message = [status[@"em"] isKindOfClass:NSString.class] ? status[@"em"] : nil;
            LCAppleAPIError code = LCAppleAPIErrorUnknown;
            if (message && ([message rangeOfString:@"password" options:NSCaseInsensitiveSearch].location != NSNotFound || statusCode == -20101)) {
                code = LCAppleAPIErrorIncorrectCredentials;
            }
            completion(nil, ACPError(code, message ?: @"Authentication failed."));
            return;
        }
        completion(response, nil);
    }] resume];
}

- (void)beginHandshake {
    // Fresh SRP state per attempt (also used for the post-2FA retry).
    if (self.srpContext) {
        free(self.srpContext);
        self.srpContext = NULL;
    }
    void *context = calloc(1, 4096);
    self.srpContext = context;
    ACP_ccsrp_ctx_t srp = (ACP_ccsrp_ctx_t)context;
    ccsrp_ctx_init(srp, ccsha256_di(), ccsrp_gp_rfc5054_2048());
    ccsrp_client_set_noUsernameInX(srp, true);

    size_t exchangeSize = ccsrp_exchange_size(srp);
    NSMutableData *publicKey = [NSMutableData dataWithLength:exchangeSize];
    int rngError = 0;
    struct ccrng_state *rng = ccrng(&rngError);
    int result = ccsrp_client_start_authentication(srp, rng, publicKey.mutableBytes);
    if (result != 0) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Failed to start the SRP handshake.")];
        return;
    }

    // The "negotiated protocol" hash is updated incrementally across
    // the whole handshake, in exactly this order:
    //   "s2k" "," "s2k_fo" | | <sp> | <spd: len-prefixed> | <sc: len-prefixed> |
    NSArray<NSString *> *protocols = @[@"s2k", @"s2k_fo"];
    CC_SHA256_Init(&_digestContext);
    CC_SHA256_Update(&_digestContext, "s2k", 3);
    CC_SHA256_Update(&_digestContext, ",", 1);
    CC_SHA256_Update(&_digestContext, "s2k_fo", 6);
    CC_SHA256_Update(&_digestContext, "|", 1);

    NSDictionary *parameters = @{
        @"A2k": publicKey,
        @"cpd": [self clientInformation],
        @"o": @"init",
        @"ps": protocols,
        @"u": self.appleID,
    };
    [self sendAuthenticationRequestWithParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            [self finishWithSession:nil error:error];
            return;
        }
        [self completeHandshakeWithResponse:response];
    }];
}

- (void)completeHandshakeWithResponse:(NSDictionary *)response {
    CC_SHA256_Update(&_digestContext, "|", 1);
    NSString *protocol = [response[@"sp"] isKindOfClass:NSString.class] ? response[@"sp"] : nil;
    if (protocol) {
        CC_SHA256_Update(&_digestContext, protocol.UTF8String, (CC_LONG)strlen(protocol.UTF8String));
    }
    NSData *salt = [response[@"s"] isKindOfClass:NSData.class] ? response[@"s"] : nil;
    NSNumber *iterations = [response[@"i"] respondsToSelector:@selector(unsignedIntValue)] ? response[@"i"] : nil;
    NSData *serverPublicKey = [response[@"B"] isKindOfClass:NSData.class] ? response[@"B"] : nil;
    NSString *challenge = [response[@"c"] isKindOfClass:NSString.class] ? response[@"c"] : nil;
    if (!salt || !iterations || !serverPublicKey || !challenge || !protocol) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Incomplete SRP challenge from Apple.")];
        return;
    }
    self.challenge = challenge;

    // Stretch the password: SHA-256 first; "s2k_fo" hex-encodes the
    // digest before PBKDF2, "s2k" uses the raw digest.
    uint8_t passwordDigest[CC_SHA256_DIGEST_LENGTH];
    NSData *passwordData = [self.password dataUsingEncoding:NSUTF8StringEncoding];
    CC_SHA256(passwordData.bytes, (CC_LONG)passwordData.length, passwordDigest);
    NSData *derivedInput = nil;
    if ([protocol isEqualToString:@"s2k_fo"]) {
        NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
        for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
            [hex appendFormat:@"%02x", passwordDigest[i]];
        }
        derivedInput = [hex dataUsingEncoding:NSUTF8StringEncoding];
    } else {
        derivedInput = [NSData dataWithBytes:passwordDigest length:CC_SHA256_DIGEST_LENGTH];
    }
    NSMutableData *derivedKey = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
    int kdfResult = CCKeyDerivationPBKDF(kCCPBKDF2, (const char *)derivedInput.bytes, derivedInput.length,
                                         (const uint8_t *)salt.bytes, salt.length, kCCPRFHmacAlgSHA256,
                                         (uint)iterations.unsignedIntValue, (uint8_t *)derivedKey.mutableBytes, derivedKey.length);
    if (kdfResult != kCCSuccess) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Password key derivation failed.")];
        return;
    }

    ACP_ccsrp_ctx_t srp = (ACP_ccsrp_ctx_t)self.srpContext;
    NSMutableData *proof = [NSMutableData dataWithLength:ccsrp_exchange_size(srp)];
    int result = ccsrp_client_process_challenge(srp, self.appleID.UTF8String, derivedKey.length, derivedKey.bytes,
                                                salt.length, salt.bytes, serverPublicKey.bytes, proof.mutableBytes);
    if (result != 0) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Failed to process the SRP challenge.")];
        return;
    }
    NSData *clientProof = [proof subdataWithRange:NSMakeRange(0, ccsrp_get_session_key_length(srp))];

    NSDictionary *parameters = @{
        @"c": challenge,
        @"M1": clientProof,
        @"cpd": [self clientInformation],
        @"o": @"complete",
        @"u": self.appleID,
    };
    [self sendAuthenticationRequestWithParameters:parameters completion:^(NSDictionary *response2, NSError *error) {
        if (!response2) {
            [self finishWithSession:nil error:error];
            return;
        }
        [self verifySessionWithResponse:response2];
    }];
}

- (void)verifySessionWithResponse:(NSDictionary *)response {
    ACP_ccsrp_ctx_t srp = (ACP_ccsrp_ctx_t)self.srpContext;
    NSData *serverProof = [response[@"M2"] isKindOfClass:NSData.class] ? response[@"M2"] : nil;
    if (!serverProof || !ccsrp_client_verify_session(srp, (const uint8_t *)serverProof.bytes)) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Failed to verify the SRP session.")];
        return;
    }
    size_t keyLength = 0;
    const void *keyBytes = ccsrp_get_session_key(srp, &keyLength);
    NSData *sessionKey = [NSData dataWithBytes:keyBytes length:keyLength];
    self.sessionKey = sessionKey;

    // Finish the negotiated-protocol hash with the "complete"
    // response's spd/sc blobs, then confirm it against Apple's "np".
    NSData *extraData = [response[@"spd"] isKindOfClass:NSData.class] ? response[@"spd"] : nil;
    NSData *saltData = [response[@"sc"] isKindOfClass:NSData.class] ? response[@"sc"] : nil;
    CC_SHA256_Update(&_digestContext, "|", 1);
    if (extraData) {
        uint32_t length = (uint32_t)extraData.length;
        CC_SHA256_Update(&_digestContext, &length, sizeof(length));
        CC_SHA256_Update(&_digestContext, extraData.bytes, (CC_LONG)extraData.length);
    }
    CC_SHA256_Update(&_digestContext, "|", 1);
    if (saltData) {
        uint32_t length = (uint32_t)saltData.length;
        CC_SHA256_Update(&_digestContext, &length, sizeof(length));
        CC_SHA256_Update(&_digestContext, saltData.bytes, (CC_LONG)saltData.length);
    }
    CC_SHA256_Update(&_digestContext, "|", 1);
    uint8_t negotiatedHash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(negotiatedHash, &_digestContext);
    uint8_t hmacKey[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, sessionKey.bytes, sessionKey.length, "HMAC key:", strlen("HMAC key:"), hmacKey);
    uint8_t expectedProof[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, hmacKey, sizeof(hmacKey), negotiatedHash, sizeof(negotiatedHash), expectedProof);
    NSData *appleProof = [response[@"np"] isKindOfClass:NSData.class] ? response[@"np"] : nil;
    if (!appleProof || appleProof.length != CC_SHA256_DIGEST_LENGTH || memcmp(expectedProof, appleProof.bytes, CC_SHA256_DIGEST_LENGTH) != 0) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Negotiated protocol hash mismatch.")];
        return;
    }
    if (!extraData) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Missing authentication data from Apple.")];
        return;
    }

    // Decrypt the "extra data" carrying the account identifiers.
    uint8_t extraKey[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, sessionKey.bytes, sessionKey.length, "extra data key:", strlen("extra data key:"), extraKey);
    uint8_t extraIV[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, sessionKey.bytes, sessionKey.length, "extra data iv:", strlen("extra data iv:"), extraIV);

    NSMutableData *decrypted = [NSMutableData dataWithLength:extraData.length + kCCBlockSizeAES128];
    size_t decryptedLength = 0;
    CCCryptorStatus status = CCCrypt(kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding,
                                     extraKey, sizeof(extraKey), extraIV,
                                     extraData.bytes, extraData.length,
                                     decrypted.mutableBytes, decrypted.length, &decryptedLength);
    if (status != kCCSuccess) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Failed to decrypt the authentication data.")];
        return;
    }
    decrypted.length = decryptedLength;
    id plist = [NSPropertyListSerialization propertyListWithData:decrypted options:0 format:NULL error:NULL];
    if (![plist isKindOfClass:NSDictionary.class] || ![plist[@"adsid"] isKindOfClass:NSString.class] || ![plist[@"GsIdmsToken"] isKindOfClass:NSString.class]) {
        [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Missing account identifiers in the authentication data.")];
        return;
    }
    self.adsid = plist[@"adsid"];
    self.idmsToken = plist[@"GsIdmsToken"];

    NSDictionary *statusDictionary = response[@"Status"];
    if ([statusDictionary[@"au"] isEqualToString:@"trustedDeviceSecondaryAuth"]) {
        if (self.didPassTwoFactor) {
            [self finishWithSession:nil error:ACPError(LCAppleAPIErrorRequiresTwoFactorAuthentication, @"Apple asked for two-factor authentication again.")];
            return;
        }
        [self requestTwoFactorCode];
        return;
    }
    [self fetchAppTokens];
}

- (NSString *)identityToken {
    NSString *combined = [NSString stringWithFormat:@"%@:%@", self.adsid, self.idmsToken];
    return [[combined dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
}

- (void)requestTwoFactorCode {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://gsa.apple.com/auth/verify/trusteddevice"]];
    [request setValue:[self identityToken] forHTTPHeaderField:@"X-Apple-Identity-Token"];
    [[self.urlSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *urlResponse, NSError *error) {
        // The GET triggers delivery of the code to trusted devices;
        // its body is not needed.
        if (!self.verificationHandler) {
            [self finishWithSession:nil error:ACPError(LCAppleAPIErrorRequiresTwoFactorAuthentication, @"Two-factor authentication is required.")];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.verificationHandler(^(NSString *code) {
                if (!code.length) {
                    [self finishWithSession:nil error:ACPError(LCAppleAPIErrorRequiresTwoFactorAuthentication, @"Two-factor authentication was cancelled.")];
                    return;
                }
                [self submitTwoFactorCode:code];
            });
        });
    }] resume];
}

- (void)submitTwoFactorCode:(NSString *)code {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://gsa.apple.com/grandslam/GsService2/validate"]];
    request.HTTPMethod = @"POST";
    [request setValue:[self identityToken] forHTTPHeaderField:@"X-Apple-Identity-Token"];
    [request setValue:code forHTTPHeaderField:@"security-code"];
    [[self.urlSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *urlResponse, NSError *error) {
        id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
        NSDictionary *status = [plist isKindOfClass:NSDictionary.class] ? plist[@"Status"] : nil;
        NSInteger statusCode = [status[@"ec"] respondsToSelector:@selector(integerValue)] ? [status[@"ec"] integerValue] : -1;
        if (statusCode != 0) {
            LCAppleAPIError code2 = statusCode == -21669 ? LCAppleAPIErrorIncorrectVerificationCode : LCAppleAPIErrorUnknown;
            NSString *message = [status[@"em"] isKindOfClass:NSString.class] ? status[@"em"] : @"Two-factor validation failed.";
            [self finishWithSession:nil error:ACPError(code2, message)];
            return;
        }
        self.didPassTwoFactor = YES;
        [self beginHandshake];
    }] resume];
}

- (void)fetchAppTokens {
    NSString *appIdentifier = @"com.apple.gs.xcode.auth";
    uint8_t checksum[CC_SHA256_DIGEST_LENGTH];
    CCHmacContext context;
    CCHmacInit(&context, kCCHmacAlgSHA256, self.sessionKey.bytes, self.sessionKey.length);
    CCHmacUpdate(&context, "apptokens", strlen("apptokens"));
    CCHmacUpdate(&context, self.adsid.UTF8String, strlen(self.adsid.UTF8String));
    CCHmacUpdate(&context, appIdentifier.UTF8String, strlen(appIdentifier.UTF8String));
    CCHmacFinal(&context, checksum);

    NSDictionary *parameters = @{
        @"app": @[appIdentifier],
        @"c": self.challenge,
        @"checksum": [NSData dataWithBytes:checksum length:sizeof(checksum)],
        @"cpd": [self clientInformation],
        @"o": @"apptokens",
        @"t": self.idmsToken,
        @"u": self.adsid,
    };
    [self sendAuthenticationRequestWithParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            [self finishWithSession:nil error:error];
            return;
        }
        NSData *encryptedToken = [response[@"et"] isKindOfClass:NSData.class] ? response[@"et"] : nil;
        NSData *tokenPlistData = encryptedToken ? [LCGCMHelper decryptAppTokenWithKey:self.sessionKey encrypted:encryptedToken] : nil;
        id plist = tokenPlistData ? [NSPropertyListSerialization propertyListWithData:tokenPlistData options:0 format:NULL error:NULL] : nil;
        NSDictionary *tokenInfo = [plist isKindOfClass:NSDictionary.class] ? plist[@"t"][appIdentifier] : nil;
        NSString *token = [tokenInfo[@"token"] isKindOfClass:NSString.class] ? tokenInfo[@"token"] : nil;
        if (!token) {
            [self finishWithSession:nil error:ACPError(LCAppleAPIErrorAuthenticationHandshakeFailed, @"Failed to obtain the developer session token.")];
            return;
        }
        LCAppleSession *session = [[LCAppleSession alloc] init];
        session.appleID = self.appleID;
        session.dsid = self.adsid;
        session.authToken = token;
        if ([tokenInfo[@"expiry"] isKindOfClass:NSNumber.class]) {
            session.expiry = [NSDate dateWithTimeIntervalSince1970:[tokenInfo[@"expiry"] doubleValue] / 1000.0];
        }
        session.anisetteData = self.anisetteData;
        [self finishWithSession:session error:nil];
    }];
}

@end

#pragma mark - LCAppleAuth

@implementation LCAppleAuth

+ (NSURL *)anisetteServerURL {
    NSString *override = [[NSUserDefaults standardUserDefaults] stringForKey:@"ACPAnisetteServerURL"];
    if (override.length) {
        NSURL *url = [NSURL URLWithString:override];
        if (url) {
            return url;
        }
    }
    return [NSURL URLWithString:@"https://ani.sidestore.io"];
}

+ (void)fetchAnisetteDataWithCompletion:(void (^)(LCAnisetteData * _Nullable, NSError * _Nullable))completion {
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithURL:[self anisetteServerURL] completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        LCAnisetteData *anisetteData = nil;
        if (data) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if ([json isKindOfClass:NSDictionary.class]) {
                anisetteData = [[LCAnisetteData alloc] initWithJSON:json];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (anisetteData) {
                completion(anisetteData, nil);
            } else {
                completion(nil, error ?: ACPError(LCAppleAPIErrorAnisetteUnavailable, @"The anisette server returned unusable data."));
            }
        });
    }] resume];
}

+ (void)authenticateWithAppleID:(NSString *)appleID
                       password:(NSString *)password
           verificationHandler:(LCVerificationHandler)verificationHandler
                     completion:(void (^)(LCAppleSession * _Nullable, NSError * _Nullable))completion {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ACPInFlightAuthenticators = [NSMutableSet set];
    });
    LCAppleAuthenticator *authenticator = [[LCAppleAuthenticator alloc] init];
    authenticator.appleID = appleID;
    authenticator.password = password;
    authenticator.verificationHandler = verificationHandler;
    authenticator.completion = completion;
    authenticator.urlSession = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [ACPInFlightAuthenticators addObject:authenticator];
    [authenticator start];
}

@end

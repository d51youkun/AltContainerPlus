//
//  LCAppleAuth.h
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.10.0: Apple ID authentication for the host
//  self-update flow, following the same public protocols SideStore
//  uses: anisette data is fetched as JSON from an anisette server
//  (SideStore's default: https://ani.sidestore.io), and the Apple ID
//  sign-in itself is the Grand Slam (GSA) SRP handshake against
//  gsa.apple.com, yielding a session token for the Apple Developer
//  services API (see LCAppleDeveloperAPI).
//
//  The Apple ID password is only used for the duration of the
//  handshake and is never stored. Two-factor codes are requested
//  through the verification handler and likewise used once.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LCAnisetteData : NSObject
@property (nonatomic, copy) NSString *machineID;
@property (nonatomic, copy) NSString *oneTimePassword;
@property (nonatomic, copy) NSString *localUserID;
@property (nonatomic) unsigned long long routingInfo;
@property (nonatomic, copy) NSString *deviceUniqueIdentifier;
@property (nonatomic, copy) NSString *deviceSerialNumber;
@property (nonatomic, copy) NSString *deviceDescription;
@property (nonatomic, copy) NSDate *date;
@property (nonatomic, copy) NSLocale *locale;
@property (nonatomic, copy) NSTimeZone *timeZone;
- (nullable instancetype)initWithJSON:(NSDictionary *)json;
@end

@interface LCAppleSession : NSObject
@property (nonatomic, copy) NSString *appleID;
@property (nonatomic, copy) NSString *dsid;
@property (nonatomic, copy) NSString *authToken;
@property (nonatomic, copy, nullable) NSDate *expiry;
@property (nonatomic, strong, nullable) LCAnisetteData *anisetteData;
- (NSDictionary *)dictionaryRepresentation;
- (nullable instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

extern NSString *const LCAppleAPIErrorDomain;

typedef NS_ENUM(NSInteger, LCAppleAPIError) {
    LCAppleAPIErrorUnknown = 0,
    LCAppleAPIErrorIncorrectCredentials,
    LCAppleAPIErrorRequiresTwoFactorAuthentication,
    LCAppleAPIErrorIncorrectVerificationCode,
    LCAppleAPIErrorAuthenticationHandshakeFailed,
    LCAppleAPIErrorInvalidParameters,
    LCAppleAPIErrorAnisetteUnavailable,
    LCAppleAPIErrorMaximumAppIDLimitReached,
    LCAppleAPIErrorBundleIdentifierUnavailable,
    LCAppleAPIErrorInvalidBundleIdentifier,
    LCAppleAPIErrorDeviceAlreadyRegistered,
    LCAppleAPIErrorInvalidDeviceID,
    LCAppleAPIErrorInvalidCertificateRequest,
    LCAppleAPIErrorAppIDDoesNotExist,
    LCAppleAPIErrorInvalidAppGroup,
    LCAppleAPIErrorNoTeams,
};

/// Called (on the main queue) when Apple asks for a two-factor code.
/// The receiver must eventually call submitCode with the code the user
/// entered, or nil to cancel.
typedef void (^LCVerificationHandler)(void (^submitCode)(NSString * _Nullable code));

@interface LCAppleAuth : NSObject

/// The anisette server used for new sign-ins. Defaults to SideStore's
/// public server; overridable via the "ACPAnisetteServerURL" default.
+ (NSURL *)anisetteServerURL;

/// Fetches fresh anisette data from the anisette server.
+ (void)fetchAnisetteDataWithCompletion:(void (^)(LCAnisetteData * _Nullable anisetteData, NSError * _Nullable error))completion;

/// Runs the full GSA sign-in (fetching fresh anisette data first).
/// On success the completion receives a session whose auth token can
/// be stored and reused with LCAppleDeveloperAPI; the session's
/// anisette data is only valid for a short window, so developer API
/// calls re-fetch anisette data and swap it in (see
/// -[LCAppleSession refreshedWithAnisetteData:]).
+ (void)authenticateWithAppleID:(NSString *)appleID
                       password:(NSString *)password
           verificationHandler:(nullable LCVerificationHandler)verificationHandler
                     completion:(void (^)(LCAppleSession * _Nullable session, NSError * _Nullable error))completion;

@end

@interface LCAppleSession (Refresh)
- (instancetype)refreshedWithAnisetteData:(LCAnisetteData *)anisetteData;
@end

NS_ASSUME_NONNULL_END

//
//  LCAppleDeveloperAPI.h
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.10.0: minimal client for Apple's legacy
//  developer services API (developerservices2.apple.com, protocol
//  QH65B2) — the same endpoints SideStore/AltSign use after a GSA
//  sign-in to register devices, request a development certificate,
//  register App IDs and app groups, and download provisioning
//  profiles. Requests are authenticated with the LCAppleSession's
//  dsid + app token plus fresh anisette headers.
//

#import <Foundation/Foundation.h>
#import "LCAppleAuth.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCATeam : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) NSString *type;
@property (nonatomic, readonly) BOOL isFreeTeam;
@end

@interface LCADevice : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *identifier; // UDID
@end

@interface LCAAppID : NSObject
@property (nonatomic, copy) NSString *identifier; // internal App ID id
@property (nonatomic, copy) NSString *bundleIdentifier;
@property (nonatomic, copy) NSString *name;
@end

@interface LCAAppGroup : NSObject
@property (nonatomic, copy) NSString *identifier; // internal id, used for assignment
@property (nonatomic, copy) NSString *groupIdentifier; // "group.…"
@property (nonatomic, copy) NSString *name;
@end

@interface LCAppleDeveloperAPI : NSObject
- (instancetype)initWithSession:(LCAppleSession *)session;

- (void)fetchTeamsWithCompletion:(void (^)(NSArray<LCATeam *> * _Nullable teams, NSError * _Nullable error))completion;
- (void)fetchDevicesForTeam:(LCATeam *)team completion:(void (^)(NSArray<LCADevice *> * _Nullable devices, NSError * _Nullable error))completion;
- (void)registerDeviceWithName:(NSString *)name udid:(NSString *)udid team:(LCATeam *)team completion:(void (^)(LCADevice * _Nullable device, NSError * _Nullable error))completion;
/// Returns the DER certificate data for the newly requested
/// development certificate.
- (void)submitCertificateRequest:(NSString *)csrPEM machineName:(NSString *)machineName machineID:(NSString *)machineID team:(LCATeam *)team completion:(void (^)(NSData * _Nullable certificateData, NSError * _Nullable error))completion;
- (void)fetchAppIDsForTeam:(LCATeam *)team completion:(void (^)(NSArray<LCAAppID *> * _Nullable appIDs, NSError * _Nullable error))completion;
- (void)addAppIDWithName:(NSString *)name bundleIdentifier:(NSString *)bundleIdentifier team:(LCATeam *)team completion:(void (^)(LCAAppID * _Nullable appID, NSError * _Nullable error))completion;
- (void)fetchAppGroupsForTeam:(LCATeam *)team completion:(void (^)(NSArray<LCAAppGroup *> * _Nullable groups, NSError * _Nullable error))completion;
- (void)addAppGroupWithName:(NSString *)name groupIdentifier:(NSString *)groupIdentifier team:(LCATeam *)team completion:(void (^)(LCAAppGroup * _Nullable group, NSError * _Nullable error))completion;
- (void)assignAppID:(LCAAppID *)appID toAppGroup:(LCAAppGroup *)group team:(LCATeam *)team completion:(void (^)(BOOL success, NSError * _Nullable error))completion;
- (void)fetchProvisioningProfileForAppID:(LCAAppID *)appID team:(LCATeam *)team completion:(void (^)(NSData * _Nullable profileData, NSError * _Nullable error))completion;
@end

NS_ASSUME_NONNULL_END

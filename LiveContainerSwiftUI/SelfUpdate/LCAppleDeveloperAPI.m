//
//  LCAppleDeveloperAPI.m
//  LiveContainerSwiftUI
//
//  AltContainerPlus 7.10.0: QH65B2 developer services client. See the
//  header for scope. Response parsing follows the documented shape of
//  each .action endpoint (teams/devices/appIds/applicationGroupList/
//  certRequest/provisioningProfile dictionaries, resultCode errors).
//

#import "LCAppleDeveloperAPI.h"

static NSString *const ACPDeveloperServicesBaseURL = @"https://developerservices2.apple.com/services/QH65B2/";
static NSString *const ACPClientID = @"XABBG36SBA";

@implementation LCATeam
- (BOOL)isFreeTeam {
    return [self.type rangeOfString:@"free" options:NSCaseInsensitiveSearch].location != NSNotFound;
}
@end

@implementation LCADevice
@end

@implementation LCAAppID
@end

@implementation LCAAppGroup
@end

@interface LCAppleDeveloperAPI ()
@property (nonatomic, strong) LCAppleSession *session;
@property (nonatomic, strong) NSURLSession *urlSession;
@property (nonatomic, assign) BOOL anisetteReady;
@end

@implementation LCAppleDeveloperAPI

- (instancetype)initWithSession:(LCAppleSession *)session {
    self = [super init];
    if (self) {
        _session = session;
        _urlSession = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
        _anisetteReady = session.anisetteData != nil;
    }
    return self;
}

- (void)ensureAnisetteWithCompletion:(void (^)(NSError * _Nullable error))completion {
    if (self.anisetteReady && self.session.anisetteData) {
        completion(nil);
        return;
    }
    [LCAppleAuth fetchAnisetteDataWithCompletion:^(LCAnisetteData *anisetteData, NSError *error) {
        if (!anisetteData) {
            completion(error);
            return;
        }
        self.session = [self.session refreshedWithAnisetteData:anisetteData];
        self.anisetteReady = YES;
        completion(nil);
    }];
}

- (void)sendRequestToEndpoint:(NSString *)endpoint
                         team:(LCATeam *)team
         additionalParameters:(NSDictionary *)additionalParameters
                   completion:(void (^)(NSDictionary * _Nullable responseDictionary, NSError * _Nullable error))completion {
    [self ensureAnisetteWithCompletion:^(NSError *anisetteError) {
        if (anisetteError) {
            completion(nil, anisetteError);
            return;
        }
        LCAnisetteData *anisette = self.session.anisetteData;
        NSMutableDictionary *parameters = [NSMutableDictionary dictionary];
        parameters[@"clientId"] = ACPClientID;
        parameters[@"protocolVersion"] = @"QH65B2";
        parameters[@"requestId"] = [NSUUID UUID].UUIDString.uppercaseString;
        if (team) {
            parameters[@"teamId"] = team.identifier;
        }
        [parameters addEntriesFromDictionary:additionalParameters];

        NSError *plistError = nil;
        NSData *body = [NSPropertyListSerialization dataWithPropertyList:parameters format:NSPropertyListXMLFormat_v1_0 options:0 error:&plistError];
        if (!body) {
            completion(nil, plistError);
            return;
        }
        NSString *urlString = [NSString stringWithFormat:@"%@%@?clientId=%@", ACPDeveloperServicesBaseURL, endpoint, ACPClientID];
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
        request.HTTPMethod = @"POST";
        request.HTTPBody = body;
        [request setValue:@"text/x-xml-plist" forHTTPHeaderField:@"Content-Type"];
        [request setValue:@"com.apple.gs.xcode.auth" forHTTPHeaderField:@"X-Apple-App-Info"];
        [request setValue:@"11.2 (11B41)" forHTTPHeaderField:@"X-Xcode-Version"];
        [request setValue:self.session.dsid forHTTPHeaderField:@"X-Apple-I-Identity-Id"];
        [request setValue:self.session.authToken forHTTPHeaderField:@"X-Apple-GS-Token"];
        if (anisette) {
            NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
            [request setValue:anisette.oneTimePassword forHTTPHeaderField:@"X-Apple-I-MD"];
            [request setValue:anisette.localUserID forHTTPHeaderField:@"X-Apple-I-MD-LU"];
            [request setValue:anisette.machineID forHTTPHeaderField:@"X-Apple-I-MD-M"];
            [request setValue:[NSString stringWithFormat:@"%llu", anisette.routingInfo] forHTTPHeaderField:@"X-Apple-I-MD-RINFO"];
            [request setValue:[iso stringFromDate:anisette.date] forHTTPHeaderField:@"X-Apple-I-Client-Time"];
            [request setValue:anisette.deviceUniqueIdentifier forHTTPHeaderField:@"X-Mme-Device-Id"];
            [request setValue:anisette.deviceSerialNumber forHTTPHeaderField:@"X-Apple-I-SRL-NO"];
            [request setValue:anisette.timeZone.abbreviation ?: @"UTC" forHTTPHeaderField:@"X-Apple-I-TimeZone"];
            [request setValue:anisette.locale.localeIdentifier forHTTPHeaderField:@"X-Apple-Locale"];
        }
        [[self.urlSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *urlResponse, NSError *error) {
            if (!data) {
                completion(nil, error ?: [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"No response from Apple."}]);
                return;
            }
            id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:&error];
            if (![plist isKindOfClass:NSDictionary.class]) {
                completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"Invalid response from Apple."}]);
                return;
            }
            NSDictionary *response = plist;
            NSInteger resultCode = [response[@"resultCode"] respondsToSelector:@selector(integerValue)] ? [response[@"resultCode"] integerValue] : 0;
            if (resultCode != 0) {
                NSString *message = [response[@"userString"] isKindOfClass:NSString.class] ? response[@"userString"]
                                  : ([response[@"resultString"] isKindOfClass:NSString.class] ? response[@"resultString"] : @"Apple Developer request failed.");
                completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:resultCode userInfo:@{NSLocalizedDescriptionKey: message}]);
                return;
            }
            completion(response, nil);
        }] resume];
    }];
}

#pragma mark - Teams

- (void)fetchTeamsWithCompletion:(void (^)(NSArray<LCATeam *> *, NSError *))completion {
    [self sendRequestToEndpoint:@"listTeams.action" team:nil additionalParameters:@{} completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            completion(nil, error);
            return;
        }
        NSMutableArray<LCATeam *> *teams = [NSMutableArray array];
        for (id entry in [response[@"teams"] isKindOfClass:NSArray.class] ? response[@"teams"] : @[]) {
            if (![entry isKindOfClass:NSDictionary.class]) {
                continue;
            }
            LCATeam *team = [[LCATeam alloc] init];
            team.identifier = [entry[@"teamId"] isKindOfClass:NSString.class] ? entry[@"teamId"] : nil;
            team.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"";
            team.type = [entry[@"type"] isKindOfClass:NSString.class] ? entry[@"type"] : nil;
            if (team.identifier) {
                [teams addObject:team];
            }
        }
        if (!teams.count) {
            completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorNoTeams userInfo:@{NSLocalizedDescriptionKey: @"No developer teams are available for this Apple ID."}]);
            return;
        }
        completion(teams, nil);
    }];
}

#pragma mark - Devices

- (void)fetchDevicesForTeam:(LCATeam *)team completion:(void (^)(NSArray<LCADevice *> *, NSError *))completion {
    [self sendRequestToEndpoint:@"ios/listDevices.action" team:team additionalParameters:@{} completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            completion(nil, error);
            return;
        }
        NSMutableArray<LCADevice *> *devices = [NSMutableArray array];
        for (id entry in [response[@"devices"] isKindOfClass:NSArray.class] ? response[@"devices"] : @[]) {
            if (![entry isKindOfClass:NSDictionary.class]) {
                continue;
            }
            LCADevice *device = [[LCADevice alloc] init];
            device.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"";
            device.identifier = [entry[@"deviceNumber"] isKindOfClass:NSString.class] ? entry[@"deviceNumber"] : nil;
            if (device.identifier) {
                [devices addObject:device];
            }
        }
        completion(devices, nil);
    }];
}

- (void)registerDeviceWithName:(NSString *)name udid:(NSString *)udid team:(LCATeam *)team completion:(void (^)(LCADevice *, NSError *))completion {
    NSDictionary *parameters = @{@"deviceNumber": udid, @"name": name};
    [self sendRequestToEndpoint:@"ios/addDevice.action" team:team additionalParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            // resultCode 35 with an "already exists" message means the
            // device is registered; surface a dedicated code so the
            // caller can continue by fetching the device list.
            if (error.code == 35 && [error.localizedDescription rangeOfString:@"already exists" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorDeviceAlreadyRegistered userInfo:@{NSLocalizedDescriptionKey: error.localizedDescription}]);
                return;
            }
            completion(nil, error);
            return;
        }
        NSDictionary *entry = [response[@"device"] isKindOfClass:NSDictionary.class] ? response[@"device"] : nil;
        LCADevice *device = [[LCADevice alloc] init];
        device.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : name;
        device.identifier = [entry[@"deviceNumber"] isKindOfClass:NSString.class] ? entry[@"deviceNumber"] : udid;
        completion(device, nil);
    }];
}

#pragma mark - Certificates

- (void)submitCertificateRequest:(NSString *)csrPEM machineName:(NSString *)machineName machineID:(NSString *)machineID team:(LCATeam *)team completion:(void (^)(NSData *, NSError *))completion {
    NSDictionary *parameters = @{@"csrContent": csrPEM, @"machineId": machineID, @"machineName": machineName};
    [self sendRequestToEndpoint:@"ios/submitDevelopmentCSR.action" team:team additionalParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            completion(nil, error);
            return;
        }
        NSDictionary *certRequest = [response[@"certRequest"] isKindOfClass:NSDictionary.class] ? response[@"certRequest"] : nil;
        NSData *certificateData = [certRequest[@"certContent"] isKindOfClass:NSData.class] ? certRequest[@"certContent"] : nil;
        if (!certificateData.length) {
            completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorInvalidCertificateRequest userInfo:@{NSLocalizedDescriptionKey: @"Apple did not return a certificate. The team may have reached its development certificate limit."}]);
            return;
        }
        completion(certificateData, nil);
    }];
}

#pragma mark - App IDs

- (void)fetchAppIDsForTeam:(LCATeam *)team completion:(void (^)(NSArray<LCAAppID *> *, NSError *))completion {
    [self sendRequestToEndpoint:@"ios/listAppIds.action" team:team additionalParameters:@{} completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            completion(nil, error);
            return;
        }
        NSMutableArray<LCAAppID *> *appIDs = [NSMutableArray array];
        for (id entry in [response[@"appIds"] isKindOfClass:NSArray.class] ? response[@"appIds"] : @[]) {
            if (![entry isKindOfClass:NSDictionary.class]) {
                continue;
            }
            LCAAppID *appID = [[LCAAppID alloc] init];
            appID.identifier = [entry[@"appIdId"] isKindOfClass:NSString.class] ? entry[@"appIdId"] : nil;
            appID.bundleIdentifier = [entry[@"identifier"] isKindOfClass:NSString.class] ? entry[@"identifier"] : nil;
            appID.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"";
            if (appID.identifier && appID.bundleIdentifier) {
                [appIDs addObject:appID];
            }
        }
        completion(appIDs, nil);
    }];
}

- (void)addAppIDWithName:(NSString *)name bundleIdentifier:(NSString *)bundleIdentifier team:(LCATeam *)team completion:(void (^)(LCAAppID *, NSError *))completion {
    NSDictionary *parameters = @{@"identifier": bundleIdentifier, @"name": name};
    [self sendRequestToEndpoint:@"ios/addAppId.action" team:team additionalParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            LCAppleAPIError mapped = LCAppleAPIErrorUnknown;
            if (error.code == 9120) {
                mapped = LCAppleAPIErrorMaximumAppIDLimitReached;
            } else if (error.code == 9401) {
                mapped = LCAppleAPIErrorBundleIdentifierUnavailable;
            } else if (error.code == 9412) {
                mapped = LCAppleAPIErrorInvalidBundleIdentifier;
            }
            if (mapped != LCAppleAPIErrorUnknown) {
                completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:mapped userInfo:@{NSLocalizedDescriptionKey: error.localizedDescription}]);
                return;
            }
            completion(nil, error);
            return;
        }
        NSDictionary *entry = [response[@"appId"] isKindOfClass:NSDictionary.class] ? response[@"appId"] : nil;
        LCAAppID *appID = [[LCAAppID alloc] init];
        appID.identifier = [entry[@"appIdId"] isKindOfClass:NSString.class] ? entry[@"appIdId"] : nil;
        appID.bundleIdentifier = [entry[@"identifier"] isKindOfClass:NSString.class] ? entry[@"identifier"] : bundleIdentifier;
        appID.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : name;
        if (!appID.identifier) {
            completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"Apple did not return the new App ID."}]);
            return;
        }
        completion(appID, nil);
    }];
}

#pragma mark - App Groups

- (void)fetchAppGroupsForTeam:(LCATeam *)team completion:(void (^)(NSArray<LCAAppGroup *> *, NSError *))completion {
    [self sendRequestToEndpoint:@"ios/listApplicationGroups.action" team:team additionalParameters:@{} completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            completion(nil, error);
            return;
        }
        NSMutableArray<LCAAppGroup *> *groups = [NSMutableArray array];
        for (id entry in [response[@"applicationGroupList"] isKindOfClass:NSArray.class] ? response[@"applicationGroupList"] : @[]) {
            if (![entry isKindOfClass:NSDictionary.class]) {
                continue;
            }
            LCAAppGroup *group = [[LCAAppGroup alloc] init];
            group.identifier = [entry[@"applicationGroup"] isKindOfClass:NSString.class] ? entry[@"applicationGroup"] : nil;
            group.groupIdentifier = [entry[@"identifier"] isKindOfClass:NSString.class] ? entry[@"identifier"] : nil;
            group.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : @"";
            if (group.identifier && group.groupIdentifier) {
                [groups addObject:group];
            }
        }
        completion(groups, nil);
    }];
}

- (void)addAppGroupWithName:(NSString *)name groupIdentifier:(NSString *)groupIdentifier team:(LCATeam *)team completion:(void (^)(LCAAppGroup *, NSError *))completion {
    NSDictionary *parameters = @{@"identifier": groupIdentifier, @"name": name};
    [self sendRequestToEndpoint:@"ios/addApplicationGroup.action" team:team additionalParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            completion(nil, error);
            return;
        }
        NSDictionary *entry = [response[@"applicationGroup"] isKindOfClass:NSDictionary.class] ? response[@"applicationGroup"] : nil;
        LCAAppGroup *group = [[LCAAppGroup alloc] init];
        group.identifier = [entry[@"applicationGroup"] isKindOfClass:NSString.class] ? entry[@"applicationGroup"] : nil;
        group.groupIdentifier = [entry[@"identifier"] isKindOfClass:NSString.class] ? entry[@"identifier"] : groupIdentifier;
        group.name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : name;
        if (!group.identifier) {
            completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorInvalidAppGroup userInfo:@{NSLocalizedDescriptionKey: @"Apple did not return the new app group."}]);
            return;
        }
        completion(group, nil);
    }];
}

- (void)assignAppID:(LCAAppID *)appID toAppGroup:(LCAAppGroup *)group team:(LCATeam *)team completion:(void (^)(BOOL, NSError *))completion {
    NSDictionary *parameters = @{@"appIdId": appID.identifier, @"applicationGroups": @[group.identifier]};
    [self sendRequestToEndpoint:@"ios/assignApplicationGroupToAppId.action" team:team additionalParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        completion(response != nil, error);
    }];
}

#pragma mark - Provisioning Profiles

- (void)fetchProvisioningProfileForAppID:(LCAAppID *)appID team:(LCATeam *)team completion:(void (^)(NSData *, NSError *))completion {
    NSDictionary *parameters = @{@"appIdId": appID.identifier};
    [self sendRequestToEndpoint:@"ios/downloadTeamProvisioningProfile.action" team:team additionalParameters:parameters completion:^(NSDictionary *response, NSError *error) {
        if (!response) {
            completion(nil, error);
            return;
        }
        NSDictionary *profile = [response[@"provisioningProfile"] isKindOfClass:NSDictionary.class] ? response[@"provisioningProfile"] : nil;
        NSData *profileData = [profile[@"encodedProfile"] isKindOfClass:NSData.class] ? profile[@"encodedProfile"] : nil;
        if (!profileData.length) {
            completion(nil, [NSError errorWithDomain:LCAppleAPIErrorDomain code:LCAppleAPIErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"Apple did not return a provisioning profile."}]);
            return;
        }
        completion(profileData, nil);
    }];
}

@end

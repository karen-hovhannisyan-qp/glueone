#import "YuwellBridge.h"
#import <TargetConditionals.h>

#if !TARGET_OS_SIMULATOR
#import "SDK/CGMAlgo.h"
#endif

static NSString *const kService = @"00001000-1212-efde-1523-785feabcd123";
static NSString *const kWrite = @"00001002-1212-efde-1523-785feabcd123";
static NSString *const kRead = @"00001001-1212-efde-1523-785feabcd123";

@implementation YuwellBridge

#if !TARGET_OS_SIMULATOR

static EDevice *YWDevice(void) {
    static EDevice *device;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ device = [EDevice getEnumDevice:@"Anytime0000000000"]; });
    return device;
}

static NSArray<NSDictionary *> *YWPoints(NSArray<Glucose *> *list) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:list.count];
    for (Glucose *g in list) {
        [out addObject:@{@"id": @(g.glucoseId), @"iw": @(g.iw), @"ib": @(g.ib), @"t": @(g.T)}];
    }
    return out;
}

static NSDictionary *YWResult(CurrentGlucose *c) {
    if (c == nil) return nil;
    return @{@"mgdl": @(c.GluMG), @"trend": @((int)c.trend), @"error": @((int)c.errorCode)};
}

+ (BOOL)isAvailable { return YES; }
+ (NSString *)serviceUUID { return YWDevice().eGattMessage.UUID_SERVICE ?: kService; }
+ (NSString *)writeUUID { return YWDevice().eGattMessage.UUID_WRITE ?: kWrite; }
+ (NSString *)readUUID { return YWDevice().eGattMessage.UUID_READ ?: kRead; }
+ (NSInteger)initNumber { return YWDevice() ? YWDevice().initNumber : 15; }
+ (NSInteger)endNumber { return YWDevice() ? YWDevice().endNumber : 7695; }
+ (NSString *)algorithmVersion { return [AlgorithmTools getVersionName] ?: @"unknown"; }

+ (NSData *)ackRequest { return [ProtocalTools push_response_notification] ?: [NSData data]; }
+ (NSData *)setDateRequest { return [ProtocalTools setDate_request] ?: [NSData data]; }
+ (BOOL)setDateOk:(NSData *)resp { @try { return [ProtocalTools setDate_response:resp]; } @catch (NSException *e) { return NO; } }
+ (NSData *)setIdRequestA:(NSArray<NSNumber *> *)a b:(NSArray<NSNumber *> *)b { return [ProtocalTools setID_request:a andRandomB:b] ?: [NSData data]; }
+ (NSInteger)setIdResponse:(NSData *)resp a:(NSArray<NSNumber *> *)a { @try { return [ProtocalTools setID_response:resp andRandomA:a]; } @catch (NSException *e) { return -1; } }
+ (NSData *)querySsnRequest { return [ProtocalTools querySSN_request] ?: [NSData data]; }
+ (NSString *)querySsnResponse:(NSData *)resp kCipher:(NSInteger)kCipher { @try { return [ProtocalTools querySSN_response:resp secretKey:kCipher]; } @catch (NSException *e) { return nil; } }
+ (NSData *)setParamsK:(float)k r:(float)r kCipher:(NSInteger)kCipher authId:(NSString *)authId {
    return [ProtocalTools setParameters_request:k andR:r secretKey:kCipher andID:authId] ?: [NSData data];
}
+ (BOOL)setParamsOk:(NSData *)resp kCipher:(NSInteger)kCipher { @try { return [ProtocalTools setParameters_response:resp secretKey:kCipher] != nil; } @catch (NSException *e) { return NO; } }
+ (NSData *)sensorInitRequest { return [ProtocalTools init_request] ?: [NSData data]; }
+ (BOOL)sensorInitOk:(NSData *)resp { @try { return [ProtocalTools init_response:resp]; } @catch (NSException *e) { return NO; } }
+ (NSData *)lowPowerRequest { return [ProtocalTools lowPower_request] ?: [NSData data]; }
+ (BOOL)lowPowerOk:(NSData *)resp { @try { return [ProtocalTools lowPower_response:resp]; } @catch (NSException *e) { return NO; } }
+ (NSData *)checkIdRequest:(NSArray<NSNumber *> *)b { return [ProtocalTools checkID_request:b] ?: [NSData data]; }
+ (BOOL)checkIdOk:(NSData *)resp { @try { return [ProtocalTools checkID_response:resp]; } @catch (NSException *e) { return NO; } }
+ (NSData *)resetRequest { return [ProtocalTools reset_request] ?: [NSData data]; }
+ (NSData *)pullFrom:(NSInteger)from count:(NSInteger)count { return [ProtocalTools pullGlucose_series_request:from andNumber:count] ?: [NSData data]; }
+ (NSData *)unbindRequest:(NSString *)authId { return [ProtocalTools unBind_request:authId] ?: [NSData data]; }
+ (BOOL)unbindOk:(NSData *)resp { @try { return [ProtocalTools unBind_response:resp]; } @catch (NSException *e) { return NO; } }

+ (NSDictionary<NSString *, NSNumber *> *)parsePush:(NSData *)data kCipher:(NSInteger)kCipher {
    @try {
        Glucose *g = (data.length == 19) ? [ProtocalTools getCurrentGlucoseCT5ByVoltage:data secretKey:kCipher]
                                         : [ProtocalTools getCurrentGlucoseCT5:data secretKey:kCipher];
        if (g == nil) return nil;
        return YWPoints(@[g]).firstObject;
    } @catch (NSException *e) {
        return nil;
    }
}

+ (NSArray<NSDictionary<NSString *, NSNumber *> *> *)parseSeries:(NSData *)data kCipher:(NSInteger)kCipher voltage:(BOOL)voltage {
    @try {
        NSArray<Glucose *> *list = voltage ? [ProtocalTools getCurrentGlucose_series_CT5ByVoltage:data secretKey:kCipher]
                                           : [ProtocalTools getCurrentGlucose_series_CT5:data secretKey:kCipher];
        if (list == nil) return nil;
        return YWPoints(list);
    } @catch (NSException *e) {
        return nil;
    }
}

+ (NSDictionary<NSString *, id> *)verifyAdvertisement:(NSDictionary<NSString *, id> *)advertisement {
    @try {
        Verify *v = [ProtocalTools verify:advertisement];
        if (v == nil || v.name.length == 0) return nil;
        return @{@"name": v.name, @"isBound": @(v.isBound)};
    } @catch (NSException *e) {
        return nil;
    }
}

+ (NSDictionary<NSString *, NSNumber *> *)decodeSsn:(NSString *)ssn {
    @try {
        KRDecodeData *d = [AlgorithmTools decodeCT:ssn];
        if (d == nil || d.k <= 0) return nil;
        return @{@"k": @(d.k), @"r": @(d.r)};
    } @catch (NSException *e) {
        return nil;
    }
}

+ (NSDictionary<NSString *, NSNumber *> *)latestGlucoseId:(int)glucoseId iw:(float)iw ib:(float)ib t:(float)t
                                                       k:(float)k r:(float)r timeMs:(long long)timeMs name:(NSString *)name {
    @try {
        LatestData *data = [[LatestData alloc] initWithParameters:glucoseId andIw:iw andIb:ib andT:t andK0:k andR:r
                                                    andTimeMillis:(long)timeMs andName:name];
        return YWResult([AlgorithmTools algorithmLatestGlucose:data]);
    } @catch (NSException *e) {
        return nil;
    }
}

+ (NSDictionary<NSString *, NSNumber *> *)fullGlucoseId:(int)glucoseId iws:(NSArray<NSNumber *> *)iws ibs:(NSArray<NSNumber *> *)ibs
                                                    ts:(NSArray<NSNumber *> *)ts k:(float)k r:(float)r startMs:(long long)startMs name:(NSString *)name {
    @try {
        HistoryData *data = [[HistoryData alloc] initWithParameters:glucoseId andIws:iws andIbs:ibs andTs:ts andK0:k andR:r
                                                 andStartTimeMillis:(long)startMs andName:name];
        return YWResult([AlgorithmTools algorithmGlucose:data]);
    } @catch (NSException *e) {
        return nil;
    }
}

#else  // ---------------------------------------------------------------- simulator stubs

+ (BOOL)isAvailable { return NO; }
+ (NSString *)serviceUUID { return kService; }
+ (NSString *)writeUUID { return kWrite; }
+ (NSString *)readUUID { return kRead; }
+ (NSInteger)initNumber { return 15; }
+ (NSInteger)endNumber { return 7695; }
+ (NSString *)algorithmVersion { return @"simulator"; }
+ (NSData *)ackRequest { return [NSData data]; }
+ (NSData *)setDateRequest { return [NSData data]; }
+ (BOOL)setDateOk:(NSData *)resp { return NO; }
+ (NSData *)setIdRequestA:(NSArray<NSNumber *> *)a b:(NSArray<NSNumber *> *)b { return [NSData data]; }
+ (NSInteger)setIdResponse:(NSData *)resp a:(NSArray<NSNumber *> *)a { return -1; }
+ (NSData *)querySsnRequest { return [NSData data]; }
+ (NSString *)querySsnResponse:(NSData *)resp kCipher:(NSInteger)kCipher { return nil; }
+ (NSData *)setParamsK:(float)k r:(float)r kCipher:(NSInteger)kCipher authId:(NSString *)authId { return [NSData data]; }
+ (BOOL)setParamsOk:(NSData *)resp kCipher:(NSInteger)kCipher { return NO; }
+ (NSData *)sensorInitRequest { return [NSData data]; }
+ (BOOL)sensorInitOk:(NSData *)resp { return NO; }
+ (NSData *)lowPowerRequest { return [NSData data]; }
+ (BOOL)lowPowerOk:(NSData *)resp { return NO; }
+ (NSData *)checkIdRequest:(NSArray<NSNumber *> *)b { return [NSData data]; }
+ (BOOL)checkIdOk:(NSData *)resp { return NO; }
+ (NSData *)resetRequest { return [NSData data]; }
+ (NSData *)pullFrom:(NSInteger)from count:(NSInteger)count { return [NSData data]; }
+ (NSData *)unbindRequest:(NSString *)authId { return [NSData data]; }
+ (BOOL)unbindOk:(NSData *)resp { return NO; }
+ (NSDictionary<NSString *, NSNumber *> *)parsePush:(NSData *)data kCipher:(NSInteger)kCipher { return nil; }
+ (NSArray<NSDictionary<NSString *, NSNumber *> *> *)parseSeries:(NSData *)data kCipher:(NSInteger)kCipher voltage:(BOOL)voltage { return nil; }
+ (NSDictionary<NSString *, id> *)verifyAdvertisement:(NSDictionary<NSString *, id> *)advertisement { return nil; }
+ (NSDictionary<NSString *, NSNumber *> *)decodeSsn:(NSString *)ssn { return nil; }
+ (NSDictionary<NSString *, NSNumber *> *)latestGlucoseId:(int)glucoseId iw:(float)iw ib:(float)ib t:(float)t
                                                       k:(float)k r:(float)r timeMs:(long long)timeMs name:(NSString *)name { return nil; }
+ (NSDictionary<NSString *, NSNumber *> *)fullGlucoseId:(int)glucoseId iws:(NSArray<NSNumber *> *)iws ibs:(NSArray<NSNumber *> *)ibs
                                                    ts:(NSArray<NSNumber *> *)ts k:(float)k r:(float)r startMs:(long long)startMs name:(NSString *)name { return nil; }

#endif

@end

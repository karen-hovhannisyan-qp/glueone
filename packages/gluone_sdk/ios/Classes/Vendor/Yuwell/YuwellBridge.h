// Thin Objective-C shim over the Yuwell iOS SDK (libCGMAlgo.a).
//
// Why: the SDK's selectors (e.g. getCurrentGlucoseCT5ByVoltage:secretKey:) have ambiguous Swift names and the
// header has no nullability annotations; the library is also arm64-device-only (no simulator slice).
// This shim gives Swift a small, explicitly named, nullability-annotated API and compiles to stubs on the
// simulator so the app still builds and runs there (in demo mode).

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface YuwellBridge : NSObject

/// NO on the simulator (no SDK slice) — the app falls back to demo mode.
+ (BOOL)isAvailable NS_SWIFT_NAME(isAvailable());

+ (NSString *)serviceUUID NS_SWIFT_NAME(serviceUUID());
+ (NSString *)writeUUID NS_SWIFT_NAME(writeUUID());
+ (NSString *)readUUID NS_SWIFT_NAME(readUUID());
+ (NSInteger)initNumber NS_SWIFT_NAME(initNumber());
+ (NSInteger)endNumber NS_SWIFT_NAME(endNumber());
+ (NSString *)algorithmVersion NS_SWIFT_NAME(algorithmVersion());

+ (NSData *)ackRequest NS_SWIFT_NAME(ack());
+ (NSData *)setDateRequest NS_SWIFT_NAME(setDateRequest());
+ (BOOL)setDateOk:(NSData *)resp NS_SWIFT_NAME(setDateOk(_:));
+ (NSData *)setIdRequestA:(NSArray<NSNumber *> *)a b:(NSArray<NSNumber *> *)b NS_SWIFT_NAME(setIdRequest(_:_:));
+ (NSInteger)setIdResponse:(NSData *)resp a:(NSArray<NSNumber *> *)a NS_SWIFT_NAME(setIdResponse(_:_:));
+ (NSData *)querySsnRequest NS_SWIFT_NAME(querySsnRequest());
+ (nullable NSString *)querySsnResponse:(NSData *)resp kCipher:(NSInteger)kCipher NS_SWIFT_NAME(querySsnResponse(_:_:));
+ (NSData *)setParamsK:(float)k r:(float)r kCipher:(NSInteger)kCipher authId:(NSString *)authId NS_SWIFT_NAME(setParamsRequest(k:r:kCipher:authId:));
+ (BOOL)setParamsOk:(NSData *)resp kCipher:(NSInteger)kCipher NS_SWIFT_NAME(setParamsOk(_:_:));
+ (NSData *)sensorInitRequest NS_SWIFT_NAME(sensorInitRequest());
+ (BOOL)sensorInitOk:(NSData *)resp NS_SWIFT_NAME(sensorInitOk(_:));
+ (NSData *)lowPowerRequest NS_SWIFT_NAME(lowPowerRequest());
+ (BOOL)lowPowerOk:(NSData *)resp NS_SWIFT_NAME(lowPowerOk(_:));
+ (NSData *)checkIdRequest:(NSArray<NSNumber *> *)b NS_SWIFT_NAME(checkIdRequest(_:));
+ (BOOL)checkIdOk:(NSData *)resp NS_SWIFT_NAME(checkIdOk(_:));
+ (NSData *)resetRequest NS_SWIFT_NAME(resetRequest());
+ (NSData *)pullFrom:(NSInteger)from count:(NSInteger)count NS_SWIFT_NAME(pullRequest(from:count:));
+ (NSData *)unbindRequest:(NSString *)authId NS_SWIFT_NAME(unbindRequest(_:));
+ (BOOL)unbindOk:(NSData *)resp NS_SWIFT_NAME(unbindOk(_:));

/// Keys: id, iw, ib, t. 19-byte pushes carry electrode voltages (same rule as the Yuwell iOS demo).
+ (nullable NSDictionary<NSString *, NSNumber *> *)parsePush:(NSData *)data kCipher:(NSInteger)kCipher NS_SWIFT_NAME(parsePush(_:_:));
+ (nullable NSArray<NSDictionary<NSString *, NSNumber *> *> *)parseSeries:(NSData *)data kCipher:(NSInteger)kCipher voltage:(BOOL)voltage NS_SWIFT_NAME(parseSeries(_:_:voltage:));

/// Keys: name (NSString), isBound (NSNumber bool). nil when the advertisement is not a Yuwell CGM.
+ (nullable NSDictionary<NSString *, id> *)verifyAdvertisement:(NSDictionary<NSString *, id> *)advertisement NS_SWIFT_NAME(verifyAdvertisement(_:));

/// Keys: k, r. nil when K <= 0 (guide: abort binding).
+ (nullable NSDictionary<NSString *, NSNumber *> *)decodeSsn:(NSString *)ssn NS_SWIFT_NAME(decodeSsn(_:));

/// Keys: mgdl, trend, error. nil when the SDK returns nothing.
+ (nullable NSDictionary<NSString *, NSNumber *> *)latestGlucoseId:(int)glucoseId iw:(float)iw ib:(float)ib t:(float)t
                                                              k:(float)k r:(float)r timeMs:(long long)timeMs name:(NSString *)name
    NS_SWIFT_NAME(latestGlucose(id:iw:ib:t:k:r:timeMs:name:));

+ (nullable NSDictionary<NSString *, NSNumber *> *)fullGlucoseId:(int)glucoseId iws:(NSArray<NSNumber *> *)iws ibs:(NSArray<NSNumber *> *)ibs
                                                           ts:(NSArray<NSNumber *> *)ts k:(float)k r:(float)r startMs:(long long)startMs name:(NSString *)name
    NS_SWIFT_NAME(fullGlucose(id:iws:ibs:ts:k:r:startMs:name:));

@end

NS_ASSUME_NONNULL_END

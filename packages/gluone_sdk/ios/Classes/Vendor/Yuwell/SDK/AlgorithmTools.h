//
//  AlgorithmTools.h
//  CGMAlgo
//
//  Created by yuwell on 2024/11/5.
//
#import <Foundation/Foundation.h>
#import "KRDecodeData.h"
#import "CurrentGlucose.h"

NS_ASSUME_NONNULL_BEGIN

@interface AlgorithmTools : NSObject
/**
 * 计算历史数据 Calculate historical data
 * @param data 历史数据对象 {@link HistoryData}
 * @return 最终血糖计算结果 {@link CurrentGlucose}
 */
+ (CurrentGlucose *)algorithmGlucose:(HistoryData *)data;

/**
 * 计算最新数据 Calculating latest glucose data
 * @param data 最新数据对象 {@link LatestData}
 * @return 血糖计算结果 {@link CurrentGlucose}
 */
+ (CurrentGlucose *)algorithmLatestGlucose:(LatestData *)data;

/**
  * 解析KR二维码信息 Parsing KR QR code information
  * @param message 二维码信息字符数组 QR Code information char array
  * @return 解码后的数据对象 {@link KRDecodeData}
  */
+ (KRDecodeData *)decodeCT:(NSString *)message;

/**
 * 获取SDK版本号 Get SDK version number
 * @return SDK版本信息 {@link SDKVersion}
 */
+ (NSString *)getVersionName;

@end


/**
 * Algorithm version
 */
@interface SDKVersion : NSObject

- (NSString *)getVersion;

- (NSString *)toString;

@end

NS_ASSUME_NONNULL_END

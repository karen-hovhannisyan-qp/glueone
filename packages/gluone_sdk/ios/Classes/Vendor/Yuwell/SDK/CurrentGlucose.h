//
//  CurrentGlucose.h
//  CGMAlgo
//
//  Created by yuwell on 2024/11/5.
//

#import <Foundation/Foundation.h>
#import "EDevice.h"

NS_ASSUME_NONNULL_BEGIN

/**
 * Output Parameters {@link AlgorithmTools}
 * @author minyuchun
 */
@interface CurrentGlucose : NSObject
/**
 * glucoseId
 */
@property (nonatomic, assign) int glucoseId;
/**
 * Cumulative Day
 */
@property (nonatomic, assign) int dayCount;
/**
 * glucose hour
 */
@property (nonatomic, assign) int hour;
/**
 * glucose minute
 */
@property (nonatomic, assign) int minute;
/**
 * The sensor signal is converted into a glucose signal mg/dL
 */
@property (nonatomic, assign) int GluMG;
/**
 * calibration count
 */
@property (nonatomic, assign) int BGCount;
/**
 * Valid data count after each calibration
 */
@property (nonatomic, assign) int BGICount;
/**
 * Error
 * 设置错误代码 Set error code
 * errorCodeId 错误代码ID Error code ID
*/
@property (nonatomic, assign) ErrorCode errorCode;
/**
 * 设置趋势信息 Set trend information
 * trendId 趋势ID Trend I * {@link Trend}
 */
@property (nonatomic, assign) Trend trend;
/**
 * Countdown - day used with countdownHours and countdownMinutes
 */
@property (nonatomic, assign) int countdownDays;
/**
 * Countdown - hour
 */
@property (nonatomic, assign) int countdownHours;
/**
 * Countdown - minute
 */
@property (nonatomic, assign) int countdownMinutes;

- (NSString *)toString;

@end



/**
 * Algorithm parameters，{@link AlgorithmTools}
 */
@interface HistoryData : NSObject
/**
 * glucoseId
 */
@property (nonatomic, assign) int glucoseId;
/**
 * CGM Warm-up time, expressed in points, 20 points equals 1 hour
 * Call the method new LatestData(...), automatically configure {@link EDevice} it when passing in the Transmitter name
 */
@property (nonatomic, assign) int initCount;
/**
 * CGM end time, expressed in points, 7220 points equals 14days + 1 hour
 * Call the method  new LatestData(...), automatically configure {@link EDevice} it when passing in the Transmitter name
 */
@property (nonatomic, assign) int endCount;
/**
 * algorithm number tag
 * Call the method new LatestData(...), automatically configure {@link EDevice} it when passing in the Transmitter name
 */
@property (nonatomic, assign) int algorithm;
/**
 * {@link ProtocolTools.Glucose} iws[] all glucose
 */
@property (nonatomic, copy) NSArray<NSNumber*> *Iws;
/**
 * ProtocolTools.Glucose} ibs[] all glucose
 */
@property (nonatomic, copy) NSArray<NSNumber*> *Ibs;
/**
 * ProtocolTools.Glucose} Ts[] all glucose
 */
@property (nonatomic, copy) NSArray<NSNumber*> *Ts;
/**
 * QR Code information K
 */
@property (nonatomic, assign) float K0;
/**
 * QR Code information R
 */
@property (nonatomic, assign) float R;
/**
 * {@link ist.com.sdk.ProtocolTools.Glucose} startYear glucoseId is 0
 * Call the method setStartTimeMillis(startTimeMillis), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, startYear is 2024
 */
@property (nonatomic, assign) int startYear;
/**
 * {@link ist.com.sdk.ProtocolTools.Glucose} startMonth glucoseId is 0
 * Call the method setStartTimeMillis(startTimeMillis), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, startMonth is 8
 */
@property (nonatomic, assign) int startMonth;
/**
 * {@link ProtocolTools.Glucose} startDay glucoseId is 0
 * Call the method setStartTimeMillis(startTimeMillis), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, startDay is 29
 */
@property (nonatomic, assign) int startDay;
/**
 * {@link ProtocolTools.Glucose} startHour glucoseId is 0
 * Call the method setStartTimeMillis(startTimeMillis), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, startHour is 13
 */
@property (nonatomic, assign) int startHour;
/**
 * {@link.Glucose} startMinute glucoseId is 0
 * Call the method setStartTimeMillis(startTimeMillis), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, startMinute is 30
 */
@property (nonatomic, assign) int startMinute;
/**
 * QR code information
 */
@property (nonatomic, copy) NSString *sensorInfo;
/**
 * 设置开始时间并自动解析年月日时分
 * Set start time and automatically parse year, month, day, hour, minute
 * param startTimeMillis 开始时间毫秒值 Start time in milliseconds
 */
@property (nonatomic, assign) long startTimeMillis;

- (id)initWithParameters:(int)glucoseId
                  andIws:(NSArray<NSNumber*> *)iws
                  andIbs:(NSArray<NSNumber*> *)ibs
                   andTs:(NSArray<NSNumber*> *)ts
                   andK0:(float)k0
                    andR:(float)r
      andStartTimeMillis:(long)startTimeMillis
                 andName:(NSString *)name;

/**
 * 设置发射器名称并自动配置设备参数
 * Set transmitter name and automatically configure device parameters
 * @param name 发射器名称 Transmitter name
 */
- (void)setTransmitterName:(NSString *)name;

- (NSString *)toString;

@end


@interface LatestData : NSObject
/**
 * glucoseId
 */
@property (nonatomic, assign) int glucoseId;
/**
 * CGM Warm-up time, expressed in points, 20 points equals 1 hour
 * Call the method new LatestData(...), automatically configure {@link EDevice} it when passing in the Transmitter name
 */
@property (nonatomic, assign) int initCount;
/**
 * CGM end time, expressed in points, 7220 points equals 14days + 1 hour
 * Call the method  new LatestData(...), automatically configure {@link EDevice} it when passing in the Transmitter name
 */
@property (nonatomic, assign) int endCount;
/**
 * algorithm number tag
 * Call the method new LatestData(...), automatically configure {@link EDevice} it when passing in the Transmitter name
 */
@property (nonatomic, assign) int algorithm;
/**
 *  {@link Glucose} iw
 */
@property (nonatomic, assign) float Iw;
/**
 * {@link Glucose} ib
 */
@property (nonatomic, assign) float Ib;
/**
 * {@link Glucose} T
 */
@property (nonatomic, assign) float T;
/**
 * QR Code information K
 */
@property (nonatomic, assign) float K0;
/**
 * QR Code information R
 */
@property (nonatomic, assign) float R;
/**
 * {@link Glucose} year
 * Call the method new LatestData(...,timeMillis,...), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, year is 2024
 */
@property (nonatomic, assign) int year;
/**
 * {@link Glucose} month
 * Call the method new LatestData(...,timeMillis,...), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, month is 8
 */
@property (nonatomic, assign) int month;
/**
 * {@link Glucose} day
 * Call the method new LatestData(...,timeMillis,...), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, day is 29
 */
@property (nonatomic, assign) int day;
/**
 * {@linkGlucose} hour
 * Call the method new LatestData(...,timeMillis,...), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, hour is 13
 */
@property (nonatomic, assign) int hour;
/**
 * {@link Glucose} minute
 * Call the method new LatestData(...,timeMillis,...), timeMillis Automatic allocation
 * for example 2024-08-29 13:30, minute is 30
 */
@property (nonatomic, assign) int minute;
/**
 * QR code information
 */
@property (nonatomic, copy) NSString *sensorInfo;

/**
 * 设置时间并自动解析年月日时分
 * Set time and automatically parse year, month, day, hour, minute
 * param timeMillis 时间毫秒值 Time in milliseconds
*/
@property (nonatomic, assign) long timeMillis;

- (id)initWithParameters:(int)glucoseId
                   andIw:(float)iw
                   andIb:(float)ib
                    andT:(float)t
                   andK0:(float)k0
                    andR:(float)r
           andTimeMillis:(long)timeMillis
                 andName:(NSString *)name;
/**
 * 设置发射器名称并自动配置设备参数
 * Set transmitter name and automatically configure device parameters
 * param name 发射器名称 Transmitter name
 */
- (void)setTransmitterName:(NSString *)name;

- (NSString *)toString;

@end

NS_ASSUME_NONNULL_END

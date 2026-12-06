//
//  CGMAlgo.h
//  CGMAlgo
//
//  Created by yuwell on 2024/11/5.
//

#import <Foundation/Foundation.h>
#import "AlgorithmTools.h"
#import "TransmitterSetupInformation.h"

/**
 * Analysis bytes from transmitter when BleBluetooth scan
 */
@interface Verify : NSObject

// transmitter name CT4: SNXXXXX
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *category;
// transmitter(ble Device) status isBinding
@property (nonatomic, assign) BOOL isBound;
@property (nonatomic, assign) NSInteger type;

- (NSString *)toString;

@end

/**
 * Analysis bytes from transmitter when command (response pullGlucose) or push from transmitter
 */
@interface Glucose : NSObject

@property (nonatomic, assign) int glucoseId;
@property (nonatomic, assign) int year;
@property (nonatomic, assign) int month;
@property (nonatomic, assign) int day;
@property (nonatomic, assign) int hour;
@property (nonatomic, assign) int minute;
@property (nonatomic, assign) float iw;
@property (nonatomic, assign) float ib;
@property (nonatomic, assign) float T;
/**
 * 空白电极电压
 */
@property (nonatomic, assign) int BEVoltage;
/**
 * 工作电极电压
 */
@property (nonatomic, assign) int WEVoltage;
/**
 * 参比电极电压
 */
@property (nonatomic, assign) int REVoltage;
/**
 * 对电极电压
 */
@property (nonatomic, assign) int CEVoltage;
/**
 * 电池电压
 */
@property (nonatomic, assign) int bVoltage;

- (NSString *)toString;

@end



@interface TransmitterReset : NSObject

@property (nonatomic, assign) BOOL isBind;
@property (nonatomic, assign) UnbindType unbindType;
@property (nonatomic, assign) Byte transmitterTips;
@property (nonatomic, assign) int lengthResponse;

- (id)initWithParameterData:(NSData *)data;

- (BOOL)getIsBind;

- (UnbindType)getUnbindType;

- (Byte)getTransmitterTips;

- (int)getLengthResponse;

- (NSString *)toString;

@end


@interface ProtocalTools : NSObject

+ (BOOL)commonCT5DeviceType:(NSString *)deviceType;
/**
 * 解析搜索发射器时蓝牙广播的二进制数据
 * Parse the Bluetooth broadcast binary sent by the transmitter when searching
 *
 * @param data 蓝牙扫描时发射器广播的二进制字节 When Bluetooth is scanning, the transmitter broadcasts the binary bytes
 * @return 验证结果对象 {@link Verify}
 */
+ (Verify *)verify:(NSDictionary *)data;

/**
  * 设置日期请求 Set date request
  *
  * @return 发送给发射器的字节，Android本地时间 Send to transmitter bytes, Android local time
  */
+ (NSData *)setDate_request;
/**
  * 设置日期响应 Set date response
  *
  * @param data 发射器响应的字节数据 response bytes from transmitter
  * @return 如果为true则表示成功 if true is success
  */
+ (BOOL)setDate_response:(NSData *)data;

/**
  * 检查请求 Check request
  *
  * @return 字节数据：发送给发射器的字节 bytes: send to transmitter bytes
  */
+ (NSData *)check_request;
/**
 * 检查响应 Check response
 *
 * @param data     发射器响应的字节数据 response bytes from transmitter
 * @param iw_limit 有效信号阈值，推荐3.0 Threshold of valid signal, 3.0 is recommended
 * @return SUCCESS或CHECK_FAIL_POWER或CHECK_FAIL_IW或 FAIL SUCCESS or CHECK_FAIL_POWER or CHECK_FAIL_IW or FAIL
 */
+ (HW_CHECK_RET)check_response:(NSData *)data andIwLimit:(float)iw_limit;

/**
 * request->Get the key
 * support CT5
 *
 * @return bytes : g sequence,β sequence
 */
+ (NSData *)setID_request:(NSArray<NSNumber*> *)randomA
               andRandomB:(NSArray<NSNumber*> *)randomB;
/**
 * response->Set an identity ID
 * support CT5
 *
 * @param data receive from transmitter
 * @return Get the key
 */
+ (NSInteger)setID_response:(NSData *)data
                 andRandomA:(NSArray<NSNumber*> *)randomA;

/**
 * request-Query the SSN number, and the KR value is in it
 *
 * @return byte
 */
+ (NSData *)querySSN_request;
/**
 * response-Query the SSN number, and the KR value is in it
 *
 * @param data receive from transmitter
 * @return KRDecodeData
 */
+ (NSString *)querySSN_response:(NSData *)data
                      secretKey:(NSInteger)secretKey;

/**
 * request->Set parameters such as K and R
 * support CT5
 *
 * @param K      K0 sensitivity
 * @param R      R background
 * @param secretKey Data reporting interval (minute)
 * andID     4-digit ID
 * @return bytes : Request command bytes
 */
+ (NSData *)setParameters_request:(float)K
                             andR:(float)R
                        secretKey:(NSInteger)secretKey
                            andID:(NSString *)ID;
/**
 * response->Set parameters such as K and R
 * support CT5
 *
 * @return {@link TransmitterSetupInformation}
 */
+ (TransmitterSetupInformation *)setParameters_response:(NSData *)data
                                              secretKey:(NSInteger)secretKey;

/**
 * init request
 *
 * @return send to transmitter bytes
 */
+ (NSData *)init_request;
/**
 * init response
 *
 * @param data response bytes from transmitter
 * @return if true is success
 */
+ (BOOL)init_response:(NSData *)data;

/**
 * low power request
 *
 * @return send to transmitter bytes
 */
+ (NSData *)lowPower_request;
/**
 * low power response
 *
 * @param data response bytes from transmitter
 * @return if true is success
 */
+ (BOOL)lowPower_response:(NSData *)data;

/**
 * request->verify identity ID
 *
 * @param randomB identity ID
 * @return bytes : Request command bytes
 */
+ (NSData *)checkID_request:(NSArray<NSNumber*> *)randomB;
/**
 * response->Set an identity ID
 * support CT5
 *
 * @param data receive from transmitter
 * @return whether the 4-digit identity ID authentication is successful
 */
+ (BOOL)checkID_response:(NSData *)data;

/**
 * reset request
 *
 * @return send to transmitter bytes
 */
+ (NSData *)reset_request;
/**
 * reset response
 *
 * @param data response bytes from transmitter
 * @return If true, the transmitter is reset and the transmitter has been disabled.
 */
+ (TransmitterReset *)reset_response:(NSData *)data;

/**
 * Get historical data information from the transmitter
 *
 * @param glucoseId The starting data glucoseId in the historical data
 * @param number    How much historical data do you want to get at one time? The maximum data size is 40, based on the device mtu
 * @return send to transmitter bytes
 */
+ (NSData *)pullGlucose_series_request:(NSInteger)glucoseId
                             andNumber:(NSInteger)number;
/**
 * 应答->信号获取命令，单条0x35不包含电压数据
 * Response to signal acquisition command, single 0x35 without voltage data
 *
 * @param data   发射器在收到请求后返回的二进制应答 或者 每3分钟发射器主动上传的信号
 *               Binary response returned by the transmitter after receiving the request
 *               or signal actively uploaded by the transmitter every 3 minutes
 * @param secretKey  生成密钥值{密钥：对应setID_response密钥返回值}
 *                   Generated secret key {key: corresponds to setID_response key return value}
 * @return {@linkplain CurrentGlucose}
 */
+ (Glucose *)getCurrentGlucoseCT5:(NSData *)data secretKey:(NSInteger)secretKey;
/**
 * 应答->信号获取命令，单条 0x35 包含电压数据
 * Response to signal acquisition command, single 0x35 with voltage data
 * 支持 CT5
 * Supports CT5
 *
 * @param data   发射器在收到请求后返回的二进制应答 或者 每3分钟发射器主动上传的信号
 *               Binary response returned by the transmitter after receiving the request
 *               or signal actively uploaded by the transmitter every 3 minutes
 * @param secretKey  生成密钥值{密钥：对应setID_response密钥返回值}
 *                 Generated secret key {key: corresponds to setID_response key return value}
 * @return {@linkplain CurrentGlucose}
 */
+ (Glucose *)getCurrentGlucoseCT5ByVoltage:(NSData *)data secretKey:(NSInteger)secretKey;
/**
 * 应答->信号获取命令，多条，包含浓度等信息
 * Response to signal acquisition command, multiple entries, including glucose concentration and other information
 * 支持 CT5(正式使用)，多条0x37不包含电压数据 Supports CT5 (official use), multiple 0x37 without voltage data
 * @param data   发射器在收到请求后返回的二进制应答
 *             Binary response returned by the transmitter after receiving the request
 * @param secretKey  生成密钥值{密钥：对应setID_response密钥返回值}
 *                  Generated secret key {key: corresponds to setID_response key return value}
 * @return {@link List<CurrentGlucose>}
 */
+ (NSArray<Glucose*> *)getCurrentGlucose_series_CT5:(NSData *)data secretKey:(NSInteger)secretKey;
/**
 * 应答->信号获取命令，多条，包含浓度、解析电压等信息
 * Response to signal acquisition command, multiple entries, including glucose concentration, voltage parsing and other information
 * 支持 CT5(正式使用) 多条0x37包含电压数据
 * Supports CT5 (official use), multiple 0x37 with voltage data
 *
 * @param data   发射器在收到请求后返回的二进制应答
 *               Binary response returned by the transmitter after receiving the request
 * @param secretKey  生成密钥值{密钥：对应setID_response密钥返回值}
 *                  Generated secret key {key: corresponds to setID_response key return value}
 * @return {@link List<CurrentGlucose>}
 */
+ (NSArray<Glucose*> *)getCurrentGlucose_series_CT5ByVoltage:(NSData *)data secretKey:(NSInteger)secretKey;

/**
 * request->unbind command
 * support CT5
 *
 * authId: Authentication array
 * @return bytes : Request command bytes
 */
+ (NSData *)unBind_request:(NSString *)authId;
/**
 * unbind response
 *
 * @param data response bytes from transmitter
 * @return true : if true, unbind success
 */
+ (BOOL)unBind_response:(NSData *)data;

/**
 * request->Get the transmitter number
 * support CT5
 *
 * @return bytes
 */
+ (NSData *)getDeviceName_request;
/**
 * response->Get the transmitter number
 * support CT5
 *
 * @param data receive from transmitter
 * @return the transmitter number
 */
+ (NSString *)getDeviceName_response:(NSData *)data;

/**
 * request->Obtain the date and version number information within the pair
 *
 * @return bytes : Request command bytes
 */
+ (NSData *)transmitterVersion_request;
/**
 * response->Obtain the date and version number information within the pair
 *
 * @param data receive from transmitter
 * @return {@link TransmitterVersion}
 */
+ (TransmitterVersion *)transmitterVersion_response:(NSData *)data;

/**
 * 请求-> 收到推送数据，主机响应发射器，无返回 Received push data, host responds to transmitter, no return value
 * Supports CT5 支持 CT5
 * @return 返回字节 Return bytes
 */
+ (NSData *)push_response_notification;

@end

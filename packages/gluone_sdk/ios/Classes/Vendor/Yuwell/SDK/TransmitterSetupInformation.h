//
//  TransmitterSetupInformation.h
//  CGMAlgo
//
//  Created by yuwell on 2024/11/5.
//

#import <Foundation/Foundation.h>
#import "CGMCommonDefine.h"

NS_ASSUME_NONNULL_BEGIN

@interface TransmitterSetupInformation : NSObject

@property (nonatomic, assign) BOOL result;

@property (nonatomic, assign) float K;

@property (nonatomic, assign) float R;

@property (nonatomic, assign) int intervalT;

@property (nonatomic, assign) int cycle;

@property (nonatomic, assign) Byte switchMagneticState;

@property (nonatomic, assign) UserType diabeticType;

- (NSString *)toString;

@end



/// 发射器的时间
@interface TransmitterDate : NSObject

@property (nonatomic, assign) int year;

@property (nonatomic, assign) int month;

@property (nonatomic, assign) int day;

@property (nonatomic, assign) int hour;

@property (nonatomic, assign) int minute;

@property (nonatomic, assign) int second;

- (NSString *)toString;

@end


@interface TransmitterVersion : NSObject
/**
 *  版本协议头
 */
@property (nonatomic, assign) Byte versionTop;
/**
* 具体的版本
*/
@property (nonatomic, assign) int year;
@property (nonatomic, assign) int month;
@property (nonatomic, assign) int day;
//具体的版本
@property (nonatomic, copy) NSString *version;
//算法的版本
@property (nonatomic, copy) NSString *algorithmVersion;
//协议版本
@property (nonatomic, copy) NSString *protocolCode;

- (id)initWithParameterData:(NSData *)data;
- (NSString *)toString;

@end

NS_ASSUME_NONNULL_END

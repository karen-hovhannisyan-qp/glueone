//
//  KRDecodeData.h
//  CGMAlgo
//
//  Created by yuwell on 2024/11/5.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface KRDecodeData : NSObject

/**Market Code*/
@property (nonatomic, copy) NSString *marketNo;
/**Lifetime Code*/
@property (nonatomic, assign) int lifeTime;
/**Electrode Type*/
@property (nonatomic, copy) NSString *electrodeType;
/**Year of production*/
@property (nonatomic, assign) int year;
/**serial number*/
@property (nonatomic, copy) NSString *serialNo;
/**Cell sequence number*/
@property (nonatomic, assign) int unitOrder;
/**Sensor No.*/
@property (nonatomic, copy) NSString *sensorNo;
/**Check digit*/
@property (nonatomic, assign) int calibration;
/**Sensitivity for algorithm*/
@property (nonatomic, assign) float k;
/**Intercept for algorithm*/
@property (nonatomic, assign) float r;
/**Electrode process code*/
@property (nonatomic, copy) NSString *electrodeTecNo;
/**Enzyme process code*/
@property (nonatomic, copy) NSString *enzymeTecNo;
/**Membrane process code*/
@property (nonatomic, copy) NSString *membraneTecNo;

- (NSString *)toString;

@end

NS_ASSUME_NONNULL_END

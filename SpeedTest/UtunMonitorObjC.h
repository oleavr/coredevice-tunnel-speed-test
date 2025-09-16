#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^UtunChangeHandler)(void);

@interface UtunMonitorObjC : NSObject
- (instancetype)initWithHandler:(UtunChangeHandler)handler;
- (void)start;
- (void)stop;
@end

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>

void LumigramRegisterCore(void);

@interface LumigramCoreRegistration : NSObject
@end

@implementation LumigramCoreRegistration

+ (void)load {
    LumigramRegisterCore();
}

@end

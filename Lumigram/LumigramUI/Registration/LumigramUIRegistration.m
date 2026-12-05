#import <Foundation/Foundation.h>

void LumigramRegisterUI(void);

@interface LumigramUIRegistration : NSObject
@end

@implementation LumigramUIRegistration

+ (void)load {
    LumigramRegisterUI();
}

@end

#import <Foundation/Foundation.h>
#import "Aether.h"
@class KeyStore;
@interface Transport : NSObject <NSURLSessionDataDelegate>
- (instancetype)initWithApp:(ACApp)app keys:(KeyStore *)keys;
- (void)post:(NSData *)body;
- (void)stop;
- (void)watch:(uint64_t)chat response:(NSString *)responseID;
- (void)cancelJob:(uint64_t)chat;
@end

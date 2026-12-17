#import <Foundation/Foundation.h>
#import "Aether.h"
@class KeyStore, Transport;

@interface ACMCP : NSObject
@property(nonatomic,strong) KeyStore *keys;
@property(nonatomic,strong) Transport *transport;
@property(nonatomic,copy) NSString *note;
- (int)serve:(ACApp)app;
- (BOOL)record:(uint64_t)chat bytes:(const void *)bytes length:(uint64_t)count;
@end
extern ACMCP *ACBridge;

#import <Foundation/Foundation.h>
#import "Aether.h"
@class KeyStore, ACResources, ACPermission, NSWindow;
@interface Transport : NSObject <NSURLSessionDataDelegate>
- (instancetype)initWithApp:(ACApp)app keys:(KeyStore *)keys;
- (void)post:(NSData *)body chat:(uint64_t)chat resources:(ACResources *)resources continuation:(NSDictionary *)continuation;
- (NSData *)compact:(NSData *)frame;
- (ACPermission *)permissionFor:(uint64_t)chat;
- (void)forget:(uint64_t)chat;
- (void)saveFile:(NSDictionary *)file window:(NSWindow *)window;
- (void)clearPermissions;
- (void)stop;
- (NSString *)localActivityFor:(uint64_t)chat;
- (void)revokeLocal:(uint64_t)chat;
- (NSDictionary *)checkpointFor:(uint64_t)chat;
- (void)decide:(NSString *)choice chat:(uint64_t)chat ticket:(NSString *)ticket;
- (void)watch:(uint64_t)chat response:(NSString *)responseID;
- (void)cancelJob:(uint64_t)chat;
@end

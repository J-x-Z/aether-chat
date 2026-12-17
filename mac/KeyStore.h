#import <Cocoa/Cocoa.h>

@interface KeyStore : NSObject
@property(nonatomic, readonly) NSInteger mode;
+ (void)disablePromptsForCommandLine;
@property(nonatomic, readonly) BOOL readFailed;
- (void)editInWindow:(NSWindow *)window onChange:(void (^)(NSString *))changed;
- (void)authorize:(NSMutableURLRequest *)request;
@end

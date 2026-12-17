#pragma once
#import <Foundation/Foundation.h>
@class KeyStore, NSWindow;

// Grants are issued by a native sheet. They never cross the WebKit bridge,
// enter the history file, or become available to the stdio MCP server.
@interface ACMacGrant : NSObject
@property(nonatomic,readonly) NSURL *directory;
@property(atomic,readonly,getter=isActive) BOOL active;
- (instancetype)initWithDirectory:(NSURL *)directory;
- (void)revoke;
@end

@interface ACMacExecutor : NSObject
- (instancetype)initWithGrant:(ACMacGrant *)grant keys:(KeyStore *)keys;
- (void)execute:(NSString *)command timeout:(NSInteger)milliseconds limit:(NSUInteger)limit
           done:(void (^)(NSDictionary *result))done;
- (void)stop;
@end

NSString *ACRedactLocal(NSString *text, KeyStore *keys);
NSString *ACCommandPreview(NSString *text, KeyStore *keys);

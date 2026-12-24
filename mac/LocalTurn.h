#pragma once
#import <Foundation/Foundation.h>
@class ACMacGrant, KeyStore, ACOutput;

// An in-memory conversation with the Responses API. Only this turn can
// execute shell_call items. Ordinary streaming and stored jobs never do.
typedef void (^ACLocalProgress)(NSString *activity,NSDictionary *partial,NSHTTPURLResponse *headers);
typedef void (^ACLocalCompletion)(int32_t status,NSData *cleaned);
@interface ACLocalTurn : NSObject
@property(nonatomic,readonly) uint64_t chat;
@property(nonatomic,readonly) NSString *activity;
@property(nonatomic,readonly) NSDictionary *checkpoint;
@property(nonatomic) NSUInteger budgetCents;
- (void)decide:(NSString *)choice ticket:(NSString *)ticket;
- (instancetype)initWithChat:(uint64_t)chat grant:(ACMacGrant *)grant keys:(KeyStore *)keys
                     session:(NSURLSession *)session output:(ACOutput *)output;
- (void)start:(NSDictionary *)body progress:(ACLocalProgress)progress done:(ACLocalCompletion)done;
- (void)stop;
@end

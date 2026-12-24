#pragma once
#import <Cocoa/Cocoa.h>
#import "MacShell.h"
@class KeyStore;

// Only native file panels can produce an ACFile. A WebKit message may refer
// to an existing selection by its opaque token, never by a filesystem path.
@interface ACFile : NSObject
@property(nonatomic,copy) NSURL *url;
@property(nonatomic,copy) NSString *kind, *token, *fileID, *mime;
@property(nonatomic,strong) NSDate *modified, *uploaded;
@property(nonatomic) unsigned long long length, inode;
+ (instancetype)select:(NSURL *)url kind:(NSString *)kind;
@end

@interface ACResources : NSObject
@property(nonatomic,strong) NSMutableArray<ACFile *> *files;
@property(nonatomic,copy) NSString *vectorID, *indexID, *indexFingerprint;
@property(nonatomic,copy) NSString *endpoint, *accessToken;
@property(nonatomic) BOOL deferred;
@property(nonatomic) NSUInteger budgetCents;
@property(nonatomic,strong) ACMacGrant *local;
- (BOOL)hasResources;
- (NSDictionary *)summary;
- (NSString *)validateMask:(NSUInteger)mask;
@end
@interface ACResources (Panels)
- (void)configure:(NSString *)kind inWindow:(NSWindow *)window changed:(void (^)(NSString *message))done;
@end

BOOL ACIdentifier(id value, NSString *prefix);
BOOL ACServerAddress(NSString *address);
NSString *ACRejectionCode(NSString *parameter, NSArray *toolNames);
NSString *ACText(id value);
NSArray *ACList(id value);
NSDictionary *ACDict(id value);
NSData *ACJSON(id value);
id ACDecode(NSData *bytes);
NSMutableURLRequest *ACRequest(KeyStore *keys, NSString *path, NSString *method);
typedef void (^ACPrepared)(NSDictionary *body,NSString *error);
@interface ACPreparation : NSObject
- (instancetype)initWithResources:(ACResources *)resources session:(NSURLSession *)session keys:(KeyStore *)keys;
- (void)prepare:(NSDictionary *)payload completion:(ACPrepared)completion;
- (void)cancel;
@end

// Native-only continuation. The output card contains just a random ticket,
// so neither the viewer nor the conversation JSON receives authorization data.
@interface ACPermission : NSObject
@property(nonatomic,copy) NSString *ticket, *responseID;
@property(nonatomic,copy) NSDictionary *request;
@property(nonatomic,copy) NSArray *calls, *pendingResults, *questions;
@property(nonatomic,copy) NSString *callID;
- (NSDictionary *)reply:(NSArray *)answers;
- (void)decideInWindow:(NSWindow *)window completion:(void (^)(NSDictionary *payload,NSString *label))done;
@end

NSArray *ACActivityCards(NSDictionary *response);
@interface ACOutput : NSObject
@property(nonatomic,copy) NSDictionary *request;
@property(nonatomic,strong) ACPermission *permission;
@property(nonatomic) uint64_t chat;
- (NSData *)clean:(NSData *)response;
@end

void ACRemoveArtifacts(uint64_t chat);
void ACPresentArtifact(NSString *uuid,uint64_t chat,NSWindow *window,void(^emit)(NSDictionary *),BOOL save);
void ACSaveContainerFile(NSDictionary *file,NSWindow *window,NSURLSession *session,KeyStore *keys);
NSURL *ACPublicLink(NSString *url);

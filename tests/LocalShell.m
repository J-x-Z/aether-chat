// Run real zsh and a tiny AetherLang build in the disposable test directory.
// The Responses API, key storage and history are entirely offline fixtures.
#import "Tools.h"
#import "KeyStore.h"
#import "LocalTurn.h"
#include <assert.h>
#include <stdlib.h>
void mac_note(const char *s) {}
// Stub only the policy boundary. Offline.m runs the actual AetherLang policy.
uint64_t ac_price(uint64_t input,uint64_t cached,uint64_t output) {return (input-cached)*80+cached*4+output*400;}
int32_t ac_pause(uint64_t cost,uint64_t rounds,uint64_t commands,uint64_t cents) {return cost>=cents*100000 || rounds>=10 || commands>=16;}
@implementation KeyStore
+ (void)disablePromptsForCommandLine {}
- (BOOL)readFailed {return NO;}
- (NSInteger)mode {return 2;}
- (void)authorize:(NSMutableURLRequest *)r {assert([r.URL.host isEqual:@"api.openai.com"]);}
- (NSString *)redactCredential:(NSString *)text {
    return [text stringByReplacingOccurrencesOfString:@"sensitive_fixture" withString:@"[已隐藏]"];
}
- (void)editInWindow:(NSWindow *)w onChange:(void (^)(NSString *))f {abort();}
@end

static void pump(double seconds) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow>0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
}
static NSDictionary *execute(ACMacExecutor *actor,NSString *cmd,NSInteger timeout,NSUInteger limit) {
    __block NSDictionary *answer=nil;
    [actor execute:cmd timeout:timeout limit:limit done:^(NSDictionary *result){answer=result;}];
    for (int i=0;i<600&&!answer;i++) pump(.02);
    assert(answer);return answer;
}
static NSDictionary *shellItem(NSString *cid,NSArray *cmds) {
    return @{@"type":@"shell_call",@"call_id":cid,@"status":@"completed",@"environment":NSNull.null,
        @"action":@{@"commands":cmds,@"timeout_ms":NSNull.null,@"max_output_length":@2048}};
}
static NSUInteger requests;
static NSString *scenario;
@interface LocalAPI : NSURLProtocol @end
@implementation LocalAPI
+ (BOOL)canInitWithRequest:(NSURLRequest *)r {return YES;}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r {return r;}
- (void)stopLoading {}
- (void)startLoading {
    requests++;
    NSMutableDictionary *out=[@{@"id":@"resp_first",@"status":@"completed",@"usage":@{@"input_tokens":@9,@"output_tokens":@2,
        @"total_tokens":@11,@"input_tokens_details":@{@"cached_tokens":@3},@"output_tokens_details":@{@"reasoning_tokens":@1}}} mutableCopy];
    if ([scenario isEqual:@"sixtyfive"]) {
        if (requests==1) {
            NSMutableArray *batch=[NSMutableArray new];
            for (int n=0;n<65;n++) [batch addObject:@"printf x >> counts"];
            out[@"output"]=@[shellItem(@"call_many",batch)];
        } else {
            assert(requests==2);
            out[@"id"]=@"resp_last";
            out[@"output"]=@[@{@"type":@"message",@"content":@[@{@"type":@"output_text",@"text":@"all done"}]}];
        }
    } else if ([scenario isEqual:@"budget"]) {
        assert(requests==1);
        out[@"usage"]=@{@"input_tokens":@69000,@"output_tokens":@100};
        out[@"output"]=@[shellItem(@"call_expensive",@[@"printf test"])];
    } else if ([scenario isEqual:@"duplicate"]) {
        NSDictionary *item=shellItem(@"call_same",@[@"touch forbidden"]);
        out[@"output"]=@[item,item];
    } else if ([scenario isEqual:@"remote"]) {
        NSMutableDictionary *item=[shellItem(@"call_remote",@[@"touch forbidden"]) mutableCopy];
        item[@"environment"]=@{@"type":@"container_reference"};
        out[@"output"]=@[item];
    } else if ([scenario isEqual:@"mixed"]) {
        out[@"output"]=@[shellItem(@"call_pair",@[@"printf paired"]),
            @{@"type":@"mcp_approval_request",@"id":@"mcpr_item",@"name":@"review",@"arguments":@"{}"}];
    } else if (requests==1) {
        assert([self.request.HTTPMethod isEqual:@"POST"]);
        out[@"status"]=@"queued";
        out[@"output"]=@[shellItem(@"call_early",@[@"touch forbidden"])];
    } else if (requests==2) {
        assert([self.request.HTTPMethod isEqual:@"GET"] && [self.request.URL.path hasSuffix:@"/resp_first"]);
        out[@"output"]=@[@{@"type":@"web_search_call",@"status":@"completed"},
            shellItem(@"call_1",@[@"printf trace > marker",@"cat marker; printf sensitive_fixture >&2; exit 3"])];
    } else {
        assert(requests==3 && [self.request.HTTPMethod isEqual:@"POST"]);
        NSData *data=self.request.HTTPBody;
        if (!data) {
            NSInputStream *s=self.request.HTTPBodyStream;
            NSMutableData *buf=[NSMutableData new];[s open];
            uint8_t b[4096];NSInteger n=0;
            while ((n=[s read:b maxLength:sizeof b])>0) [buf appendBytes:b length:n];
            [s close];data=buf;
        }
        NSDictionary *body=ACDecode(data);
        assert([body[@"previous_response_id"] isEqual:@"resp_first"] && [body[@"input"] count]==1);
        NSDictionary *item=body[@"input"][0];
        assert([item[@"type"] isEqual:@"shell_call_output"] && [item[@"call_id"] isEqual:@"call_1"]);
        assert([item[@"max_output_length"] isEqual:@2048] && [item[@"output"] count]==2);
        NSDictionary *res=item[@"output"][1];
        assert([res[@"stdout"] isEqual:@"trace"] && [res[@"stderr"] isEqual:@"[已隐藏]"]);
        assert([res[@"outcome"][@"exit_code"] isEqual:@3]);
        out[@"id"]=@"resp_next";
        out[@"output"]=@[@{@"type":@"message",@"content":@[@{@"type":@"output_text",@"text":@"touch forbidden"}]}];
    }
    NSHTTPURLResponse *r=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1"
        headerFields:@{@"Content-Type":@"application/json"}];
    [self.client URLProtocol:self didReceiveResponse:r cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:ACJSON(out)];
    [self.client URLProtocolDidFinishLoading:self];
}
@end
int main(void) {
    @autoreleasepool {
        NSString *folder=NSProcessInfo.processInfo.environment[@"AC_TEST_FOLDER"];
        assert(folder.length);
        NSURL *scratch=[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"scratch space"] isDirectory:YES];
        NSFileManager *fm=NSFileManager.defaultManager;
        assert([fm createDirectoryAtURL:scratch withIntermediateDirectories:NO attributes:nil error:nil]);
        ACMacGrant *grant=[[ACMacGrant alloc] initWithDirectory:scratch];
        assert(grant.active);
        KeyStore *keys=[KeyStore new];
        ACMacExecutor *actor=[[ACMacExecutor alloc] initWithGrant:grant keys:keys];
        setenv("AC_PRIVATE_TEST","should_stay_private",1);
        NSDictionary *r=execute(actor,@"test -z \"$AC_PRIVATE_TEST\" && printf '%s' \"$PWD\"; printf error >&2",2000,2048);
        assert([r[@"stdout"] hasSuffix:@"/scratch space"] && [r[@"stderr"] isEqual:@"error"]);
        r=execute(actor,@"aethc -V && printf 'fn main() -> i32 { 42 }\\n' > main.aeth && aethc build main.aeth -o sample && ./sample",9000,4096);
        assert([r[@"outcome"][@"exit_code"] isEqual:@42]);
        r=execute(actor,@"yes x | head -c 200000; printf tail >&2",4000,96);
        assert([r[@"stdout"] length]+[r[@"stderr"] length]<=96 && [r[@"stderr"] isEqual:@"tail"]);
        assert(![ACRedactLocal(@"password = test_value",keys) containsString:@"test_value"]);
        r=execute(actor,@"sleep .6; touch forbidden",50,256);
        assert([r[@"outcome"][@"type"] isEqual:@"timeout"]);
        [actor execute:@"(sleep .6; touch forbidden) & wait" timeout:4000 limit:80 done:^(NSDictionary *v){abort();}];
        pump(.1);[actor stop];
        puts("PASS  Actual AetherLang build, cwd, exit status, stripped environment, output cap, timeout and stop");
        NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.protocolClasses=@[LocalAPI.class];
        NSURLSession *session=[NSURLSession sessionWithConfiguration:config delegate:nil delegateQueue:NSOperationQueue.mainQueue];
        NSDictionary *body=@{@"model":@"gpt-6.3-astra",@"store":@YES,@"background":@YES,
            @"tools":@[@{@"type":@"shell",@"environment":@{@"type":@"local"}}],@"input":@"fixture"};
        for (NSString *test in @[@"normal",@"duplicate",@"remote",@"mixed",@"budget",@"sixtyfive",@"revoked"]) {
            scenario=test;requests=0;
            ACOutput *output=[ACOutput new];output.chat=42;
            if ([test isEqual:@"mixed"]) output.request=body;
            if ([test isEqual:@"revoked"]) [grant revoke];
            ACLocalTurn *turn=[[ACLocalTurn alloc] initWithChat:42 grant:grant keys:keys session:session output:output];
            __block int32_t status=0;
            __block NSDictionary *reply;
            [turn start:body progress:^(NSString *text,NSDictionary *partial,NSHTTPURLResponse *headers){}
                done:^(int32_t code,NSData *result){status=code;reply=ACDecode(result);}];
            int checks=0;
            for (int i=0;i<650 && !status;i++) {
                pump(.02);
                if (turn.checkpoint) {
                    NSString *ticket=turn.checkpoint[@"ticket"];checks++;
                    [turn decide:@"continue" ticket:@"stale"];assert(turn.checkpoint);
                    [turn decide:[test isEqual:@"budget"]?@"finish":@"continue" ticket:ticket];
                    [turn decide:@"continue" ticket:ticket];
                }
            }
            if ([test isEqual:@"normal"]) {
                assert(requests==3 && status==200 && [reply[@"usage"][@"total_tokens"] isEqual:@22]);
                assert([reply[@"usage"][@"input_tokens_details"][@"cached_tokens"] isEqual:@6]);
                assert([reply[@"ac_details"] containsString:@"本机 Shell"] && [reply[@"ac_details"] containsString:@"联网搜索"]);
                assert(![reply[@"ac_details"] containsString:@"sensitive_fixture"] && ![reply[@"ac_details"] containsString:@"托管 Shell"]);
            } else if ([test isEqual:@"budget"]) {
                assert(status==200 && checks==1 && requests==1 && [reply[@"ac_summary"] containsString:@"收尾"]);
            } else if ([test isEqual:@"sixtyfive"]) {
                assert(status==200 && checks==4 && requests==2 && [reply[@"output"][0][@"content"][0][@"text"] isEqual:@"all done"]);
                assert([NSData dataWithContentsOfURL:[scratch URLByAppendingPathComponent:@"counts"]].length==65);
                puts("PASS  65 real commands, four checkpoints, no replay or double-spend, local close without another POST");
            } else if ([test isEqual:@"mixed"]) {
                assert(requests==1 && status==200 && [output.permission.pendingResults[0][@"output"][0][@"stdout"] isEqual:@"paired"]);
            } else {
                assert(status==-6 && requests==(grant.active?1:0));
            }
        }
        assert(![fm fileExistsAtPath:[scratch URLByAppendingPathComponent:@"forbidden"].path]);
        [session invalidateAndCancel];
        puts("PASS  Offline local Responses loop, ordered results, totals, mixed approval, duplicate and revoked call isolation");
    }
    return 0;
}

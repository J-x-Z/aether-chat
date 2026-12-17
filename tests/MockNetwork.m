// This host is linked only into the disposable --test executable. There is
// no credential access and the protocol intercepts every Responses request.
#import "KeyStore.h"
#import <Foundation/Foundation.h>
#import <assert.h>
#import "Aether.h"
#import "MCP.h"
@implementation KeyStore
+ (void)disablePromptsForCommandLine {}
- (NSInteger)mode {return 2;}
- (BOOL)readFailed {return NO;}
- (void)authorize:(NSMutableURLRequest *)request { }
- (void)editInWindow:(NSWindow *)window onChange:(void (^)(NSString *))changed {abort();}
@end
@interface OfflineResponse : NSURLProtocol @end
@implementation OfflineResponse
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {return YES;}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {return request;}
- (void)stopLoading {}
- (void)startLoading {
    assert([self.request.URL.host isEqual:@"api.openai.com"]);
    BOOL post=[self.request.URL.path isEqual:@"/v1/responses"];
    NSString *status=@"completed", *rid=@"resp_test";
    BOOL sse=NO;
    if (post) {
        assert([self.request.HTTPMethod isEqual:@"POST"]);
        NSData *bytes=self.request.HTTPBody;
        if (!bytes && self.request.HTTPBodyStream) {
            NSInputStream *stream=self.request.HTTPBodyStream;
            [stream open]; NSMutableData *buf=[NSMutableData new]; uint8_t b[2048];
            while (YES) {
                NSInteger n=[stream read:b maxLength:sizeof(b)];
                if (n<=0) break; [buf appendBytes:b length:n];
            }
            [stream close]; bytes=buf;
        }
        NSDictionary *p=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
        assert([p[@"model"] isEqual:@"gpt-6.3-astra"] && [p[@"input"] count]==1);
        assert([p[@"instructions"] hasPrefix:@(ac_guidance())]);
        if ([p[@"background"] boolValue]) {
            assert([p[@"store"] boolValue] && [p[@"tools"][0][@"type"] isEqual:@"clock"]);
            assert([p[@"reasoning"][@"experimental"][@"persistent"][@"deadline"] isEqual:@"24h"]);
            status=@"queued";
        } else {
            assert([p[@"stream"] boolValue] && ![p[@"store"] boolValue]);
            sse=YES;
        }
    } else if ([self.request.URL.path isEqual:@"/v1/responses/resp_test/cancel"]) {
        assert([self.request.HTTPMethod isEqual:@"POST"]); status=@"cancelled";
    } else {
        assert([self.request.URL.path isEqual:@"/v1/responses/resp_test"]);
        assert([self.request.HTTPMethod isEqual:@"GET"]);
    }
    NSMutableDictionary *r=[@{@"status":status,@"id":rid} mutableCopy];
    if ([status isEqual:@"completed"]) {
        r[@"output"]=@[@{@"type":@"message",@"phase":@"final_answer",@"content":@[@{@"type":@"output_text",@"text":@"复核通过 ✓"}]}];
        r[@"usage"]=@{@"input_tokens":@1024,@"output_tokens":@41,@"total_tokens":@1065,
                     @"input_tokens_details":@{@"cached_tokens":@512},@"output_tokens_details":@{@"reasoning_tokens":@32}};
    }
    id envelope=sse?@{@"type":@"response.completed",@"response":r}:r;
    NSData *data=[NSJSONSerialization dataWithJSONObject:envelope options:0 error:nil];
    if (sse) {
        NSMutableData *body=[NSMutableData new];
        [body appendData:[@"data: " dataUsingEncoding:NSUTF8StringEncoding]];
        [body appendData:data]; [body appendBytes:"\r\n\r\n" length:4]; data=body;
    }
    NSHTTPURLResponse *res=[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1"
        headerFields:@{@"Content-Type":sse?@"text/event-stream":@"application/json",
            @"x-ratelimit-remaining-tokens":post?@"935":@"0",@"x-ratelimit-limit-tokens":@"1000",
            @"x-ratelimit-remaining-requests":@"0",@"x-ratelimit-remaining-project-tokens":@"invalid",@"X-Mock-Private":@"private"}];
    [self.client URLProtocol:self didReceiveResponse:res cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:data]; [self.client URLProtocolDidFinishLoading:self];
}
@end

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
- (NSString *)redactCredential:(NSString *)text { return text; }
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
    BOOL sse=NO, withTools=NO;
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
        NSArray *declared=[p[@"tools"] valueForKey:@"type"];
        if ([p[@"input"][0][@"content"] isEqual:@"Offline tools"]) {
            withTools=YES;
            assert([declared containsObject:@"web_search"] && [declared containsObject:@"image_generation"]);
            assert([declared containsObject:@"code_interpreter"]!=[declared containsObject:@"shell"]);
            for (NSDictionary *tool in p[@"tools"]) {
                if ([tool[@"type"] isEqual:@"shell"]) assert([tool[@"environment"][@"type"] isEqual:@"container_auto"]);
                if ([tool[@"type"] isEqual:@"code_interpreter"]) assert([tool[@"container"][@"type"] isEqual:@"auto"]);
            }
        }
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
        if (withTools) r[@"output"]=@[
            @{@"type":@"web_search_call",@"status":@"completed"},
            @{@"type":@"code_interpreter_call",@"status":@"completed",@"code":@"print(17*19)"},
            @{@"type":@"message",@"content":@[@{@"type":@"output_text",@"text":@"已核对，结果为 323。[示例来源](https://example.org/math)",
                @"annotations":@[@{@"type":@"url_citation",@"url":@"https://example.org/math",@"title":@"示例来源"},
                    @{@"type":@"url_citation",@"url":@"javascript:alert(1)",@"title":@"unsafe"},
                    @{@"type":@"container_file_citation",@"container_id":@"cntr_test",@"file_id":@"cfile_test",@"filename":@"table.csv"}]}]}];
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

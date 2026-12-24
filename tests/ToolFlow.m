// Standalone transport fixtures. Never link the real key store or open the network.
#import "Tools.h"
#import "Aether.h"
#import "KeyStore.h"
#include <assert.h>
void mac_note(const char *s) {}
@interface NoCredentials : NSObject
@end
@implementation NoCredentials
- (void)authorize:(NSMutableURLRequest *)req { assert([req.URL.host isEqual:@"api.openai.com"]); }
@end
static unsigned uploads,stores,reads;
static BOOL expireIndex;
@interface Fixtures : NSURLProtocol @end
@implementation Fixtures
+ (BOOL)canInitWithRequest:(NSURLRequest *)req {return YES;}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)req {return req;}
- (void)stopLoading {}
- (void)startLoading {
    NSURLRequest *req=self.request;
    NSString *path=req.URL.path;NSDictionary *reply=nil;
    NSMutableData *buf=[NSMutableData data];
    if (req.HTTPBody) [buf appendData:req.HTTPBody];
    else if (req.HTTPBodyStream) {
        NSInputStream *in=req.HTTPBodyStream; [in open];uint8_t b[4096];
        for (;;) { NSInteger n=[in read:b maxLength:sizeof(b)];if(n<=0)break;[buf appendBytes:b length:n]; }
        [in close];
    }
    if ([path isEqual:@"/v1/files"]) {
        NSString *form=[[NSString alloc] initWithData:buf encoding:NSUTF8StringEncoding];
        assert([form containsString:@"user_data"] && [form containsString:@"expires_after[seconds]"] && [form containsString:@"172800"]);
        assert(![form containsString:@"do-not-share"] && [form containsString:@"example fixture"]);
        reply=@{@"id":[NSString stringWithFormat:@"file-test%u",++uploads]};
    } else if ([path isEqual:@"/v1/vector_stores"]) {
        NSDictionary *p=ACDecode(buf);
        assert([p[@"file_ids"] count]==1 && [p[@"expires_after"][@"days"] integerValue]==1);
        stores++;reply=@{@"id":@"vs_fixture"};
    } else {
        assert([path isEqual:@"/v1/vector_stores/vs_fixture"]);
        reads++;reply=expireIndex?@{@"status":@"expired"}:@{@"file_counts":@{@"completed":@1,@"in_progress":@0,@"failed":@0}};
        expireIndex=NO;
    }
    NSHTTPURLResponse *res=[[NSHTTPURLResponse alloc] initWithURL:req.URL statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Type":@"application/json"}];
    [self.client URLProtocol:self didReceiveResponse:res cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:ACJSON(reply)];[self.client URLProtocolDidFinishLoading:self];
}
@end
static NSDictionary *prepare(ACResources *r, NSURLSession *session) {
    __block NSDictionary *body=nil;
    ACPreparation *prep=[[ACPreparation alloc] initWithResources:r session:session keys:(id)[NoCredentials new]];
    [prep prepare:@{@"input":@[@{@"role":@"user",@"content":@"hello"}],@"stream":@YES,@"store":@NO,
        @"tools":@[@{@"type":@"shell",@"environment":@{@"type":@"container_auto"}}]} completion:^(NSDictionary *made,NSString *err){
        assert(!err);body=made;
    }];
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:6];
    while (!body && deadline.timeIntervalSinceNow>0) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.018]];
    assert(body);return body;
}
int main(void) {
    @autoreleasepool {
        NSString *root=NSProcessInfo.processInfo.environment[@"AC_TEST_FOLDER"];assert(root.length);
        NSURL *dir=[NSURL fileURLWithPath:root isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
        for (NSString *bad in @[@"file:///secret",@"https://fixture@site.example/api",@"http://example.org/",@"https://127.0.0.1/",
            @"https://example.org/mcp?token=not-allowed",@"https://localhost/mcp"]) assert(!ACServerAddress(bad));
        assert(!ACPublicLink(@"javascript:alert(1)") && !ACIdentifier(@"file-../anything",@"file-"));
        NSArray *names=@[@"clock",@"web_search",@"code_interpreter",@"image_generation"];
        assert([ACRejectionCode(@"tools[0]",names) isEqual:@"client_param_persistent"]);
        assert([ACRejectionCode(@"tools[2].container",names) isEqual:@"client_param_code_interpreter"]);
        assert([ACRejectionCode(@"tools[38]",names) isEqual:@"client_tool_failed"]);
        assert([ACRejectionCode(@"input[12].tools.add[0]",names) isEqual:@"client_param_persistent"]);
        assert(!ACRejectionCode(@"input[1].content",names));
        ACResources *r=[ACResources new];
        r.endpoint=@"https://example.org/mcp";r.accessToken=@"dummy";r.vectorID=@"vs_external";
        NSArray *kinds=@[@"search",@"video",@"image",@"data"];
        NSArray *ext=@[@"txt",@"mp4",@"png",@"csv"];
        for(NSUInteger i=0;i<kinds.count;i++) {
            NSURL *url=[dir URLByAppendingPathComponent:[@"do-not-share." stringByAppendingString:ext[i]]];
            [@"example fixture" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil];
            ACFile *f=[ACFile select:url kind:kinds[i]]; assert(f);[r.files addObject:f];
        }
        assert([r validateMask:1] && ![r validateMask:4]);
        assert(![r.summary.description containsString:@"dummy"] && ![r.summary.description containsString:root]);
        NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.protocolClasses=@[Fixtures.class];
        NSURLSession *session=[NSURLSession sessionWithConfiguration:config delegate:nil delegateQueue:NSOperationQueue.mainQueue];
        NSDictionary *p=prepare(r,session);
        assert(uploads==4 && stores==1 && reads==1);
        assert([p[@"store"] boolValue] && !p[@"stream"]);
        NSArray *tools=p[@"tools"], *parts=p[@"input"][0][@"content"];
        NSArray *expected=@[@"shell",@"file_search",@"video_read",@"tool_search",@"mcp"];
        assert([[tools valueForKey:@"type"] isEqual:expected]);
        assert([tools[0][@"environment"][@"file_ids"][0] isEqual:@"file-test4"] && [tools[1][@"vector_store_ids"] count]==2);
        assert([parts[1][@"type"] isEqual:@"input_video_reference"] && [parts[1][@"execution"] isEqual:@"server"] && [parts[2][@"type"] isEqual:@"input_image"]);
        assert([tools.lastObject[@"require_approval"] isEqual:@"always"] && [tools.lastObject[@"defer_loading"] boolValue] && [tools.lastObject[@"authorization"] isEqual:@"dummy"]);
        r.deferred=NO;
        NSDictionary *again=prepare(r,session);
        assert(uploads==4 && stores==1 && reads==2 && [again[@"tools"] count]==4);
        r.files.firstObject.uploaded=[NSDate dateWithTimeIntervalSinceNow:-90000];
        assert(![r validateMask:4]);
        expireIndex=YES;
        NSDictionary *renewed=prepare(r,session);
        assert(uploads==4 && stores==2 && reads==4 && [renewed[@"tools"][1][@"vector_store_ids"] containsObject:@"vs_external"]);
        r.files.firstObject.uploaded=[NSDate dateWithTimeIntervalSinceNow:-172801];
        assert([r validateMask:4]);
        ACOutput *out=[ACOutput new];out.chat=12;out.request=p;
        NSDictionary *approval=@{@"type":@"mcp_approval_request",@"server_label":@"connected_mcp",@"name":@"lookup",@"id":@"mcpr_test",@"arguments":@"private-arguments"};
        NSData *d=[out clean:ACJSON(@{@"id":@"resp_test",@"status":@"completed",@"output":@[approval]})];
        NSString *display=[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        assert(out.permission && [display containsString:@"approval"] && ![display containsString:@"private-arguments"] && ![display containsString:@"dummy"]);
        ACOutput *dialog=[ACOutput new];dialog.request=@{@"store":@YES};
        NSDictionary *ask=@{@"type":@"function_call",@"name":@"request_user_input",@"call_id":@"call_pick",
            @"arguments":@"{\"questions\":[{\"question\":\"Pick a color?\",\"options\":[\"Red\",\"Blue\"]}]}"};
        NSArray *items=@[@{@"type":@"reasoning",@"summary":@[@{@"type":@"summary_text",@"text":@"Visible summary"}],
            @"content":@[@{@"text":@"hidden-content"}],@"encrypted_content":@"opaque-value"},
            @{@"type":@"message",@"phase":@"commentary",@"content":@[@{@"type":@"output_text",@"text":@"Visible progress"}]},ask];
        NSString *result=[[NSString alloc] initWithData:[dialog clean:ACJSON(@{@"id":@"resp_pick",@"status":@"completed",@"output":items})] encoding:NSUTF8StringEncoding];
        assert([result containsString:@"Visible progress"] && [result containsString:@"Visible summary"]);
        assert(![result containsString:@"hidden-content"] && ![result containsString:@"opaque-value"]);
        assert(dialog.permission.questions.count==1 && ![dialog.permission reply:@[]]);
        NSDictionary *routed=[dialog.permission reply:@[@"Blue"]];
        assert([routed[@"previous_response_id"] isEqual:@"resp_pick"] && [routed[@"input"][0][@"call_id"] isEqual:@"call_pick"]);
        assert([routed[@"input"][0][@"type"] isEqual:@"function_call_output"] && [routed[@"input"][0][@"output"] containsString:@"Blue"]);
        puts("PASS  Visible summaries and commentary, no opaque content, validated question and returned selection");
        // One synthetic PNG. It must never enter the JSON persisted for a turn.
        NSString *png=@"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/a3sAAAAASUVORK5CYII=";
        out=[ACOutput new];out.chat=19;
        NSDictionary *generated=ACDecode([out clean:ACJSON(@{@"status":@"completed",@"output":@[
            @{@"type":@"image_generation_call",@"result":png},
            @{@"type":@"video_read_call_output",@"output":@{@"frames":@[@"very-large-frame"]}},
            @{@"type":@"reasoning",@"content":@[@"hidden"]} ]})]);
        assert(![generated.description containsString:@"very-large-frame"] && ![generated.description containsString:@"hidden"] &&
               ![generated.description containsString:@"iVBOR"] && [generated[@"ac_details"] containsString:@"uuid"]);
        NSString *folder=[root stringByAppendingPathComponent:@"Aether Chat/Generated/19"];
        assert([NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil].count==1);
        ACRemoveArtifacts(19);assert(![NSFileManager.defaultManager fileExistsAtPath:folder]);
        [session finishTasksAndInvalidate];
        puts("PASS  Multi-file upload, temporary index, retrieval reuse, video, image, compute, approval isolation, image cleanup");
    }
    return 0;
}

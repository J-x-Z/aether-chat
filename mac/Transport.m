#import "Transport.h"
#import "KeyStore.h"
#import "Tools.h"
#import "LocalTurn.h"

@interface Job : NSObject
@property(nonatomic,copy) NSString *responseID;
@property(nonatomic,strong) ACOutput *output;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic) NSUInteger generation, polls;
@end
@implementation Job @end

@implementation Transport {
    NSMutableDictionary<NSNumber *,Job *> *_jobs;
    ACApp _app;
    KeyStore *_keys;
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    NSInteger _status;
    NSMutableData *_json;
    ACPreparation *_preparation;
    ACOutput *_current;
    ACMacGrant *_grant;
    ACLocalTurn *_localRun;
    NSUInteger _budgetCents;
    BOOL _commentary;
    NSMutableString *_summaryText,*_progressText;
    double _lastUpdate;
    NSMutableDictionary<NSNumber *,ACPermission *> *_permissions;
    BOOL _collectingTools;
    NSArray<NSString *> *_toolNames;
}
- (instancetype)initWithApp:(ACApp)app keys:(KeyStore *)keys {
    if ((self = [super init])) {
        _app = app;
        _jobs = [NSMutableDictionary new];
        _permissions=[NSMutableDictionary new];
        _keys = keys;
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.HTTPShouldSetCookies = NO;
#ifdef AC_OFFLINE_TEST
        config.protocolClasses = @[NSClassFromString(@"OfflineResponse")];
#endif
        config.URLCache = nil;
        config.URLCredentialStorage = nil;
        config.timeoutIntervalForRequest = 300;
        config.timeoutIntervalForResource = 7200;
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:NSOperationQueue.mainQueue];
    }
    return self;
}
- (ACPermission *)permissionFor:(uint64_t)chat { return _permissions[@(chat)]; }
- (void)forget:(uint64_t)chat { [_permissions removeObjectForKey:@(chat)]; }
- (void)clearPermissions {
    [_permissions removeAllObjects]; _current.request=nil;
    for (Job *job in _jobs.allValues) job.output.request=nil;
}
- (void)saveFile:(NSDictionary *)file window:(NSWindow *)window { ACSaveContainerFile(file,window,_session,_keys); }
- (NSData *)clean:(NSData *)data output:(ACOutput *)output {
    NSData *result=[output clean:data];
    NSDictionary *value=ACDict(ACDecode(result));
    if ([@[@"queued",@"in_progress"] containsObject:value[@"status"]?:@""]) {
        NSArray *parts=ACActivityCards(ACDict(ACDecode(data)));
        if (parts.count) [self publishActivity:parts chat:output.chat];
    }
    if (output.permission) {
        _permissions[@(output.chat)]=output.permission;
        output.permission=nil;
    }
    NSString *status=ACText(ACDict(ACDecode(result))[@"status"]);
    if (![@[@"queued",@"in_progress"] containsObject:status]) output.request=nil;
    return result;
}
- (void)publishActivity:(NSArray *)parts chat:(uint64_t)chat {
    NSString *s=[[NSString alloc] initWithData:ACJSON(parts) encoding:NSUTF8StringEncoding];
    NSData *note=ACJSON(@{@"ac_details":s});
    ac_local_progress(_app,chat,note.bytes,note.length);
}
- (NSData *)compact:(NSData *)frame {
    NSDictionary *item=ACDict(ACDecode(frame));
    NSString *event=ACText(item[@"type"]);
    if ([event isEqual:@"response.output_item.added"]) _commentary=[ACDict(item[@"item"])[@"phase"] isEqual:@"commentary"];
    BOOL summary=[event isEqual:@"response.reasoning_summary_text.delta"];
    if (summary || (_commentary && [event isEqual:@"response.output_text.delta"])) {
        NSMutableString *target=summary?_summaryText:_progressText;
        NSString *chunk=ACText(item[@"delta"]);
        if (chunk.length && target.length+chunk.length<=12000) [target appendString:chunk];
        // mac_compact runs inside the AetherLang SSE parser. Return to the
        // event loop before publishing a progress snapshot.
        double now=NSProcessInfo.processInfo.systemUptime;
        if (now-_lastUpdate>.18) {
            _lastUpdate=now;
            ACOutput *current=_current;
            dispatch_async(dispatch_get_main_queue(),^{
                if (current!=self->_current || !self->_task) return;
                NSMutableArray *parts=[NSMutableArray new];
                if (self->_summaryText.length) [parts addObject:@{@"kind":@"reasoning",@"text":self->_summaryText}];
                if (self->_progressText.length) [parts addObject:@{@"kind":@"progress",@"text":self->_progressText}];
                if (parts.count) [self publishActivity:parts chat:current.chat];
            });
        }
    }
    if ([@[@"response.completed",@"response.failed",@"response.incomplete"] containsObject:event]) {
        NSData *bytes=[self clean:ACJSON(ACDict(item[@"response"])) output:_current];
        return ACJSON(@{@"type":event,@"response":ACDict(ACDecode(bytes))});
    }
    if ([@[@"response.output_item.added",@"response.output_text.delta",@"response.refusal.delta",
        @"response.output_text.done",@"error"] containsObject:event] && frame.length<=8388608) return frame;
    return item.count?nil:frame;
}
- (void)post:(NSData *)body chat:(uint64_t)chat resources:(ACResources *)resources continuation:(NSDictionary *)continuation {
    [self forget:chat];
    _current=[ACOutput new]; _current.chat=chat;
    _grant=resources.local.active?resources.local:nil;
    _budgetCents=resources.budgetCents?:50;
    _commentary=NO;_lastUpdate=0;_summaryText=[NSMutableString new];_progressText=[NSMutableString new];
    NSDictionary *base=ACDict(ACDecode(body));
    if (continuation) { [self submit:continuation]; return; }
    if (!resources.hasResources) { [self submit:base];return; }
    _preparation=[[ACPreparation alloc] initWithResources:resources session:_session keys:_keys];
    __weak Transport *weak=self;
    [_preparation prepare:base completion:^(NSDictionary *payload,NSString *failure) {
        Transport *self=weak;
        if (!self) return;
        self->_preparation=nil;
        if (failure) {
            self->_grant=nil;
            NSData *problem=ACJSON(@{@"error":@{@"code":failure}});
            ac_end(self->_app,400,problem.bytes,problem.length);
            return;
        }
        [self submit:payload];
    }];
}
- (void)submit:(NSDictionary *)body {
    // Never store the original prompt or
    // any OAuth access token in a job file or WebKit state.
    NSArray *tools=ACList(body[@"tools"]);
    _collectingTools=tools.count>0;
    NSMutableArray *names=[NSMutableArray new];
    for (NSDictionary *t in tools) {
        NSString *name=ACText(t[@"type"]);
        if ([name isEqual:@"shell"] && [ACDict(t[@"environment"])[@"type"] isEqual:@"local"]) name=@"local";
        [names addObject:name];
    }
    _toolNames=names;
    for (NSDictionary *t in tools) if ([t[@"type"] isEqual:@"mcp"] || [t[@"name"] isEqual:@"request_user_input"]) {
        NSMutableDictionary *params=body.mutableCopy;
        if ([params[@"store"] boolValue]) [params removeObjectForKey:@"input"];
        [params removeObjectForKey:@"previous_response_id"];
        _current.request=params;
    }
    if (!body.count || ![body[@"model"] isEqual:@"gpt-6.3-astra"]) { ac_end(_app,400,NULL,0);return; }
    if (_grant || [_toolNames containsObject:@"local"]) {
        if (!_grant.active || ![_toolNames containsObject:@"local"]) { _grant=nil; ac_end(_app,-6,NULL,0); return; }
        _localRun=[[ACLocalTurn alloc] initWithChat:_current.chat grant:_grant keys:_keys session:_session output:_current];
        _localRun.budgetCents=_budgetCents;
        __weak Transport *weak=self;
        __weak ACLocalTurn *turn=_localRun;
        [_localRun start:body progress:^(NSString *activity,NSDictionary *partial,NSHTTPURLResponse *response){
            Transport *self=weak;
            if (!self || !turn || self->_localRun!=turn) return;
            if (response) [self recordLimits:response];
            if (partial) {
                NSData *update=ACJSON(partial);
                ac_local_progress(self->_app,turn.chat,update.bytes,update.length);
            }
        } done:^(int32_t http,NSData *cleaned){
            Transport *self=weak;
            if (!self || !turn || self->_localRun!=turn) return;
            self->_localRun=nil;self->_grant=nil;
            ACOutput *output=self->_current;
            if (output.permission && http==200) self->_permissions[@(output.chat)]=output.permission;
            output.permission=nil;
            [self endWithStatus:http data:cleaned];
            output.request=nil;
        }];
        return;
    }
    NSMutableURLRequest *request=ACRequest(_keys,@"responses",@"POST");
    request.HTTPBody=ACJSON(body);
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"text/event-stream, application/json" forHTTPHeaderField:@"Accept"];
    _status = 0;
    _json = nil;
    _task = [_session dataTaskWithRequest:request];
    [_task resume];
}
- (NSString *)localActivityFor:(uint64_t)chat {
    return _localRun.chat==chat?_localRun.activity:nil;
}
- (NSDictionary *)checkpointFor:(uint64_t)chat {
    return _localRun.chat==chat?_localRun.checkpoint:nil;
}
- (void)decide:(NSString *)choice chat:(uint64_t)chat ticket:(NSString *)ticket {
    if (_localRun.chat==chat) [_localRun decide:choice ticket:ticket];
}
- (void)revokeLocal:(uint64_t)chat {
    [self forget:chat];
    if (_grant && _current.chat==chat) {
        [self stop]; ac_end(_app,-5,NULL,0);
    }
}
- (void)stop {
    [_localRun stop];_localRun=nil;_grant=nil;
    _current.request=nil;_current.permission=nil;
    // Queued callbacks from the previous request cannot mutate a later turn.
    [_preparation cancel];_preparation=nil;
    NSURLSessionDataTask *task = _task;
    _task = nil; _json = nil;
    [task cancel];
}
// A poll only retrieves the original job. It never resubmits a prompt.
// Its generation cancels stale timers and callbacks, including during cancel.
- (void)watch:(uint64_t)chat response:(NSString *)responseID {
    Job *job = [Job new];
    job.output=(_current.chat==chat)?_current:[ACOutput new]; job.output.chat=chat;
    job.responseID = responseID; // validated by AetherLang before reaching this boundary
    _jobs[@(chat)] = job;
    [self schedule:chat job:job delay:1.5];
}
- (void)schedule:(uint64_t)chat job:(Job *)job delay:(double)seconds {
    NSUInteger generation = ++job.generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(NSEC_PER_SEC*seconds)),dispatch_get_main_queue(),^{
        if (self->_jobs[@(chat)] == job && generation == job.generation) [self check:chat job:job cancel:NO];
    });
}
- (void)cancelJob:(uint64_t)chat {
    Job *job = _jobs[@(chat)];
    if (!job) {
        if (_preparation && _current.chat==chat) { [self stop]; ac_end(_app,-5,NULL,0); }
        return;
    }
    job.generation++;
    [job.task cancel];
    [self check:chat job:job cancel:YES];
}
- (void)check:(uint64_t)chat job:(Job *)job cancel:(BOOL)cancel {
    if (!_keys.mode) {
        ac_poll(_app,chat,401,NULL,0,cancel);
        [self schedule:chat job:job delay:12];
        return;
    }
    NSString *path = [NSString stringWithFormat:@"https://api.openai.com/v1/responses/%@%@",job.responseID,cancel?@"/cancel":@""];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:path]];
    req.HTTPMethod = cancel ? @"POST" : @"GET";
    req.timeoutInterval = 45;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [_keys authorize:req];
    NSUInteger generation = ++job.generation;
    job.task = [_session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (generation != job.generation || self->_jobs[@(chat)] != job) return;
        job.task = nil;
        int32_t http = error ? -1 : (int32_t)[(NSHTTPURLResponse *)response statusCode];
        if (http>=200 && http<300 && data.length<=67108864 && [ACDict(ACDecode(data))[@"id"] isEqual:job.responseID]) {
            data=[self clean:data output:job.output];
        }
        int32_t more = ac_poll(self->_app,chat,http,data.bytes,data.length,cancel);
        if (!more) { [self->_jobs removeObjectForKey:@(chat)]; return; }
        job.polls++;
        double delay = job.polls < 5 ? 2 : (job.polls < 16 ? 5 : (job.polls < 60 ? 15 : 45));
        [self schedule:chat job:job delay:more==2 ? 30 : delay];
    }];
    [job.task resume];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    if (task != _task) { completionHandler(NSURLSessionResponseCancel); return; }
    _status = [(NSHTTPURLResponse *)response statusCode];
    [self recordLimits:(NSHTTPURLResponse *)response];
    if (_status < 200 || _status >= 300 || [response.MIMEType.lowercaseString containsString:@"json"]) {
        _json = [NSMutableData new];
    }
    completionHandler(NSURLSessionResponseAllow);
}
- (void)recordLimits:(NSHTTPURLResponse *)response {
    // Only numeric rate limits from the original response are retained. In
    // particular, do not forward request IDs, organization names or raw headers.
    NSDictionary *fields = @{
        @"x-ratelimit-remaining-tokens":@"remainingTokens", @"x-ratelimit-limit-tokens":@"limitTokens",
        @"x-ratelimit-remaining-requests":@"remainingRequests", @"x-ratelimit-limit-requests":@"limitRequests",
        @"x-ratelimit-remaining-project-tokens":@"remainingProject", @"x-ratelimit-limit-project-tokens":@"limitProject"
    };
    NSMutableDictionary *limits = [NSMutableDictionary new];
    for (NSString *field in fields) {
        NSString *s = [(NSHTTPURLResponse *)response valueForHTTPHeaderField:field];
        if (!s.length || s.length > 16 || [s rangeOfCharacterFromSet:
                [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location != NSNotFound) continue;
        limits[fields[field]] = @(s.longLongValue);
    }
    if (limits.count) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:limits options:0 error:nil];
        if (data) ac_limits(_app,data.bytes,data.length);
    }
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (task != _task) return;
    if (_json) {
        if (_json.length + data.length > (_collectingTools?67108864:8388608)) { [self stop]; ac_end(_app,-3,NULL,0); return; }
        [_json appendData:data];
    } else if (ac_chunk(_app,data.bytes,data.length)) {
        [self stop];
    }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (task != _task) return;
    _task = nil;
    NSData *data = _json;
    _json = nil;
    int32_t status = (int32_t)_status;
    if (error) { status = error.code == NSURLErrorTimedOut ? -2 : (_status ? -4 : -1); }
    if (data.length && status>=200 && status<300) data=[self clean:data output:_current];
    [self endWithStatus:status data:data];
}
- (void)endWithStatus:(int32_t)status data:(NSData *)data {
    if (status==400 || status==424 || status==502) {
        NSDictionary *e=ACDict(ACDict(ACDecode(data))[@"error"]);
        NSString *param=ACText(e[@"param"]);
        NSString *key=(status==424 && [_toolNames containsObject:@"mcp"])?@"client_mcp_failed":ACRejectionCode(param,_toolNames);
        if (key) {
            data=ACJSON(@{@"error":@{@"code":key}}); status=400;
        }
    }
    ac_end(_app,status,data.bytes,data.length);
}
@end

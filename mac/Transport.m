#import "Transport.h"
#import "KeyStore.h"

@interface Job : NSObject
@property(nonatomic,copy) NSString *responseID;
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
}
- (instancetype)initWithApp:(ACApp)app keys:(KeyStore *)keys {
    if ((self = [super init])) {
        _app = app;
        _jobs = [NSMutableDictionary new];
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
- (void)post:(NSData *)body {
    NSURL *endpoint = [NSURL URLWithString:@"https://api.openai.com/v1/responses"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:endpoint];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"text/event-stream, application/json" forHTTPHeaderField:@"Accept"];
    [_keys authorize:request];
    _status = 0;
    _json = nil;
    _task = [_session dataTaskWithRequest:request];
    [_task resume];
}
- (void)stop {
    // Queued callbacks from the previous request cannot mutate a later turn.
    NSURLSessionDataTask *task = _task;
    _task = nil; _json = nil;
    [task cancel];
}
// A poll only retrieves the original job. It never resubmits a prompt.
// Its generation cancels stale timers and callbacks, including during cancel.
- (void)watch:(uint64_t)chat response:(NSString *)responseID {
    Job *job = [Job new];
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
    if (!job) return;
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
    if (_status < 200 || _status >= 300 || [response.MIMEType.lowercaseString containsString:@"json"]) {
        _json = [NSMutableData new];
    }
    completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (task != _task) return;
    if (_json) {
        if (_json.length + data.length > 8388608) { [self stop]; ac_end(_app,-3,NULL,0); return; }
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
    ac_end(_app,status,data.bytes,data.length);
}
@end

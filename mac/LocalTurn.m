#import "LocalTurn.h"
#import "Aether.h"
#import "Tools.h"
#import "KeyStore.h"

static BOOL missing(id x) { return !x || x==NSNull.null; }
static BOOL positiveInt(id x) {
    return [x isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)x)!=CFBooleanGetTypeID() &&
        [x doubleValue]>0 && [x doubleValue]<=INT32_MAX && [x doubleValue]==[x integerValue];
}
static void addCount(NSMutableDictionary *to,NSDictionary *from,NSString *name) {
    id n=from[name];
    if ([n isKindOfClass:NSNumber.class] && [n longLongValue]>=0 && [n longLongValue]<=9007199254740991LL)
        to[name]=@([to[name] longLongValue]+[n longLongValue]);
}
@implementation ACLocalTurn {
    ACMacGrant *_grant;
    ACMacExecutor *_executor;
    KeyStore *_keys;
    NSURLSession *_session;
    NSURLSessionDataTask *_task;
    ACOutput *_output;
    ACLocalProgress _progress;
    ACLocalCompletion _done;
    NSDictionary *_settings;
    NSString *_waiting;
    NSUInteger _polls,_retries,_commands,_cardBytes;
    NSMutableSet *_processed;
    NSMutableDictionary *_usage;
    NSMutableOrderedSet *_used;
    NSMutableArray *_cards,*_log,*_activityCards;
    NSArray *_live;
    dispatch_block_t _resume;
    NSUInteger _rounds,_paidRounds,_paidCommands,_failed;
    uint64_t _cost,_paidCost;
    BOOL _missingUsage;
}
- (instancetype)initWithChat:(uint64_t)chat grant:(ACMacGrant *)grant keys:(KeyStore *)keys
                     session:(NSURLSession *)session output:(ACOutput *)output {
    if ((self=[super init])) {
        _chat=chat; _grant=grant; _keys=keys; _session=session; _output=output;
        _executor=[[ACMacExecutor alloc] initWithGrant:grant keys:keys];
        _processed=[NSMutableSet new];_usage=[NSMutableDictionary new];_used=[NSMutableOrderedSet new];
        _cards=[NSMutableArray new];_log=[NSMutableArray new];_activityCards=[NSMutableArray new];_budgetCents=50;
    }
    return self;
}
- (void)finish:(int32_t)status bytes:(NSData *)data {
    ACLocalCompletion done=_done;
    _done=nil;_progress=nil;_settings=nil;_resume=nil;_checkpoint=nil;
    if (done) done(status,data);
}
- (void)stop {
    _done=nil;_progress=nil;_settings=nil;_resume=nil;_checkpoint=nil;
    [_executor stop]; [_task cancel];_task=nil;
    if (_waiting && _keys.mode) {
        NSString *path=[NSString stringWithFormat:@"responses/%@/cancel",_waiting];
        NSMutableURLRequest *request=ACRequest(_keys,path,@"POST");
        request.timeoutInterval=12;
        [[_session dataTaskWithRequest:request completionHandler:^(NSData *d,NSURLResponse *r,NSError *e){}] resume];
    }
    _waiting=nil;
}
- (void)accumulate:(NSDictionary *)clean {
    NSDictionary *u=ACDict(clean[@"usage"]);
    _rounds++;
    if ([u[@"input_tokens"] isKindOfClass:NSNumber.class] && [u[@"output_tokens"] isKindOfClass:NSNumber.class]) {
        id cached=ACDict(u[@"input_tokens_details"])[@"cached_tokens"];
        _cost+=ac_price([u[@"input_tokens"] unsignedLongLongValue],
            [cached isKindOfClass:NSNumber.class]?[cached unsignedLongLongValue]:0,[u[@"output_tokens"] unsignedLongLongValue]);
    } else _missingUsage=YES;
    for (NSString *key in @[@"input_tokens",@"output_tokens",@"total_tokens"]) addCount(_usage,u,key);
    for (NSString *key in @[@"input_tokens_details",@"output_tokens_details"]) {
        NSMutableDictionary *totals=[(_usage[key]?:@{}) mutableCopy];
        addCount(totals,ACDict(u[key]),[key hasPrefix:@"input"]?@"cached_tokens":@"reasoning_tokens");
        if (totals.count) _usage[key]=totals;
    }
    for (NSDictionary *card in ACList(ACDecode([ACText(clean[@"ac_details"]) dataUsingEncoding:NSUTF8StringEncoding]))) {
        if ([card[@"kind"] isEqual:@"used"]) { [_used addObjectsFromArray:card[@"names"]];continue; }
        if ([@[@"progress",@"reasoning"] containsObject:card[@"kind"]]) {
            [_activityCards addObject:card];
            if (_activityCards.count>8) [_activityCards removeObjectAtIndex:0];
            continue;
        }
        NSUInteger length=ACJSON(card).length+1;
        if ([@[@"approval",@"question"] containsObject:card[@"kind"]]) [_cards insertObject:card atIndex:0];
        else if (_cardBytes+length<=120000 && _cards.count<128) { [_cards addObject:card];_cardBytes+=length; }
    }
}
- (NSDictionary *)partial {
    NSMutableDictionary *data=[NSMutableDictionary new];
    if (_usage.count) data[@"usage"]=_usage.copy;
    NSMutableArray *cards=[NSMutableArray new];
    if (_rounds) [cards addObject:@{@"kind":@"meter",@"requests":@(_rounds),@"cost":@(_cost),@"partial":@(_missingUsage)}];
    [cards addObjectsFromArray:_activityCards];
    if (_live.count) [cards addObjectsFromArray:_live];
    if (_used.count) [cards addObject:@{@"kind":@"used",@"names":_used.array}];
    if (_log.count) {
        NSString *name=[NSString stringWithFormat:@"本机 Shell · %lu 条命令",(unsigned long)_commands];
        NSString *logText=[_log componentsJoinedByString:@"\n"];
        if (_log.count<_commands) logText=[@"仅显示最近 48 条命令摘要\n" stringByAppendingString:logText];
        [cards addObject:@{@"kind":@"code",@"name":name,@"text":logText}];
    }
    [cards addObjectsFromArray:_cards];
    if (cards.count) data[@"ac_details"]=[[NSString alloc] initWithData:ACJSON(cards) encoding:NSUTF8StringEncoding];
    return data;
}
- (void)show:(NSString *)activity {
    _activity=activity;
    NSMutableDictionary *data=self.partial.mutableCopy;
    if (_rounds && !_live.count) data[@"checkpoint"]=@1;
    if (_progress) _progress(activity,data,nil);
}
- (void)decide:(NSString *)choice ticket:(NSString *)ticket {
    if (!_done || !_grant.active || !_resume || ![_checkpoint[@"ticket"] isEqual:ticket]) return;
    dispatch_block_t next=_resume;
    if ([choice isEqual:@"continue"]) {
        _resume=nil;_checkpoint=nil;
        _paidCost=_cost;_paidRounds=_rounds;_paidCommands=_commands;
        next();
    } else if ([choice isEqual:@"finish"]) {
        NSString *s=[NSString stringWithFormat:@"已按你的选择在本机收尾，没有再提交付费请求。共执行 %lu 条命令，其中 %lu 条超时或返回非零状态。请展开「本机 Shell」核对已完成的操作。任务可能尚未全部完成。",(unsigned long)_commands,(unsigned long)_failed];
        [self complete:[@{@"status":@"completed",@"output":@[],@"ac_summary":s} mutableCopy]];
    }
}
- (void)start:(NSDictionary *)body progress:(ACLocalProgress)progress done:(ACLocalCompletion)done {
    _progress=progress; _done=done;
    NSMutableDictionary *settings=body.mutableCopy;
    [settings removeObjectsForKeys:@[@"input",@"previous_response_id"]];
    _settings=settings;
    NSUInteger local=0;
    for (NSDictionary *tool in ACList(body[@"tools"])) {
        if ([tool[@"type"] isEqual:@"shell"] && [ACDict(tool[@"environment"])[@"type"] isEqual:@"local"]) local++;
        else if ([@[@"shell",@"code_interpreter"] containsObject:tool[@"type"]]) { [self finish:-6 bytes:nil]; return; }
    }
    if (!_chat || _output.chat!=_chat || !_grant.active || local!=1 ||
        ![body[@"model"] isEqual:@"gpt-6.3-astra"] || ![body[@"store"] isEqual:@YES] || [body[@"stream"] boolValue]) {
        [self finish:-6 bytes:nil];return;
    }
    [self show:@"Astra 正在处理 · 本机工具已就绪"];
    [self request:body];
}
// Only a GET may be retried. A failed POST or a stale call must never
// automatically repeat a command that could already have changed the Mac.
- (void)pollAfter:(double)seconds {
    __weak ACLocalTurn *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(seconds*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        ACLocalTurn *self=weak;
        if (self && self->_done && self->_waiting) [self request:nil];
    });
}
- (void)request:(NSDictionary *)body {
    if (!_done) return;
    if (!_grant.active || !_keys.mode) { [self finish:-6 bytes:nil];return; }
    BOOL poll=body==nil;
    NSString *path=poll?[@"responses/" stringByAppendingString:_waiting]:@"responses";
    NSMutableURLRequest *req=ACRequest(_keys,path,poll?@"GET":@"POST");
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (poll) req.timeoutInterval=45;
    else {
        req.HTTPBody=ACJSON(body);
        if (!req.HTTPBody.length) { [self finish:-6 bytes:nil];return; }
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    __weak ACLocalTurn *weak=self;
    _task=[_session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        ACLocalTurn *self=weak;
        if (!self || !self->_done) return;
        self->_task=nil;
        if (!self->_grant.active) { [self finish:-5 bytes:nil];return; }
        NSHTTPURLResponse *response=(NSHTTPURLResponse *)resp;
        int32_t http=err?(err.code==NSURLErrorTimedOut?-2:-1):(int32_t)response.statusCode;
        if (!poll && response && self->_progress) self->_progress(self->_activity,nil,response);
        if (poll && (err || http==429 || http>=500)) {
            self->_retries++;
            if (self->_retries==1) [self show:@"连接中断 · 正在重新查询原任务，不会重复执行命令"];
            [self pollAfter:MIN(30,self->_retries*3)];return;
        }
        self->_retries=0;
        if (http<200 || http>=300) {
            [self finish:(self->_commands && http<0)?-6:http bytes:data];return;
        }
        if (data.length>67108864) { [self finish:-3 bytes:nil];return; }
        [self receive:ACDict(ACDecode(data))];
    }];
    [_task resume];
}
- (BOOL)acceptBatch:(NSArray *)calls {
    for (NSDictionary *call in calls) {
        NSString *cid=ACText(call[@"call_id"]);
        NSDictionary *action=ACDict(call[@"action"]);
        NSArray *commands=ACList(action[@"commands"]);
        if (!ACIdentifier(cid,@"call_") || [_processed containsObject:cid] || ![call[@"status"] isEqual:@"completed"] ||
            (!missing(call[@"environment"]) && ![ACDict(call[@"environment"])[@"type"] isEqual:@"local"]) ||
            !missing(call[@"caller"]) || !commands.count) return NO;
        for (NSString *key in @[@"max_output_length",@"timeout_ms"]) if (!missing(action[key]) && !positiveInt(action[key])) return NO;
        for (id c in commands) {
            NSString *s=ACText(c);
            if (!s.length || [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>65536 ||
                strlen(s.UTF8String)!=[s lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return NO;
        }
        [_processed addObject:cid];
    }
    return YES;
}
- (void)receive:(NSDictionary *)raw {
    NSString *rid=ACText(raw[@"id"]),*status=ACText(raw[@"status"]);
    if (!ACIdentifier(rid,@"resp_") || (_waiting && ![_waiting isEqual:rid]) || [_processed containsObject:rid]) {
        [self finish:-6 bytes:nil];return;
    }
    if ([status isEqual:@"queued"] || [status isEqual:@"in_progress"]) {
        _waiting=rid;
        NSArray *live=ACActivityCards(raw);
        if (live.count && ![_live isEqual:live]) {
            _live=live;[self show:@"Astra 正在处理"];
        } else if (_retries==0 && [_activity hasPrefix:@"连接中断"]) [self show:@"连接已恢复 · 正在查询原任务"];
        _polls++;
        [self pollAfter:_polls<8?1.5:(_polls<40?4:12)];return;
    }
    _waiting=nil;_polls=0;_live=nil;
    [_processed addObject:rid];
    NSMutableArray *calls=[NSMutableArray new],*other=[NSMutableArray new];
    for (id item in ACList(raw[@"output"])) {
        NSString *type=ACText(ACDict(item)[@"type"]);
        if ([type isEqual:@"shell_call"]) [calls addObject:item];
        else if ([type isEqual:@"shell_call_output"]) { [self finish:-6 bytes:nil];return; }
        else [other addObject:item];
    }
    NSMutableDictionary *safe=raw.mutableCopy;
    safe[@"output"]=other;
    NSMutableDictionary *clean=ACDict(ACDecode([_output clean:ACJSON(safe)])).mutableCopy;
    [self accumulate:clean];
    if (!calls.count || ![status isEqual:@"completed"] || !missing(raw[@"error"])) {
        [self complete:clean];return;
    }
    if (![self acceptBatch:calls]) { [self finish:-6 bytes:nil];return; }
    if (_output.permission.questions.count) {
        // A question cannot grant permissions or cause simultaneous actions.
        NSMutableArray *declined=[NSMutableArray new];
        for (NSDictionary *call in calls) {
            NSMutableArray *results=[NSMutableArray new];
            for (NSUInteger n=0;n<[call[@"action"][@"commands"] count];n++)
                [results addObject:@{@"stdout":@"",@"stderr":@"Deferred until the user has answered.",@"outcome":@{@"type":@"exit",@"exit_code":@125}}];
            NSMutableDictionary *pending=[@{@"type":@"shell_call_output",@"call_id":call[@"call_id"],@"output":results} mutableCopy];
            if (!missing(call[@"action"][@"max_output_length"])) pending[@"max_output_length"]=call[@"action"][@"max_output_length"];
            [declined addObject:pending];
        }
        _output.permission.pendingResults=declined;
        [self complete:clean];return;
    }
    [_used addObject:@"本机 Shell"];
    [self run:calls index:0 results:[NSMutableArray new] batch:[NSMutableArray new] response:clean];
}
- (void)complete:(NSMutableDictionary *)clean {
    [clean addEntriesFromDictionary:self.partial];
    [self finish:200 bytes:ACJSON(clean)];
}
- (void)pauseForDecision:(dispatch_block_t)resume {
    _resume=resume;
    _checkpoint=@{@"ticket":NSUUID.UUID.UUIDString,@"requests":@(_rounds),@"commands":@(_commands),
        @"failed":@(_failed),@"cost":@(_cost),@"partial":@(_missingUsage),@"cents":@(_budgetCents)};
    [self show:@"已暂停计费请求 · 等待你决定是否继续"];
}
- (void)run:(NSArray *)calls index:(NSUInteger)idx results:(NSMutableArray *)results
      batch:(NSMutableArray *)batch response:(NSMutableDictionary *)clean {
    if (!_done || !_grant.active) return;
    if (idx==calls.count) {
        if (_output.permission) {
            _output.permission.pendingResults=batch;
            [self complete:clean];return;
        }
        NSMutableDictionary *next=_settings.mutableCopy;
        next[@"previous_response_id"]=clean[@"id"];next[@"input"]=batch;
        if (ac_pause(_cost-_paidCost,_rounds-_paidRounds,_commands-_paidCommands,_budgetCents)) {
            __weak ACLocalTurn *weak=self;
            [self pauseForDecision:^{
                [weak show:@"已继续 · 正在提交本机结果"];
                [weak request:next];
            }];return;
        }
        [self show:[NSString stringWithFormat:@"已执行 %lu 条本机命令 · 等待 Astra 继续",(unsigned long)_commands]];
        [self request:next];return;
    }
    NSDictionary *call=calls[idx],*action=call[@"action"];
    NSArray *commands=action[@"commands"];
    id limit=action[@"max_output_length"],timeout=action[@"timeout_ms"];
    if (results.count==commands.count) {
        NSMutableDictionary *result=[@{@"type":@"shell_call_output",@"call_id":call[@"call_id"],@"output":results} mutableCopy];
        if (!missing(limit)) result[@"max_output_length"]=limit;
        [batch addObject:result];
        [self run:calls index:idx+1 results:[NSMutableArray new] batch:batch response:clean];return;
    }
    if (_commands-_paidCommands>=16) {
        __weak ACLocalTurn *weak=self;
        [self pauseForDecision:^{[weak run:calls index:idx results:results batch:batch response:clean];}];
        return;
    }
    NSString *command=commands[results.count];
    NSString *preview=ACCommandPreview(command,_keys);
    _commands++;
    [_log addObject:[@"$ " stringByAppendingString:preview]];
    if (_log.count>48) [_log removeObjectAtIndex:0];
    [self show:[NSString stringWithFormat:@"正在本机执行 · %@",preview]];
    __weak ACLocalTurn *weak=self;
    [_executor execute:command timeout:missing(timeout)?120000:[timeout integerValue]
        limit:missing(limit)?4096:MIN(6144,[limit unsignedIntegerValue]) done:^(NSDictionary *result){
        ACLocalTurn *self=weak;
        if (!self || !self->_done || !self->_grant.active) return;
        NSDictionary *outcome=result[@"outcome"];
        if ([outcome[@"type"] isEqual:@"timeout"] || [outcome[@"exit_code"] integerValue]!=0) self->_failed++;
        NSString *status=[outcome[@"type"] isEqual:@"timeout"]?@"超时":
            [NSString stringWithFormat:@"退出 %@",outcome[@"exit_code"]];
        self->_log[self->_log.count-1]=[NSString stringWithFormat:@"$ %@\n  ↳ %@",preview,status];
        [results addObject:result];
        [self run:calls index:idx results:results batch:batch response:clean];
    }];
}
@end

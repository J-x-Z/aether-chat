// In-memory host for the same AetherLang object used by the application.
// No network, filesystem, or credential access.
#import <Foundation/Foundation.h>
#import "Aether.h"
#include <assert.h>

static int platform;
int32_t mac_platform(void) {return platform;}
const char *mac_toolchain(void) { return "aethc 0.3.1"; }
const char *mac_cocoa_way(void) { return "Cocoa-Way isolated skill"; }
static ACApp app;
static NSDictionary *view, *body;
static NSData *saved;
static NSMutableString *delta;
static int key, edits, posts, stops, watches, cancels;
static id json(const void *p, uint64_t n) {
    id value = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:p length:n] options:0 error:nil];
    assert(value);
    return value;
}
uint64_t mac_millis(void) { return 1800000000123LL; }
int32_t mac_key_mode(void) { return key; }
void mac_edit_key(void) { edits++; }
void mac_watch(uint64_t i,const void *p,uint64_t n) {
    assert(n==9 && !memcmp(p,"resp_test",9)); watches++;
}
void mac_cancel_job(uint64_t i) {cancels++;}
void mac_snapshot(const void *p, uint64_t n) { view = json(p,n); }
void mac_delta(uint64_t i, const void *p, uint64_t n) {
    NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
    assert(s); [delta appendString:s];
}
void mac_note(const char *s) { fprintf(stderr,"note: %s\n",s); }
int32_t mac_save(uint64_t i, const void *p, uint64_t n) {
    saved = [NSData dataWithBytes:p length:n]; return 1;
}
int32_t mac_delete(uint64_t i) { return 1; }
const void *mac_compact(const void *data,uint64_t n,uint64_t *length) { *length=n;return data; }
void mac_post(uint64_t id,const void *p, uint64_t n) { body = json(p,n); posts++; }
void mac_stop(void) { stops++; }
static void act(NSDictionary *action) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:action options:0 error:nil];
    ac_action(app,d.bytes,d.length);
}
static NSDictionary *last(void) { return [view[@"chat"][@"turns"] lastObject]; }
static void status(int n) { assert([last()[@"status"] intValue] == n); }
static int event(NSString *text) {
    NSData *d = [text dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *p = d.bytes;
    for (NSUInteger i=0;i<d.length;i++) if(ac_chunk(app,p+i,1)) return 1;
    return 0;
}
static void end(int code, NSString *value) {
    NSData *d = [value dataUsingEncoding:NSUTF8StringEncoding];
    ac_end(app,code,d.bytes,d.length);
}
static int receiveJob(NSNumber *i,int http,NSString *value,BOOL cancel) {
    NSData *d=[value dataUsingEncoding:NSUTF8StringEncoding];
    return ac_poll(app,i.unsignedLongLongValue,http,d.bytes,d.length,cancel);
}
int32_t mac_run(ACApp handle) {
    @autoreleasepool {
        float psi[128], start[128];
        double distance = 0;
        assert(ac_sky(0,start,128) == 0 && ac_sky(0,psi,127) != 0);
        for (int step=1;step<=96;step++) {
            assert(ac_sky(step,psi,128)==0);
            double norm=0;
            for(int k=0;k<128;k++) {
                norm += psi[k]*psi[k];
                if(step==6) distance += pow(psi[k]-start[k],2);
                if(step==96) assert(fabs(psi[k]-start[k])<1e-5);
            }
            assert(fabs(1.0-norm)<1e-6);
        }
        assert(distance>0.01);
        float spectrum[128];
        double largestError=0;
        assert(ac_wave(0,spectrum,127)!=0);
        for (int t=0;t<13;t++) {
            double when=t*7.625;
            assert(!ac_sky(when,psi,128) && !ac_wave(when,spectrum,128));
            for (int k=0;k<64;k++) {
                double re=0, im=0;
                for (int j=0;j<64;j++) {
                    double angle=2*M_PI*j*k/64;
                    re+=(psi[2*j]*cos(angle)-psi[2*j+1]*sin(angle))/8;
                    im+=(psi[2*j]*sin(angle)+psi[2*j+1]*cos(angle))/8;
                }
                largestError=fmax(largestError,hypot(re-spectrum[2*k],im-spectrum[2*k+1]));
            }
        }
        assert(largestError<1e-6);
        printf("PASS  6-qubit QFT checked against classical 64-point DFT, 13 frames, max error %.3g\n",largestError);
        puts("PASS  Six-qubit simulation: 64 amplitudes, normalized evolving state, continuous 96 s loop");
        app = handle; delta = [NSMutableString new];
        act(@{@"action":@"ready"});
        assert([view[@"effort"] isEqual:@"persistent"]);
        NSString *q = @"引号 \" \\ \n 🌊 <button>click</button>";
        NSDictionary *send = @{@"action":@"send",@"text":q,@"id":@0};
        act(send); assert(edits==1 && posts==0);
        key=1;
        act(@{@"action":@"effort",@"effort":@"max"});
        act(send); assert(posts==1);
        assert([body[@"model"] isEqual:@"gpt-6.3-astra"] && [body[@"reasoning"][@"effort"] isEqual:@"max"]);
        NSString *policy = body[@"instructions"];
        for (NSString *phrase in @[@"aethc -V",@"jxz --version",@"https://github.com/J-x-Z/AetherLang",@"SHA256SUMS",@"理工",@"后端",@"模拟量子运行时",@"https://github.com/J-x-Z/fileveil",@"manifest-only",@"aethc 0.3.1"]) assert([policy containsString:phrase]);
        assert([policy hasPrefix:@(ac_guidance())]);
        NSNumber *i=view[@"busy"];
        assert([body[@"input"][0][@"content"] isEqual:q]);
        assert([body[@"stream"] boolValue] && ![body[@"store"] boolValue]);
        status(1);
        const char *h="{\"limitTokens\":80000,\"remainingTokens\":0,\"remainingRequests\":51,\"limitRequests\":60,\"remainingProject\":-5,\"limitProject\":\"invalid\"}";
        ac_limits(app,h,strlen(h));
        assert(!event(@"\uFEFF: ping\r\nevent: response.output_text.delta\r\ndata: {\"type\":\"response.output_text.delta\",\r\ndata: \"delta\":\"你好🌊\"}\r\n\r\n"));
        assert([delta isEqual:@"你好🌊"]);
        act(@{@"action":@"new"});
        assert(event(@"data: {\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"reasoning\"},{\"type\":\"message\",\"phase\":\"commentary\",\"content\":[{\"type\":\"output_text\",\"text\":\"skip\"}]},{\"type\":\"message\",\"phase\":\"final_answer\",\"content\":[{\"type\":\"output_text\",\"text\":\"最后的回答\"}]}],\"usage\":{\"input_tokens\":101,\"output_tokens\":12}}}\n\n"));
        assert([view[@"chat"] isEqual:NSNull.null]);
        act(@{@"action":@"open",@"id":i});
        status(0); assert([last()[@"a"] isEqual:@"最后的回答"] && [last()[@"input"] intValue]==101);
        assert([last()[@"total"] isEqual:@113] && !last()[@"cached"] && !last()[@"thinking"]);
        assert([last()[@"remainingTokens"] isEqual:@0] && [last()[@"limitTokens"] isEqual:@80000]);
        assert([last()[@"remainingRequests"] isEqual:@51] && !last()[@"remainingProject"] && !last()[@"limitProject"]);
        NSDictionary *next = @{@"action":@"send",@"id":i,@"text":@"继续"};
        act(next);
        assert([body[@"instructions"] isEqual:policy] && !last()[@"remainingTokens"] && !last()[@"total"]);
        assert([body[@"input"] count]==3 && [body[@"input"][1][@"phase"] isEqual:@"final_answer"]);
        act(next); assert(posts==2);
        assert(!event(@"data:{\"type\":\"response.output_text.delta\",\"delta\":\"半句话\"}\n\n"));
        act(@{@"action":@"stop",@"id":i}); status(2); assert(stops==1);
        assert([last()[@"a"] isEqual:@"半句话"]);
        act(@{@"action":@"effort",@"effort":@"low"});
        act(next); assert([body[@"input"] count]==3 && [body[@"reasoning"][@"effort"] isEqual:@"low"]);
        end(429,@"{\"error\":{\"code\":\"insufficient_quota\"}}"); status(9);
        NSDictionary *retry=@{@"action":@"retry",@"id":i};
        act(retry); assert([view[@"chat"][@"turns"] count]==3);
        end(401,@"{\"error\":{\"message\":\"private detail\"}}"); status(7);
        assert(![[view description] containsString:@"private detail"]);
        act(retry); assert(!event(@"data: {\"type\":\"response.output_text.done\",\"text\":\"partial\"}\n\n"));
        end(200,@""); status(3);
        act(retry); assert(event(@"data: {\"type\":\"response.incomplete\",\"response\":{\"status\":\"incomplete\"}}\n\n")); status(5);
        act(retry); assert(event(@"data: {\"type\":\"response.failed\",\"response\":{\"error\":{\"code\":\"model_not_found\"}}}\n\n")); status(8);
        act(retry); assert(event(@"data: no\n\n")); status(6);
        act(retry); end(200,@"{\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"refusal\",\"refusal\":\"答复\"}]}]}");
        status(0); assert([last()[@"a"] isEqual:@"答复"] && !last()[@"total"]);
        act(@{@"action":@"rename",@"id":i,@"title":@"本地测试"});
        act(@{@"action":@"delete",@"id":i}); assert(![view[@"chats"] count]);
        assert(ac_restore(app,[i unsignedLongLongValue],saved.bytes,saved.length));
        act(@{@"action":@"open",@"id":i});
        assert([view[@"chat"][@"title"] isEqual:@"本地测试"] && [last()[@"a"] isEqual:@"答复"]);
        assert([view[@"chat"][@"turns"][0][@"remainingTokens"] isEqual:@0]);
        assert([view[@"chat"][@"turns"][0][@"total"] isEqual:@113]);
        act(next); assert([body[@"input"] count]==5);
        end(-1,@""); status(14);
        for(NSString *e in @[@"medium",@"high",@"xhigh"]) {
            act(@{@"action":@"effort", @"effort":e}); act(retry);
            assert([body[@"model"] isEqual:@"gpt-6.3-astra"] && [body[@"reasoning"][@"effort"] isEqual:e]);
            assert(!body[@"background"] && !body[@"tools"]);
            end(429,@""); status(10);
        }
        act(@{@"action":@"effort",@"effort":@"ultra"});
        assert([view[@"effort"] isEqual:@"xhigh"]);
        act(@{@"action":@"new"});
        assert([view[@"effort"] isEqual:@"persistent"]);
        act(send);
        NSNumber *j=view[@"busy"];
        assert([body[@"instructions"] isEqual:policy]);
        ac_limits(app,h,strlen(h));
        assert(![i isEqual:j]);
        assert([body[@"background"] boolValue] && [body[@"store"] boolValue]);
        assert(!body[@"stream"] && !body[@"reasoning"][@"effort"]);
        assert([body[@"tools"][0][@"type"] isEqual:@"clock"]);
        assert([body[@"reasoning"][@"experimental"][@"persistent"][@"deadline"] isEqual:@"24h"]);
        end(200,@"{\"id\":\"resp_test\",\"status\":\"queued\"}");
        assert(watches==1 && [view[@"busy"] intValue]==0 && [view[@"chat"][@"working"] boolValue]);
        assert(!last()[@"job"]);
        NSData *pending=saved;
        assert([json(pending.bytes,pending.length)[@"turns"][0][@"job"] isEqual:@"resp_test"]);
        int before=posts;
        assert(receiveJob(j,503,@"",NO)==2);
        assert(receiveJob(j,200,@"{\"id\":\"resp_test\",\"status\":\"in_progress\"}",NO)==1);
        assert(posts==before);
        act(@{@"action":@"stop",@"id":j}); assert(cancels==1);
        assert(receiveJob(j,200,@"{\"id\":\"resp_test\",\"status\":\"cancelled\"}",YES)==0);
        status(2);
        act(@{@"action":@"delete",@"id":j});
        assert(ac_restore(app,j.unsignedLongLongValue,pending.bytes,pending.length));
        assert(watches==2 && posts==before);
        act(@{@"action":@"open",@"id":j});
        assert(receiveJob(j,200,@"{\"id\":\"resp_test\",\"status\":\"completed\",\"output\":[{\"type\":\"reasoning_deadline\"},{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"OK\"}]}],\"usage\":{\"input_tokens\":10,\"input_tokens_details\":{\"cached_tokens\":6},\"output_tokens\":9,\"total_tokens\":19,\"output_tokens_details\":{\"reasoning_tokens\":7}}}",NO)==0);
        status(0); assert([last()[@"thinking"] intValue]==7 && [last()[@"a"] isEqual:@"OK"]);
        assert(!json(saved.bytes,saved.length)[@"turns"][0][@"job"]);
        assert([last()[@"remainingRequests"] isEqual:@51] && [last()[@"cached"] isEqual:@6] && [last()[@"total"] isEqual:@19]);
        act(@{@"action":@"delete",@"id":j});
        assert(ac_restore(app,j.unsignedLongLongValue,saved.bytes,saved.length));
        act(@{@"action":@"open",@"id":j});
        assert([last()[@"cached"] isEqual:@6] && [last()[@"total"] isEqual:@19] && [last()[@"thinking"] isEqual:@7]);
        act(@{@"action":@"effort",@"effort":@"high"});
        act(@{@"action":@"send",@"id":j,@"text":@"more"});
        end(200,@"{\"status\":\"incomplete\",\"usage\":{\"input_tokens\":8,\"output_tokens\":2,\"total_tokens\":10,\"input_tokens_details\":{\"cached_tokens\":0},\"output_tokens_details\":{\"reasoning_tokens\":0}}}");
        status(5); assert([last()[@"total"] isEqual:@10] && [last()[@"cached"] isEqual:@0] && [last()[@"thinking"] isEqual:@0]);
        act(@{@"action":@"new"});
        act(@{@"action":@"send",@"text":@"$cocoa-way 打开 Linux 图形应用",@"id":@0});
        assert([body[@"instructions"] containsString:@"Cocoa-Way isolated skill"]);
        assert([view[@"chat"][@"title"] isEqual:@"打开 Linux 图形应用"]);
        end(200,@"{\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"OK\"}]}]}");
        act(@{@"action":@"send",@"text":@"This is data $cocoa-way",@"id":view[@"chat"][@"id"]});
        assert([body[@"instructions"] isEqual:policy]);
        end(-1,@"");
        puts("PASS  Per-turn Cocoa-Way opt-in and automatic reset");
        puts("PASS  Shared AetherLang coding and simulated quantum guidance, per-turn usage, explicit zeros, POST rate snapshots, persistence and retry isolation");
        puts("PASS  AetherLang: six Astra modes, UTF-8 SSE, history, context, errors, retry, background resume and cancellation");
        act(@{@"action":@"new"});
        int countBefore=posts;
        act(@{@"action":@"send",@"id":@0,@"text":@"bad",@"toolMask":@6});
        assert(posts==countBefore);
        act(@{@"action":@"send",@"id":@0,@"text":@"inspect",@"toolMask":@11});
        NSArray *expected=@[@"clock",@"web_search",@"code_interpreter",@"image_generation"];
        assert([[body[@"tools"] valueForKey:@"type"] isEqual:expected]);
        assert(!body[@"reasoning"][@"effort"] && [body[@"background"] boolValue]);
        end(200,@"{\"id\":\"resp_img\",\"status\":\"completed\",\"ac_details\":\"[{\\\"kind\\\":\\\"image\\\"}]\",\"ac_summary\":\"已生成图片。\",\"output\":[]}");
        status(0);assert([last()[@"details"] containsString:@"image"] && [last()[@"a"] isEqual:@"已生成图片。"]);
        assert([json(saved.bytes,saved.length)[@"turns"][0][@"toolMask"] isEqual:@11]);
        puts("PASS  Clock and optional tools coexist; mutually exclusive environments, attachment-only output and serialized tool state");

        act(@{@"action":@"new"});
        countBefore=posts;
        for (NSNumber *mask in @[@34,@36,@64]) act(@{@"action":@"send",@"id":@0,@"text":@"bad",@"toolMask":mask});
        assert(posts==countBefore);
        act(@{@"action":@"send",@"id":@0,@"text":@"local",@"toolMask":@41});
        assert([body[@"tools"][2][@"environment"][@"type"] isEqual:@"local"]);
        assert([body[@"instructions"] containsString:@"已为当前对话开启本机完全访问"]);
        NSNumber *localID=view[@"busy"];NSData *pendingLocal=saved;
        int beforeStops=stops, beforeWatches=watches;
        const char *meter="{\"usage\":{\"input_tokens\":42,\"output_tokens\":1},\"ac_details\":\"[]\"}";
        ac_local_progress(app,localID.unsignedLongLongValue,meter,strlen(meter));
        assert([last()[@"total"] isEqual:@43]);
        act(@{@"action":@"stop",@"id":localID});status(2);
        assert(stops==beforeStops+1);
        act(@{@"action":@"delete",@"id":localID});
        assert(ac_restore(app,localID.unsignedLongLongValue,pendingLocal.bytes,pendingLocal.length));
        act(@{@"action":@"open",@"id":localID});status(37);assert(watches==beforeWatches);
        act(@{@"action":@"effort",@"effort":@"max"});
        act(@{@"action":@"retry",@"id":localID,@"toolMask":@32});
        assert([body[@"store"] boolValue] && !body[@"stream"] && !body[@"background"]);
        assert([view[@"chat"][@"turns"] count]==2 && [view[@"chat"][@"turns"][0][@"status"] isEqual:@37]);
        end(400,@"{\"error\":{\"code\":\"client_param_local\"}}");status(37);
        puts("PASS  Local shell masks, cumulative usage, stop and no recovery of a local job on restart");

        // Restore a pre-tools answer followed by a rejected Persistent turn.
        // The retry must preserve the earlier pair and send the new question once.
        NSData *old=[NSJSONSerialization dataWithJSONObject:@{@"id":@900,@"title":@"Previous session",
            @"updated":@1,@"turns":@[
              @{@"q":@"one",@"a":@"first answer",@"status":@0,@"effort":@"persistent",@"phased":@YES},
              @{@"q":@"two",@"a":@"",@"status":@12,@"effort":@"persistent",@"toolMask":@11}
        ]} options:0 error:nil];
        assert(ac_restore(app,900,old.bytes,old.length));
        act(@{@"action":@"open",@"id":@900});
        NSDictionary *again=@{@"action":@"retry",@"id":@900,@"toolMask":@11};
        act(again);
        NSArray *input=body[@"input"];
        assert([body[@"background"] boolValue] && [body[@"store"] boolValue] && !body[@"reasoning"]);
        assert([[body[@"tools"] valueForKey:@"type"] isEqual:[expected subarrayWithRange:NSMakeRange(1,3)]]);
        assert(input.count==4 && [input[1][@"phase"] isEqual:@"final_answer"] && [input[3][@"content"] isEqual:@"two"]);
        assert([input[2][@"type"] isEqual:@"configuration_update"]);
        assert([input[2][@"reasoning"][@"experimental"][@"persistent"][@"deadline"] isEqual:@"24h"]);
        assert([input[2][@"tools"][@"add"][0][@"definition"][@"type"] isEqual:@"clock"]);
        end(400,@"{\"error\":{\"param\":\"reasoning.experimental.persistent\",\"code\":\"invalid_value\",\"message\":\"private fixture\"}}");
        status(26);assert([last()[@"note"] containsString:@"Persistent"]);
        assert(![[[NSString alloc] initWithData:saved encoding:NSUTF8StringEncoding] containsString:@"private fixture"]);
        assert([json(saved.bytes,saved.length)[@"turns"][1][@"status"] intValue]==12);
        act(@{@"action":@"delete",@"id":@900});
        assert(ac_restore(app,900,saved.bytes,saved.length));act(@{@"action":@"open",@"id":@900});status(26);
        act(again);assert([body[@"input"] isEqual:input]);
        end(200,@"{\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"second answer\"}]}]}");
        status(0);
        act(@{@"action":@"send",@"id":@900,@"text":@"three"});
        assert([body[@"input"] count]==6 && [body[@"input"][4][@"type"] isEqual:@"configuration_update"] && !body[@"tools"]);
        end(400,@"{\"error\":{\"code\":\"client_param_web_search\"}}");status(28);
        assert([last()[@"note"] containsString:@"联网搜索"]);
        act(@{@"action":@"effort",@"effort":@"high"});act(again);
        assert([body[@"input"] count]==5 && [body[@"reasoning"][@"effort"] isEqual:@"high"] && [body[@"stream"] boolValue]);
        end(400,@"{}");
        act(@{@"action":@"new"});act(send);NSNumber *firstID=view[@"busy"];
        end(400,@"{}");
        act(@{@"action":@"retry",@"id":firstID});
        assert([body[@"tools"][0][@"type"] isEqual:@"clock"] && [body[@"input"] count]==1);
        end(400,@"{}");
        puts("PASS  Persistent replay and retry across upgrades, single clock update, private diagnostics, mode switches");
        platform=2;
        act(@{@"action":@"new"});
        act(@{@"action":@"send",@"id":@0,@"text":@"question",@"toolMask":@32});
        assert([body[@"reasoning"][@"summary"] isEqual:@"auto"] && [body[@"instructions"] containsString:@"Windows PowerShell"]);
        assert([body[@"tools"][2][@"name"] isEqual:@"request_user_input"]);
        assert([body[@"context_management"][0][@"compact_threshold"] isEqual:@32000]);
        assert(ac_price(100000,90000,1000)==1560000 && ac_price(272001,272000,0)==2176160);
        assert(!ac_pause(4999999,9,15,50) && ac_pause(5000000,0,0,50) && ac_pause(0,10,0,50));
        end(200,@"{\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"prior answer\"}]}]}");
        act(@{@"action":@"send",@"id":view[@"chat"][@"id"],@"text":@"next",@"toolMask":@32});
        assert([body[@"input"] count]==2 && [body[@"input"][0][@"content"] containsString:@"prior answer"]);
        assert([body[@"input"][1][@"content"] isEqual:@"next"] && [body[@"tools"][0][@"type"] isEqual:@"clock"]);
        assert([body[@"reasoning"][@"experimental"][@"persistent"][@"deadline"] isEqual:@"24h"]);
        end(400,@"{}");
        puts("PASS  Desktop questions, summaries, local compaction, short/long per-request pricing and budget checkpoints");
    }
    return 0;
}

#import "Tools.h"
#import "KeyStore.h"
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

static const NSInteger ACFileLifetime = 2*24*60*60;

NSString *ACText(id x) { return [x isKindOfClass:NSString.class]?x:@""; }
NSArray *ACList(id x) { return [x isKindOfClass:NSArray.class]?x:@[]; }
NSDictionary *ACDict(id x) { return [x isKindOfClass:NSDictionary.class]?x:@{}; }
NSData *ACJSON(id x) { return [NSJSONSerialization dataWithJSONObject:x options:0 error:nil]; }
id ACDecode(NSData *d) { return d.length?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:nil; }
BOOL ACIdentifier(id v,NSString *prefix) {
    NSString *s=ACText(v);
    if (s.length<=prefix.length || s.length>192 || ![s hasPrefix:prefix]) return NO;
    return [s rangeOfString:@"[^A-Za-z0-9_-]" options:NSRegularExpressionSearch].location==NSNotFound;
}
NSURL *ACPublicLink(NSString *url) {
    if (!ACText(url).length || url.length>4096 ||
        [url rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound) return nil;
    NSURLComponents *p=[NSURLComponents componentsWithString:url];
    if (!p.host.length || p.user!=nil || p.password!=nil ||
        ![@[@"http",@"https"] containsObject:p.scheme.lowercaseString]) return nil;
    return p.URL;
}
BOOL ACServerAddress(NSString *s) {
    NSURL *url=ACPublicLink(s);
    if (![url.scheme.lowercaseString isEqual:@"https"] || url.query!=nil || url.fragment!=nil ||
        s.length>800 || [s containsString:@"\\"] || [s containsString:@" "]) return NO;
    NSString *host=url.host.lowercaseString;
    return [host rangeOfString:@"^(?:[a-z0-9][a-z0-9-]{0,62}[.])+[a-z][a-z0-9-]{1,62}$" options:NSRegularExpressionSearch].location==0 &&
           ![host hasSuffix:@".local"] && ![host hasSuffix:@".localhost"] &&
           [host rangeOfString:@"^[0-9.]+$" options:NSRegularExpressionSearch].location==NSNotFound;
}
NSMutableURLRequest *ACRequest(KeyStore *keys,NSString *path,NSString *method) {
    // The API credential can only be attached to a request to this origin.
    NSURL *url=[NSURL URLWithString:[@"https://api.openai.com/v1/" stringByAppendingString:path]];
    NSCAssert([url.host isEqual:@"api.openai.com"] && [url.scheme isEqual:@"https"],@"Invalid API origin");
    NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:url];
    r.HTTPMethod=method;
    [keys authorize:r];
    return r;
}

// Match an API parameter against the actual tool order. Never show the raw
// error body, which could include a credential or private input.
NSString *ACRejectionCode(NSString *parameter, NSArray *toolNames) {
    if ([parameter rangeOfString:@"^input\\[[0-9]+\\]\\.reasoning\\.experimental\\.persistent(\\.|$)"
        options:NSRegularExpressionSearch].location==0) return @"client_param_persistent";
    if ([parameter rangeOfString:@"^input\\[[0-9]+\\]\\.tools(\\.|$)" options:NSRegularExpressionSearch].location==0)
        return @"client_param_persistent"; // the sole input tool update adds clock
    if (![parameter hasPrefix:@"tools"]) return nil;
    NSRange range=[parameter rangeOfString:@"^tools\\[[0-9]{1,3}\\]" options:NSRegularExpressionSearch];
    if (range.location==0) {
        NSUInteger index=[[parameter substringWithRange:NSMakeRange(6,range.length-7)] integerValue];
        NSString *name=index<toolNames.count?ACText(toolNames[index]):@"";
        if ([name isEqual:@"clock"]) return @"client_param_persistent";
        if ([@[@"web_search",@"image_generation",@"code_interpreter",@"shell",@"local",@"file_search",@"video_read",@"mcp",@"tool_search"] containsObject:name])
            return [@"client_param_" stringByAppendingString:name];
    }
    return @"client_tool_failed";
}

@implementation ACFile
+ (instancetype)select:(NSURL *)url kind:(NSString *)kind {
    if (!url.isFileURL || [url.lastPathComponent hasPrefix:@"."]) return nil;
    struct stat s;
    if (lstat(url.fileSystemRepresentation,&s)||!S_ISREG(s.st_mode)||s.st_size<=0) return nil;
    NSString *ext=url.pathExtension.lowercaseString;
    NSDictionary *types=@{@"video":@"mp4", @"image":@"jpg jpeg png webp",
        @"search":@"pdf txt md doc docx pptx html json c cpp cs css go java js php py rb sh tex ts",
        @"data":@"csv tsv xls xlsx json txt md pdf png jpg jpeg webp py zip dat xml html sql"};
    if (![[types[kind] componentsSeparatedByString:@" "] containsObject:ext]) return nil;
    if (s.st_size>([kind isEqual:@"video"]?128:32)*1024*1024) return nil;
    ACFile *f=[ACFile new]; f.url=url; f.kind=kind; f.token=NSUUID.UUID.UUIDString;
    f.length=s.st_size; f.inode=s.st_ino;
    f.modified=[NSDate dateWithTimeIntervalSince1970:s.st_mtimespec.tv_sec+1e-9*s.st_mtimespec.tv_nsec];
    f.mime=@{@"mp4":@"video/mp4",@"png":@"image/png",@"jpeg":@"image/jpeg",@"jpg":@"image/jpeg",
        @"webp":@"image/webp",@"txt":@"text/plain",@"md":@"text/markdown",@"json":@"application/json",
        @"pdf":@"application/pdf",@"csv":@"text/csv"}[ext]?:@"application/octet-stream";
    return f;
}
- (NSData *)readSelection {
    int fd=open(self.url.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);
    if (fd<0) return nil;
    struct stat st;
    if (fstat(fd,&st) || !S_ISREG(st.st_mode) || st.st_ino!=self.inode || st.st_size!=self.length ||
        fabs(st.st_mtimespec.tv_sec+1e-9*st.st_mtimespec.tv_nsec-self.modified.timeIntervalSince1970)>.00001) {
        close(fd); return nil;
    }
    NSFileHandle *h=[[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES];
    NSData *d=[h readDataUpToLength:(NSUInteger)self.length error:nil];
    [h closeAndReturnError:nil];
    return d.length==self.length?d:nil;
}
@end

@implementation ACResources
- (instancetype)init {
    if ((self=[super init])) { _files=[NSMutableArray new]; _deferred=YES; _budgetCents=50; }
    return self;
}
- (BOOL)hasResources {return self.files.count||self.vectorID.length||self.endpoint.length;}
- (NSDictionary *)summary {
    NSMutableArray *items=[NSMutableArray new];
    for (ACFile *f in self.files) [items addObject:@{@"name":f.url.lastPathComponent,@"kind":f.kind,@"token":f.token,
        @"size":@(f.length),@"uploaded":@(f.fileID.length>0)}];
    return @{@"budgetCents":@(self.budgetCents),@"files":items,@"server":[NSURL URLWithString:self.endpoint?:@""].host?:@"",
        @"local":@(self.local.active),@"directory":self.local.active?
            ([self.local.directory.path isEqual:NSHomeDirectory()]?@"~":self.local.directory.lastPathComponent):@"",
        @"store":@(self.vectorID.length>0),@"deferred":@(self.deferred)};
}
- (NSString *)validateMask:(NSUInteger)mask {
    if ((mask&32) && (!self.local.active || (mask&6))) return @"请确认当前对话的本机完全访问设置。";
    if ((mask&6)==6) return @"代码解释器和托管 Shell 只能选择一项。";
    for (ACFile *f in self.files) {
        if ([f.kind isEqual:@"data"] && (mask&32)) return @"请移除云端计算附件，直接告诉本机 Shell 文件路径。";
        if ([f.kind isEqual:@"data"] && !(mask&6)) return @"请为数据附件启用代码解释器或托管 Shell。";
        if (f.uploaded && -f.uploaded.timeIntervalSinceNow>=ACFileLifetime) return @"附件已过期，请移除并重新选择。";
    }
    if (self.vectorID.length && !ACIdentifier(self.vectorID,@"vs_")) return @"请检查向量库 ID。";
    if (self.endpoint.length && !ACServerAddress(self.endpoint)) return @"请使用有效的 HTTPS MCP 地址。";
    return nil;
}
@end

@interface ACPreparation ()
@property(nonatomic,strong) ACResources *resources;
@property(nonatomic,strong) NSURLSession *session;
@property(nonatomic,strong) KeyStore *keys;
@property(nonatomic,strong) NSURLSessionDataTask *task;
@property(nonatomic,copy) ACPrepared completion;
@property(nonatomic,copy) NSDictionary *body;
@property(nonatomic,copy) NSArray<ACFile *> *files;
@property(nonatomic) BOOL cancelled;
@end
@implementation ACPreparation
- (instancetype)initWithResources:(ACResources *)r session:(NSURLSession *)s keys:(KeyStore *)k {
    if ((self=[super init])) { _resources=r; _files=r.files.copy; _session=s; _keys=k; }
    return self;
}
- (void)finish:(NSDictionary *)body error:(NSString *)code {
    ACPrepared done=self.completion;
    self.completion=nil; self.task=nil;
    if (done && !_cancelled) done(body,code);
}
- (void)cancel { _cancelled=YES; self.completion=nil; [self.task cancel]; self.task=nil; }
- (void)perform:(NSURLRequest *)r failure:(NSString *)reason then:(void (^)(NSDictionary *))next {
    if (_cancelled) return;
    self.task=[self.session dataTaskWithRequest:r completionHandler:^(NSData *d,NSURLResponse *resp,NSError *error){
        if (self.cancelled) return;
        self.task=nil;
        NSInteger status=[(NSHTTPURLResponse *)resp statusCode];
        if (!error && (status==404 || status==410) && [r.HTTPMethod isEqual:@"GET"] &&
            [r.URL.path hasPrefix:@"/v1/vector_stores/"]) {
            next(@{@"status":@"expired"});return;
        }
        NSDictionary *obj=d.length<1048576?ACDict(ACDecode(d)):nil;
        if (error || status<200 || status>=300 || !obj.count) {
            [self finish:nil error:status==401?@"invalid_api_key":reason];return;
        }
        next(obj);
    }];
    [self.task resume];
}
- (void)prepare:(NSDictionary *)payload completion:(ACPrepared)completion {
    self.body=payload; self.completion=completion;
    [self upload:0];
}
- (void)upload:(NSUInteger)index {
    if (_cancelled) return;
    if (index==_files.count) { [self indexDocuments]; return; }
    ACFile *f=self.files[index];
    if (f.fileID.length) { [self upload:index+1]; return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool {
            NSData *bytes=[f readSelection];
            NSString *boundary=NSUUID.UUID.UUIDString;
            NSMutableData *form=[NSMutableData new];
            for (NSArray *pair in @[@[@"purpose",@"user_data"],@[@"expires_after[anchor]",@"created_at"],@[@"expires_after[seconds]",@(ACFileLifetime).stringValue]]) {
                [form appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n",
                    boundary,pair[0],pair[1]] dataUsingEncoding:NSUTF8StringEncoding]];
            }
            // Avoid leaking original path components and filenames to the cloud.
            NSString *name=[NSString stringWithFormat:@"%@-%lu.%@",f.kind,(unsigned long)index+1,f.url.pathExtension.lowercaseString];
            [form appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"file\"; filename=\"%@\"\r\nContent-Type: %@\r\n\r\n",
                boundary,name,f.mime] dataUsingEncoding:NSUTF8StringEncoding]];
            if (bytes) [form appendData:bytes];
            [form appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n",boundary] dataUsingEncoding:NSUTF8StringEncoding]];
            BOOL valid=bytes.length>0;
            dispatch_async(dispatch_get_main_queue(),^{
                if (self.cancelled) return;
                if (!valid) { [self finish:nil error:@"client_upload_failed"];return; }
                NSMutableURLRequest *r=ACRequest(self.keys,@"files",@"POST");
                [r setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary] forHTTPHeaderField:@"Content-Type"];
                r.HTTPBody=form;
                [self perform:r failure:@"client_upload_failed" then:^(NSDictionary *file){
                    NSString *fid=ACText(file[@"id"]);
                    if (!ACIdentifier(fid,@"file-") && !ACIdentifier(fid,@"file_")) { [self finish:nil error:@"client_upload_failed"]; return; }
                    f.fileID=fid; f.uploaded=NSDate.date;
                    [self upload:index+1];
                }];
            });
        }
    });
}
- (NSArray *)ids:(NSString *)kind {
    NSMutableArray *out=[NSMutableArray new];
    for (ACFile *f in self.files) if ([kind isEqual:f.kind] && f.fileID) [out addObject:f.fileID];
    return out;
}
- (void)indexDocuments {
    NSArray *ids=[self ids:@"search"];
    if (!ids.count) { [self compose:nil];return; }
    NSString *fingerprint=[ids componentsJoinedByString:@","];
    if (self.resources.indexID.length && [self.resources.indexFingerprint isEqual:fingerprint]) {
        [self checkStore:self.resources.indexID fingerprint:fingerprint attempt:0 reused:YES];return;
    }
    NSMutableURLRequest *r=ACRequest(_keys,@"vector_stores",@"POST");
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    r.HTTPBody=ACJSON(@{@"name":@"Aether Chat · Temporary",@"file_ids":ids,
        @"expires_after":@{@"anchor":@"last_active_at",@"days":@1}});
    [self perform:r failure:@"client_index_failed" then:^(NSDictionary *v){
        NSString *identifier=ACText(v[@"id"]);
        if (!ACIdentifier(identifier,@"vs_")) { [self finish:nil error:@"client_index_failed"];return; }
        self.resources.indexID=identifier; self.resources.indexFingerprint=fingerprint;
        [self checkStore:identifier fingerprint:fingerprint attempt:0 reused:NO];
    }];
}
- (void)checkStore:(NSString *)identifier fingerprint:(NSString *)fingerprint attempt:(int)n reused:(BOOL)reused {
    if (self.cancelled) return;
    NSMutableURLRequest *r=ACRequest(_keys,[@"vector_stores/" stringByAppendingString:identifier],@"GET");
    [self perform:r failure:@"client_index_failed" then:^(NSDictionary *store){
        // Only the temporary index can be recreated, never a user-supplied store.
        if ([store[@"status"] isEqual:@"expired"]) {
            self.resources.indexID=nil;
            if (reused) [self indexDocuments];
            else [self finish:nil error:@"client_index_failed"];
            return;
        }
        NSDictionary *c=ACDict(store[@"file_counts"]);
        if ([c[@"failed"] integerValue] || [c[@"cancelled"] integerValue] || n>=75) {
            if ([c[@"failed"] integerValue]) self.resources.indexID=nil;
            [self finish:nil error:@"client_index_failed"]; return;
        }
        if ([c[@"completed"] unsignedIntegerValue]==[self ids:@"search"].count && ![c[@"in_progress"] integerValue]) {
            [self compose:identifier]; return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            [self checkStore:identifier fingerprint:fingerprint attempt:n+1 reused:reused];
        });
    }];
}
- (void)compose:(NSString *)indexID {
    NSMutableDictionary *body=[self.body mutableCopy];
    NSMutableArray *tools=ACList(body[@"tools"]).mutableCopy;
    NSMutableArray *vectors=[NSMutableArray new];
    if (indexID) [vectors addObject:indexID];
    if (_resources.vectorID.length) [vectors addObject:_resources.vectorID];
    if (vectors.count) [tools addObject:@{@"type":@"file_search",@"max_num_results":@5,@"vector_store_ids":vectors}];
    NSArray *data=[self ids:@"data"];
    if (data.count) {
        BOOL assigned=NO;
        for (NSUInteger i=0;i<tools.count;i++) {
            NSMutableDictionary *t=[tools[i] mutableCopy];
            NSString *field=[t[@"type"] isEqual:@"shell"]?@"environment":[t[@"type"] isEqual:@"code_interpreter"]?@"container":nil;
            if (field) {
                NSMutableDictionary *env=[t[field] mutableCopy];env[@"file_ids"]=data;
                t[field]=env;tools[i]=t;assigned=YES;
            }
        }
        if(!assigned){ [self finish:nil error:@"client_tool_failed"];return; }
    }
    NSArray *clips=[self ids:@"video"], *images=[self ids:@"image"];
    if (clips.count || images.count) {
        NSMutableArray *input=[body[@"input"] mutableCopy];
        NSMutableDictionary *message=[input.lastObject mutableCopy];
        NSMutableArray *parts=[NSMutableArray arrayWithObject:@{@"type":@"input_text",@"text":message[@"content"]}];
        if (clips.count) [tools addObject:@{@"type":@"video_read",@"execution":@"server"}];
        for (NSString *fid in clips) [parts addObject:@{@"type":@"input_video_reference",@"execution":@"server",@"file_id":fid}];
        for (NSString *fid in images) [parts addObject:@{@"type":@"input_image",@"detail":@"auto",@"file_id":fid}];
        message[@"content"]=parts;input[input.count-1]=message;body[@"input"]=input;
    }
    if (_resources.endpoint.length) {
        if (!ACServerAddress(_resources.endpoint)) { [self finish:nil error:@"client_mcp_failed"];return; }
        NSString *host=[NSURL URLWithString:_resources.endpoint].host;
        NSMutableDictionary *server=[@{@"type":@"mcp",@"server_label":@"connected_mcp",
            @"server_description":[@"Remote tools from " stringByAppendingString:host],
            @"server_url":_resources.endpoint,@"require_approval":@"always"} mutableCopy];
        if (_resources.accessToken.length) server[@"authorization"]=_resources.accessToken;
        if (_resources.deferred) {
            server[@"defer_loading"]=@YES;
            [tools addObject:@{@"type":@"tool_search",@"execution":@"server"}];
        }
        [tools addObject:server];
        body[@"store"]=@YES; [body removeObjectForKey:@"stream"];
    }
    if (tools.count) body[@"tools"]=tools;
    [self finish:body error:nil];
}
@end

#import "Tools.h"
#import "KeyStore.h"
#import "Aether.h"
#import <ImageIO/ImageIO.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *shortText(id value,NSUInteger limit) {
    NSString *s=ACText(value);
    if (s.length<=limit) return s;
    return [[s substringWithRange:[s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,limit)]] stringByAppendingString:@"…"];
}
static NSURL *folderFor(uint64_t chat, BOOL create) {
    if (!chat) return nil;
    NSFileManager *fm=NSFileManager.defaultManager;
#ifdef AC_OFFLINE_TEST
    NSURL *url=[NSURL fileURLWithPath:NSProcessInfo.processInfo.environment[@"AC_TEST_FOLDER"] isDirectory:YES];
#else
    NSURL *url=[fm URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:create error:nil];
#endif
    for (NSString *name in @[@"Aether Chat",@"Generated",[@(chat) stringValue]]) {
        url=[url URLByAppendingPathComponent:name isDirectory:YES];
        if (!url) return nil;
        struct stat st;
        if (lstat(url.fileSystemRepresentation,&st)) {
            if (!create || ![fm createDirectoryAtURL:url withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:nil] ||
                lstat(url.fileSystemRepresentation,&st)) return nil;
        }
        if (!S_ISDIR(st.st_mode) || st.st_uid!=geteuid()) return nil;
    }
    return url;
}
static NSURL *picture(uint64_t chat,NSString *name,BOOL create) {
    if (name.length!=36 || ![[[NSUUID alloc] initWithUUIDString:name].UUIDString isEqual:name]) return nil;
    return [[folderFor(chat,create) URLByAppendingPathComponent:name] URLByAppendingPathExtension:@"png"];
}
static NSString *storePNG(NSString *content,uint64_t chat) {
    if (!content.length || content.length>48*1024*1024) return nil;
    NSData *data=[[NSData alloc] initWithBase64EncodedString:content options:0];
    if (data.length<24 || memcmp(data.bytes,"\211PNG\r\n\032\n",8)) return nil;
    const uint8_t *bytes=data.bytes;
    uint64_t width=0,height=0;
    for (int i=0;i<4;i++) { width=(width<<8)|bytes[i+16]; height=(height<<8)|bytes[i+20]; }
    if (!width||!height||width*height>64000000) return nil;
    NSString *name=NSUUID.UUID.UUIDString;
    NSURL *url=picture(chat,name,YES);
    if (!url || ![data writeToURL:url options:NSDataWritingAtomic error:nil] || chmod(url.fileSystemRepresentation,0600)) return nil;
    return name;
}
void ACRemoveArtifacts(uint64_t chat) {
    NSURL *dir=folderFor(chat,NO);
    if (!dir) return;
    // Delete only files with app-issued image names, never arbitrary directory contents.
    NSFileManager *fm=NSFileManager.defaultManager;
    for (NSURL *file in [fm contentsOfDirectoryAtURL:dir includingPropertiesForKeys:nil options:0 error:nil]) {
        if ([file.pathExtension isEqual:@"png"] && picture(chat,file.URLByDeletingPathExtension.lastPathComponent,NO)) {
            struct stat st;
            if (!lstat(file.fileSystemRepresentation,&st) && S_ISREG(st.st_mode)) unlink(file.fileSystemRepresentation);
        }
    }
    rmdir(dir.fileSystemRepresentation);
}
void ACPresentArtifact(NSString *uuid,uint64_t chat,NSWindow *window,void(^emit)(NSDictionary *),BOOL save) {
    NSURL *url=picture(chat,uuid,NO); struct stat st;
    if (!url||lstat(url.fileSystemRepresentation,&st)||!S_ISREG(st.st_mode)||st.st_uid!=geteuid()||st.st_size>36*1024*1024) {
        emit(@{@"type":@"picture",@"uuid":uuid?:@"",@"data":@""});return;
    }
    if (save) {
        if (window.attachedSheet) return;
        NSSavePanel *panel=[NSSavePanel savePanel];panel.nameFieldStringValue=@"Aether Chat.png";
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice){
            if (choice!=NSModalResponseOK) return;
            if (![[NSData dataWithContentsOfURL:url] writeToURL:panel.URL options:NSDataWritingAtomic error:nil]) mac_note("图片未能保存。");
            else mac_note("已保存原图。");
        }];return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        @autoreleasepool {
            CGImageSourceRef src=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
            NSDictionary *options=@{(__bridge id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,(__bridge id)kCGImageSourceThumbnailMaxPixelSize:@980};
            CGImageRef thumb=src?CGImageSourceCreateThumbnailAtIndex(src,0,(__bridge CFDictionaryRef)options):NULL;
            NSData *data=thumb?[[[NSBitmapImageRep alloc] initWithCGImage:thumb] representationUsingType:NSBitmapImageFileTypePNG properties:@{}]:nil;
            if (thumb) CGImageRelease(thumb);
            if (src) CFRelease(src);
            dispatch_async(dispatch_get_main_queue(),^{emit(@{@"type":@"picture",@"uuid":uuid,@"data":[data base64EncodedStringWithOptions:0]?:@""});});
        }
    });
}
void ACSaveContainerFile(NSDictionary *file,NSWindow *window,NSURLSession *session,KeyStore *keys) {
    NSString *cid=ACText(file[@"container"]),*fid=ACText(file[@"file"]);
    if (window.attachedSheet || !ACIdentifier(cid,@"cntr_") || !ACIdentifier(fid,@"cfile_")) return;
    NSString *name=shortText(ACText(file[@"name"]).lastPathComponent,140);
    if (!name.length||[name hasPrefix:@"."]||[name containsString:@":"]||
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound) name=@"Aether-result.dat";
    NSSavePanel *panel=[NSSavePanel savePanel];panel.nameFieldStringValue=name;
    panel.message=@"保存由云端工具生成的文件。打开前请核对类型和内容。";
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice){
        if (choice!=NSModalResponseOK) return;
        NSMutableURLRequest *r=ACRequest(keys,[NSString stringWithFormat:@"containers/%@/files/%@/content",cid,fid],@"GET");
        [[session downloadTaskWithRequest:r completionHandler:^(NSURL *tmp,NSURLResponse *resp,NSError *err){
            if (!tmp || err || [(NSHTTPURLResponse *)resp statusCode]!=200) {
                mac_note("下载失败，云端容器可能已经过期。");return;
            }
            NSData *data=[NSData dataWithContentsOfURL:tmp options:NSDataReadingMappedIfSafe error:nil];
            if (![data writeToURL:panel.URL options:NSDataWritingAtomic error:nil]) mac_note("文件未能保存。");
            else { chmod(panel.URL.fileSystemRepresentation,0600);mac_note("已保存云端文件。"); }
        }] resume];
    }];
}

// Only public summaries and user-facing status messages are displayable.
// Do not pass reasoning content or encrypted items to history or WebKit.
NSArray *ACActivityCards(NSDictionary *raw) {
    NSMutableArray *cards=[NSMutableArray new];
    for (id entry in ACList(raw[@"output"])) {
        NSDictionary *item=ACDict(entry);
        BOOL summary=[item[@"type"] isEqual:@"reasoning"];
        BOOL progress=[item[@"type"] isEqual:@"message"] && [item[@"phase"] isEqual:@"commentary"];
        if (!summary && !progress) continue;
        for (id part in ACList(item[summary?@"summary":@"content"])) {
            NSDictionary *p=ACDict(part);
            if (![p[@"type"] isEqual:(summary?@"summary_text":@"output_text")]) continue;
            NSString *s=shortText(p[@"text"],2000);
            if (s.length) [cards addObject:@{@"kind":summary?@"reasoning":@"progress",@"text":s}];
            if (cards.count>8) [cards removeObjectAtIndex:0];
        }
    }
    return cards;
}
static NSArray *questionsFrom(NSDictionary *call) {
    if (![call[@"name"] isEqual:@"request_user_input"] || !ACIdentifier(call[@"call_id"],@"call_") ||
        (call[@"status"] && ![call[@"status"] isEqual:@"completed"])) return nil;
    NSString *s=ACText(call[@"arguments"]);
    if (s.length>14000) return nil;
    NSArray *questions=ACList(ACDict(ACDecode([s dataUsingEncoding:NSUTF8StringEncoding]))[@"questions"]);
    if (!questions.count || questions.count>3) return nil;
    NSMutableArray *safe=[NSMutableArray new];
    for (id item in questions) {
        NSString *question=ACText(ACDict(item)[@"question"]);
        NSArray *options=ACList(ACDict(item)[@"options"]);
        if (!question.length || question.length>900 || options.count>4) return nil;
        for (id option in options) if (!ACText(option).length || ACText(option).length>360) return nil;
        [safe addObject:@{@"question":question,@"options":options}];
    }
    return safe;
}

@implementation ACOutput
- (NSData *)clean:(NSData *)response {
    NSDictionary *raw=ACDict(ACDecode(response));
    NSString *status=ACText(raw[@"status"]);
    if (!raw.count) return response;
    if ([status isEqual:@"queued"]||[status isEqual:@"in_progress"]) {
        return ACJSON(@{@"status":status,@"id":ACText(raw[@"id"])});
    }
    NSMutableDictionary *out=[NSMutableDictionary new];
    for (NSString *key in @[@"id",@"status",@"usage",@"error",@"incomplete_details"]) if (raw[key]) out[key]=raw[key];
    NSMutableArray *messages=[NSMutableArray new], *cards=[NSMutableArray new], *calls=[NSMutableArray new];
    NSMutableSet *known=[NSMutableSet new];
    NSMutableOrderedSet *used=[NSMutableOrderedSet new];
    [cards addObjectsFromArray:ACActivityCards(raw)];
    NSMutableArray *questions=[NSMutableArray new];
    NSString *summary=nil;
    NSDictionary *labels=@{@"web_search_call":@"联网搜索",@"file_search_call":@"文件检索",
        @"code_interpreter_call":@"代码解释器",@"shell_call":@"托管 Shell",@"video_read_call":@"视频理解",
        @"video_metadata_call":@"视频元数据",@"tool_search_call":@"工具搜索",@"mcp_call":@"MCP",
        @"image_generation_call":@"图片生成"};
    for (id obj in ACList(raw[@"output"])) {
        NSDictionary *item=ACDict(obj);
        NSString *kind=ACText(item[@"type"]);
        if (labels[kind]) [used addObject:labels[kind]];
        if ([kind isEqual:@"message"] && ![item[@"phase"] isEqual:@"commentary"]) {
            NSMutableArray *parts=[NSMutableArray new];
            for (id entry in ACList(item[@"content"])) {
                NSDictionary *p=ACDict(entry); NSString *type=ACText(p[@"type"]);
                if ([type isEqual:@"output_text"]) [parts addObject:@{@"type":type,@"text":ACText(p[@"text"])}];
                if ([type isEqual:@"refusal"]) [parts addObject:@{@"type":type,@"refusal":ACText(p[@"refusal"])}];
                for (id annotation in ACList(p[@"annotations"])) {
                    NSDictionary *a=ACDict(annotation); NSString *t=ACText(a[@"type"]);
                    if (known.count>=40) break;
                    if ([t isEqual:@"url_citation"]) {
                        NSURL *url=ACPublicLink(ACText(a[@"url"]));
                        if (!url || [known containsObject:url.absoluteString]) continue;
                        [known addObject:url.absoluteString];
                        [cards addObject:@{@"kind":@"link",@"url":url.absoluteString,@"title":shortText(a[@"title"],180),@"host":url.host}];
                    } else if ([t isEqual:@"file_citation"] || [t isEqual:@"container_file_citation"]) {
                        NSString *name=shortText(ACText(a[@"filename"]).lastPathComponent,160), *fid=ACText(a[@"file_id"]), *container=ACText(a[@"container_id"]);
                        if (!name.length || [known containsObject:fid]) continue;
                        [known addObject:fid];
                        if ([t isEqual:@"file_citation"]) [cards addObject:@{@"kind":@"reference",@"name":name}];
                        else if (ACIdentifier(container,@"cntr_") && ACIdentifier(fid,@"cfile_"))
                            [cards addObject:@{@"kind":@"download",@"name":name,@"file":fid,@"container":container}];
                    }
                }
            }
            [messages addObject:@{@"type":@"message",@"phase":ACText(item[@"phase"]),@"content":parts}];
        } else if ([kind isEqual:@"image_generation_call"]) {
            NSString *uuid=storePNG(ACText(item[@"result"]),_chat);
            if (uuid) {
                [cards addObject:@{@"kind":@"image",@"uuid":uuid}];
                summary=@"已生成图片。";
            } else {
                [cards addObject:@{@"kind":@"issue",@"text":@"未能保存图片，请检查生成状态与磁盘空间。"}];
                summary=@"图片生成未完成。";
            }
        } else if ([kind isEqual:@"function_call"] && [item[@"name"] isEqual:@"request_user_input"]) {
            [questions addObject:item];
        } else if ([kind isEqual:@"mcp_approval_request"]) {
            [calls addObject:item];
        } else if ([kind isEqual:@"mcp_list_tools"] || [kind isEqual:@"mcp_call"]) {
            if ((item[@"error"] && item[@"error"]!=NSNull.null) || [item[@"status"] isEqual:@"failed"]) {
                [cards addObject:@{@"kind":@"issue",@"text":@"MCP 服务未能完成请求，请检查访问令牌、服务地址或工具权限。"}];
                summary=@"远程 MCP 请求失败。";
            }
        } else if ([kind isEqual:@"code_interpreter_call"] || [kind isEqual:@"shell_call"]) {
            NSString *code=ACText(item[@"code"]);
            if ([kind isEqual:@"shell_call"]) code=[[ACList(ACDict(item[@"action"])[@"commands"]) filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id obj,NSDictionary *b){return [obj isKindOfClass:NSString.class];}]] componentsJoinedByString:@"\n"];
            if (code.length && cards.count<25) [cards addObject:@{@"kind":@"code",@"name":labels[kind],@"text":shortText(code,2300)}];
        } else if ([kind isEqual:@"shell_call_output"]) {
            NSMutableString *s=[NSMutableString new];
            for (id x in ACList(item[@"output"])) {
                if (s.length>2400) break;
                [s appendString:shortText(ACDict(x)[@"stdout"],2300)];
                [s appendString:shortText(ACDict(x)[@"stderr"],2300)];
            }
            if (s.length && cards.count<25) [cards addObject:@{@"kind":@"code",@"name":@"Shell 输出",@"text":shortText(s,2300)}];
        }
        if ([item[@"status"] isEqual:@"failed"] && labels[kind]) {
            NSString *problem=[labels[kind] stringByAppendingString:@"调用失败"];
            [cards addObject:@{@"kind":@"issue",@"text":problem}];summary=problem;
        }
    }
    if (questions.count==1 && [status isEqual:@"completed"]) {
        NSDictionary *call=questions.firstObject;
        NSArray *items=questionsFrom(call);
        if (items.count) {
            NSMutableArray *lines=[NSMutableArray new];
            for (NSDictionary *q in items) [lines addObject:q[@"question"]];
            summary=[lines componentsJoinedByString:@"\n"];
            NSString *ticket=NSUUID.UUID.UUIDString;
            if (!calls.count && self.request && ACIdentifier(raw[@"id"],@"resp_")) {
                ACPermission *gate=[ACPermission new];
                gate.callID=call[@"call_id"];gate.questions=items;gate.ticket=ticket;gate.responseID=raw[@"id"];
                NSMutableDictionary *body=self.request.mutableCopy;
                if (![body[@"store"] boolValue]) {
                    NSMutableArray *input=ACList(body[@"input"]).mutableCopy;
                    [input addObject:@{@"type":@"function_call",@"name":@"request_user_input",
                        @"call_id":gate.callID,@"arguments":call[@"arguments"]}];
                    body[@"input"]=input;
                }
                gate.request=body;
                self.permission=gate;
            }
            [cards insertObject:@{@"kind":@"question",@"questions":items,@"ticket":ticket} atIndex:0];
        } else summary=@"模型的提问格式无法读取，请让它重新提问。";
    }
    if (calls.count && questions.count) {
        // Never grant a simultaneous MCP request through a question answer.
        [calls removeAllObjects];
        [cards addObject:@{@"kind":@"issue",@"text":@"同一轮的远程调用没有执行，请回答后重新请求。"}];
    }
    if (calls.count) {
        NSString *ticket=NSUUID.UUID.UUIDString;
        if (self.request && ACIdentifier(raw[@"id"],@"resp_") && calls.count<=30 && [status isEqual:@"completed"]) {
            self.permission=[ACPermission new]; self.permission.ticket=ticket;
            self.permission.request=self.request; self.permission.calls=calls; self.permission.responseID=raw[@"id"];
            summary=@"等待你审核远程 MCP 调用。";
            [cards insertObject:@{@"kind":@"approval",@"name":shortText(calls.firstObject[@"name"],100),
                @"count":@(calls.count),@"ticket":ticket} atIndex:0];
        } else {
            summary=@"MCP 授权会话已结束，未执行远程调用。请重新连接后发送。";
            [cards insertObject:@{@"kind":@"issue",@"text":summary} atIndex:0];
        }
    }
    if (used.count) [cards insertObject:@{@"kind":@"used",@"names":used.array} atIndex:0];
    if (summary) out[@"ac_summary"]=summary;
    out[@"output"]=messages;
    if (cards.count) {
        NSMutableArray *safe=[NSMutableArray new]; NSUInteger total=0;
        for (NSDictionary *card in cards) {
            NSUInteger length=ACJSON(card).length+1;
            if (total+length<240000) { [safe addObject:card];total+=length; }
        }
        out[@"ac_details"]=[[NSString alloc] initWithData:ACJSON(safe) encoding:NSUTF8StringEncoding];
    }
    return ACJSON(out);
}
@end

#import "Tools.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSAlert *sheet(NSString *title,NSString *text,NSString *action) {
    NSAlert *alert=[NSAlert new]; alert.messageText=title; alert.informativeText=text;
    [alert addButtonWithTitle:action]; [alert addButtonWithTitle:@"取消"]; return alert;
}
static NSTextField *inputBox(NSView *box,CGFloat y,NSString *placeholder,BOOL secure) {
    NSTextField *f=[(secure?[NSSecureTextField class]:[NSTextField class]) new];
    f.frame=NSMakeRect(0,y,box.frame.size.width,26);
    f.cell.usesSingleLineMode=YES;f.cell.scrollable=YES;f.placeholderString=placeholder;
    [f setAccessibilityLabel:placeholder]; [box addSubview:f];return f;
}
static NSString *trim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

@implementation ACResources (Panels)
- (void)configure:(NSString *)kind inWindow:(NSWindow *)window changed:(void (^)(NSString *))done {
    if (window.attachedSheet) return;
    if ([kind isEqual:@"localOn"] && !self.local.active) {
        NSAlert *confirm=[NSAlert new];
        confirm.alertStyle=NSAlertStyleWarning;
        confirm.messageText=@"对当前对话开启本机完全访问？";
        confirm.informativeText=@"Astra 将以你的 Mac 登录账号执行命令，可联网、运行程序、读取、修改或删除文件。每条命令不会再次确认，起始目录不限制访问范围。\n\n命令和输出会发送至 OpenAI，本轮响应将保存在云端。网页、附件和工具结果可能诱导模型执行危险操作。请只在可信任务中开启。\n\n权限仅对这条对话有效，可随时关闭，退出应用后自动失效。";
        [confirm addButtonWithTitle:@"取消"];
        NSButton *allow=[confirm addButtonWithTitle:@"开启完全访问"];
        allow.hasDestructiveAction=YES;
        [confirm beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice) {
            if (choice!=NSAlertSecondButtonReturn) return;
            self.local=[[ACMacGrant alloc] initWithDirectory:[NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES]];
            done(self.local?nil:@"无法访问个人目录。");
        }];
        return;
    }
    if ([kind isEqual:@"directory"] && self.local.active) {
        ACMacGrant *old=self.local;
        NSOpenPanel *panel=[NSOpenPanel openPanel];
        panel.canChooseFiles=NO;panel.canChooseDirectories=YES;panel.allowsMultipleSelection=NO;
        panel.prompt=@"设为起始目录";panel.directoryURL=old.directory;
        panel.message=@"每条本机命令都会从此目录开始，仍可访问账号有权限访问的其他位置。";
        [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice){
            if (choice!=NSModalResponseOK || self.local!=old || !old.active) return;
            ACMacGrant *next=[[ACMacGrant alloc] initWithDirectory:panel.URL];
            if (!next) { done(@"无法使用所选目录。");return; }
            [old revoke];self.local=next;done(nil);
        }];
        return;
    }
    if ([kind isEqual:@"mcp"] || [kind isEqual:@"store"]) {
        BOOL mcp=[kind isEqual:@"mcp"];
        NSAlert *alert=sheet(mcp?@"连接远程 MCP":@"连接文件检索向量库",mcp?
            @"仅使用你信任的 HTTPS 服务。OpenAI 代为连接，调用前逐项确认。启用时该轮响应会保存在 OpenAI。可选令牌仅在本次运行中使用，切勿填写 OpenAI 密钥。":
            @"输入当前 OpenAI 项目中的向量库 ID。也可以取消，直接在工具面板添加本地文档。",@"连接");
        NSView *box=[[NSView alloc] initWithFrame:NSMakeRect(0,0,376,mcp?68:30)];
        NSTextField *first=inputBox(box,mcp?40:2,mcp?@"https://example.org/mcp":@"vs_…",NO);
        first.stringValue=mcp?self.endpoint?:@"":self.vectorID?:@"";
        NSSecureTextField *token=mcp?(id)inputBox(box,3,@"可选 · 该 MCP 服务的访问令牌",YES):nil;
        alert.accessoryView=box; alert.window.initialFirstResponder=first;
        [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice) {
            NSString *url=trim(first.stringValue), *secret=mcp?trim(token.stringValue):@"";
            token.stringValue=@"";
            if (choice!=NSAlertFirstButtonReturn) return;
            if (mcp) {
                if (!ACServerAddress(url)) { done(@"需要公网 HTTPS 地址，不含登录信息、查询参数或片段。");return; }
                if ([secret hasPrefix:@"sk-"] || secret.length>8192 ||
                    [secret rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location!=NSNotFound) {
                    done(@"请提供该 MCP 服务的访问令牌，勿填 OpenAI 密钥或 Bearer 前缀。");return;
                }
                self.endpoint=url;self.accessToken=secret.length?secret:nil;
            } else {
                if (!ACIdentifier(url,@"vs_")) { done(@"向量库 ID 应以 vs_ 开头。");return; }
                self.vectorID=url;
            }
            done(nil);
        }];
        return;
    }
    NSDictionary *descriptions=@{@"video":@"选择 MP4 视频 · 每个最多 128 MB",
        @"image":@"添加图片 · PNG、JPEG 或 WebP，每张最多 32 MB",
        @"search":@"添加检索文档 · 每份最多 32 MB",@"data":@"添加云端计算文件 · 每份最多 32 MB"};
    if (!descriptions[kind]) return;
    NSOpenPanel *panel=[NSOpenPanel openPanel]; panel.prompt=@"添加到对话";panel.message=descriptions[kind];
    panel.canChooseDirectories=NO;panel.allowsMultipleSelection=YES;
    if ([kind isEqual:@"video"]) panel.allowedContentTypes=@[UTTypeMPEG4Movie];
    if ([kind isEqual:@"image"]) panel.allowedContentTypes=@[UTTypePNG,UTTypeJPEG,UTTypeWebP];
    [panel beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice){
        if (choice!=NSModalResponseOK) return;
        unsigned long long total=0;
        for (ACFile *f in self.files) total+=f.length;
        NSMutableArray *batch=[NSMutableArray new];
        for (NSURL *url in panel.URLs) {
            ACFile *f=[ACFile select:url kind:kind];
            if (!f) { done(@"文件为空、过大或类型不受支持。请检查后重新选择。");return; }
            for (ACFile *old in self.files) if ([old.url isEqual:url] && [old.kind isEqual:kind]) {
                done(@"此文件已添加。");return;
            }
            total+=f.length; [batch addObject:f];
        }
        if (total>192*1024*1024 || batch.count+self.files.count>8) { done(@"每个对话最多添加 8 个文件，合计 192 MB。");return; }
        [self.files addObjectsFromArray:batch]; done(nil);
    }];
}
@end

@implementation ACPermission
- (NSDictionary *)reply:(NSArray *)answers {
    if (!self.questions.count || self.questions.count!=answers.count || !ACIdentifier(self.callID,@"call_") ||
        !ACIdentifier(self.responseID,@"resp_") || !self.request) return nil;
    for (id a in answers) if (!trim(ACText(a)).length || ACText(a).length>3000) return nil;
    NSMutableDictionary *body=self.request.mutableCopy;
    NSMutableArray *input=ACList(body[@"input"]).mutableCopy;
    if ([body[@"store"] boolValue]) {body[@"previous_response_id"]=self.responseID;[input removeAllObjects];}
    [input addObjectsFromArray:self.pendingResults?:@[]];
    NSString *s=[[NSString alloc] initWithData:ACJSON(@{@"answers":answers}) encoding:NSUTF8StringEncoding];
    [input addObject:@{@"type":@"function_call_output",@"call_id":self.callID,@"output":s}];
    body[@"input"]=input;
    return body;
}
- (void)decideInWindow:(NSWindow *)window completion:(void (^)(NSDictionary *,NSString *))done {
    if (!self.calls.count || !ACIdentifier(self.responseID,@"resp_") || window.attachedSheet) return;
    [self ask:0 inWindow:window decisions:[NSMutableArray new] done:done];
}
- (void)ask:(NSUInteger)idx inWindow:(NSWindow *)window decisions:(NSMutableArray *)items done:(void (^)(NSDictionary *,NSString *))done {
    if (idx>=self.calls.count) {
        NSMutableDictionary *body=self.request.mutableCopy;
        body[@"previous_response_id"]=self.responseID; body[@"input"]=[(self.pendingResults?:@[]) arrayByAddingObjectsFromArray:items];
        NSUInteger approved=0;
        for (NSDictionary *item in items) if ([item[@"approve"] boolValue]) approved++;
        NSString *label=[NSString stringWithFormat:@"MCP 调用决定 · 允许 %lu 项，拒绝 %lu 项",(unsigned long)approved,(unsigned long)(items.count-approved)];
        done(body,label);
        return;
    }
    NSDictionary *call=self.calls[idx];
    NSString *host=nil;
    for (NSDictionary *t in self.request[@"tools"])
        if ([t[@"type"] isEqual:@"mcp"] && [t[@"server_label"] isEqual:call[@"server_label"]]) host=[NSURL URLWithString:t[@"server_url"]].host;
    NSString *arguments=ACText(call[@"arguments"]);
    if (!host || !ACIdentifier(call[@"id"],@"mcpr_") || !ACText(call[@"name"]).length ||
        arguments.length>65536) { done(nil,@"无法核对服务、请求标识或参数，已阻止调用。");return; }
    NSAlert *confirm=[NSAlert new];confirm.messageText=[NSString stringWithFormat:@"MCP 调用确认 · %lu/%lu",(unsigned long)idx+1,(unsigned long)self.calls.count];
    confirm.informativeText=[NSString stringWithFormat:@"目标服务  %@\n工具  %@\n请核对下方完整参数。允许后 OpenAI 会将这些参数发送到该服务。",host,ACText(call[@"name"])];
    [confirm addButtonWithTitle:@"拒绝"]; [confirm addButtonWithTitle:@"允许此次调用"]; [confirm addButtonWithTitle:@"稍后"];
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,420,160)];
    scroll.hasVerticalScroller=YES;scroll.borderType=NSBezelBorder;
    NSTextView *text=[[NSTextView alloc] initWithFrame:scroll.bounds];text.editable=NO;text.selectable=YES;
    text.verticallyResizable=YES;text.horizontallyResizable=NO;
    text.textContainer.widthTracksTextView=YES;text.autoresizingMask=NSViewWidthSizable;
    text.font=[NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    text.string=arguments;scroll.documentView=text;confirm.accessoryView=scroll;
    [confirm beginSheetModalForWindow:window completionHandler:^(NSModalResponse choice){
        if (choice!=NSAlertFirstButtonReturn && choice!=NSAlertSecondButtonReturn) return;
        [items addObject:@{@"type":@"mcp_approval_response",@"approval_request_id":call[@"id"],@"approve":@(choice==NSAlertSecondButtonReturn)}];
        dispatch_async(dispatch_get_main_queue(),^{[self ask:idx+1 inWindow:window decisions:items done:done];});
    }];
}
@end

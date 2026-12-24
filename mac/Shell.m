#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import "Aether.h"
#import "History.h"
#import "KeyStore.h"
#import "Transport.h"
#import "Toolchain.h"
#import "MCP.h"
#import "Tools.h"

static NSString *stringOf(const void *p, uint64_t n) {
    return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
}
@interface TitleStrip : NSView @end
@implementation TitleStrip
- (void)mouseDown:(NSEvent *)event {
    if (event.clickCount == 2) [self.window performZoom:nil];
    else [self.window performWindowDragWithEvent:event];
}
@end

@interface Shell : NSObject <NSApplicationDelegate,WKScriptMessageHandler,WKNavigationDelegate>
@property(nonatomic) ACApp app;
@property(nonatomic,strong) KeyStore *keys;
@property(nonatomic,strong) Transport *transport;
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,strong) WKWebView *web;
@property(nonatomic,strong) NSMenu *look;
@property(nonatomic,strong) NSURL *page;
@property(nonatomic) BOOL historyFailure, locked, busy;
@property(nonatomic,strong) NSMutableDictionary<NSNumber *,ACResources *> *contexts;
@property(nonatomic,copy) NSDictionary *continuation;
@property(nonatomic,copy) NSArray<NSDictionary *> *turns;
@property(nonatomic,strong) NSNumber *visible;
- (void)emit:(NSDictionary *)event;
- (void)editKey:(id)sender;
@end

static Shell *shell;
static NSMenu *submenu(NSMenu *main, NSString *title) {
    NSMenuItem *root = [main addItemWithTitle:title action:NULL keyEquivalent:@""];
    root.submenu = [[NSMenu alloc] initWithTitle:title];
    return root.submenu;
}
@implementation Shell
- (void)useAppearance:(NSString *)mode {
    // An unset preference is the quantum night. Only this process is themed.
    if (![@[@"dark",@"light",@"system"] containsObject:mode?:@""]) mode=@"dark";
    NSAppearance *appearance=nil;
    if ([mode isEqual:@"dark"]) appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    if ([mode isEqual:@"light"]) appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSApp.appearance=appearance;
    self.window.appearance=appearance;
    for (NSMenuItem *item in self.look.itemArray)
        item.state=[item.representedObject isEqual:mode]?NSControlStateValueOn:NSControlStateValueOff;
}
- (void)chooseAppearance:(NSMenuItem *)sender {
    [NSUserDefaults.standardUserDefaults setObject:sender.representedObject forKey:@"AetherAppearance"];
    [self useAppearance:sender.representedObject];
}
- (void)menus {
    NSMenu *bar = [NSMenu new];
    NSMenu *app = submenu(bar,@"Aether Chat");
    [app addItemWithTitle:@"关于 Aether Chat" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItemWithTitle:@"API 密钥…" action:@selector(editKey:) keyEquivalent:@","].target = self;
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"隐藏 Aether Chat" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"退出 Aether Chat" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *conversations = submenu(bar,@"对话");
    [conversations addItemWithTitle:@"新对话" action:@selector(newChat:) keyEquivalent:@"n"].target = self;
    [conversations addItemWithTitle:@"搜索对话" action:@selector(search:) keyEquivalent:@"k"].target = self;
    [conversations addItemWithTitle:@"关闭窗口" action:@selector(performClose:) keyEquivalent:@"w"];
    NSMenu *edit = submenu(bar,@"编辑");
    [edit addItemWithTitle:@"撤销" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"重做" action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItem:NSMenuItem.separatorItem];
    [edit addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    self.look = submenu(bar,@"外观");
    for (NSArray *choice in @[@[@"深色 · 量子夜景",@"dark"],@[@"浅色 · 量子波浪",@"light"],@[@"跟随系统",@"system"]]) {
        NSMenuItem *item = [self.look addItemWithTitle:choice[0] action:@selector(chooseAppearance:) keyEquivalent:@""];
        item.target=self;
        item.representedObject=choice[1];
    }
    NSMenu *windows = submenu(bar,@"窗口");
    [windows addItemWithTitle:@"显示或隐藏侧栏" action:@selector(toggleSidebar:) keyEquivalent:@"s"].target = self;
    [windows itemAtIndex:0].keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    [windows addItemWithTitle:@"最小化" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windows addItemWithTitle:@"缩放" action:@selector(performZoom:) keyEquivalent:@""];
    [windows addItemWithTitle:@"进入全屏" action:@selector(toggleFullScreen:) keyEquivalent:@"f"].keyEquivalentModifierMask = NSEventModifierFlagControl|NSEventModifierFlagCommand;
    NSApp.mainMenu = bar; NSApp.windowsMenu = windows;
}
- (void)emit:(NSDictionary *)event {
    [self.web callAsyncJavaScript:@"window.receive(payload)" arguments:@{@"payload":event}
                           inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:nil];
}
- (void)newChat:(id)sender { if (!self.window.attachedSheet) [self emit:@{@"type":@"new"}]; }
- (void)search:(id)sender { if (!self.window.attachedSheet) [self emit:@{@"type":@"search"}]; }
- (void)toggleSidebar:(id)sender { [self emit:@{@"type":@"sidebar"}]; }
- (void)editKey:(id)sender {
    if (self.busy) { mac_note("请等待当前提交结束后再更换密钥。");return; }
    [self.keys editInWindow:self.window onChange:^(NSString *note) {
        for (ACResources *r in self.contexts.allValues) [r.local revoke];
        [self.contexts removeAllObjects]; [self.transport clearPermissions];
        ac_refresh(self.app);
        [self emit:@{@"type":@"note",@"text":note}];
    }];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self menus];
    [self useAppearance:[NSUserDefaults.standardUserDefaults stringForKey:@"AetherAppearance"]];
    ACWarmCompiler();
    self.contexts=[NSMutableDictionary new];
    self.keys = [KeyStore new];
    self.transport = [[Transport alloc] initWithApp:self.app keys:self.keys];
    self.historyFailure = !loadHistory(self.app);
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    NSRect frame = NSMakeRect(0,0,MIN(1150,screen.size.width-56),MIN(780,screen.size.height-48));
    self.window = [[NSWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled |
        NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable |
        NSWindowStyleMaskFullSizeContentView backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"Aether Chat";
    self.window.titlebarAppearsTransparent = YES;
    self.window.titleVisibility = NSWindowTitleHidden;
    self.window.releasedWhenClosed = NO;
    self.window.minSize = NSMakeSize(720,540);
    self.window.backgroundColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]]
                     isEqual:NSAppearanceNameDarkAqua];
        return dark ? [NSColor colorWithSRGBRed:.04 green:.05 blue:.105 alpha:1] :
                      NSColor.whiteColor;
    }];
    [self.window center];
    [self.window setFrameAutosaveName:@"AetherChatWindow"];
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    [config.userContentController addScriptMessageHandler:self name:@"chat"];
    self.web = [[WKWebView alloc] initWithFrame:self.window.contentView.bounds configuration:config];
    self.web.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.web.navigationDelegate = self;
    self.web.underPageBackgroundColor = self.window.backgroundColor;
    [self.window.contentView addSubview:self.web];
    TitleStrip *strip = [[TitleStrip alloc] initWithFrame:NSMakeRect(0,NSHeight(self.web.frame)-32,NSWidth(self.web.frame),32)];
    strip.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [self.window.contentView addSubview:strip];
    self.page = [NSBundle.mainBundle URLForResource:@"index" withExtension:@"html" subdirectory:@"ui"];
    [self.web loadFileURL:self.page allowingReadAccessToURL:self.page.URLByDeletingLastPathComponent];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.web];
    [NSApp activate];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
- (void)applicationWillTerminate:(NSNotification *)note {
    ac_quit(self.app);
    for (ACResources *r in self.contexts.allValues) [r.local revoke];
}
- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action
 decisionHandler:(void (^)(WKNavigationActionPolicy))resolve {
    BOOL permitted = action.targetFrame.isMainFrame && [action.request.URL.URLByStandardizingPath isEqual:self.page.URLByStandardizingPath];
    resolve(permitted ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    [webView loadFileURL:self.page allowingReadAccessToURL:self.page.URLByDeletingLastPathComponent];
}
- (void)publish:(NSDictionary *)snapshot {
    NSMutableDictionary *state=snapshot.mutableCopy;
    NSDictionary *chat=ACDict(state[@"chat"]);
    NSNumber *identifier=chat[@"id"]?:@0;
    if ([state[@"sent"] boolValue] && self.visible.unsignedLongLongValue==0 && identifier.unsignedLongLongValue && self.contexts[@0]) {
        self.contexts[identifier]=self.contexts[@0]; [self.contexts removeObjectForKey:@0];
    }
    self.visible=identifier;self.turns=ACList(chat[@"turns"]);
    self.locked=[chat[@"working"] boolValue]; self.busy=[state[@"busy"] unsignedLongLongValue]!=0;
    ACResources *resources=self.contexts[identifier];
    state[@"resources"]=resources.summary?:@{};
    NSDictionary *checkpoint=[self.transport checkpointFor:identifier.unsignedLongLongValue];
    if (checkpoint) state[@"checkpoint"]=checkpoint;
    state[@"localActivity"]=[self.transport localActivityFor:identifier.unsignedLongLongValue]?:@"";
    state[@"gate"]=[self.transport permissionFor:identifier.unsignedLongLongValue].ticket?:@"";
    [self emit:@{@"type":@"state",@"value":state}];
}
- (void)toolAction:(NSDictionary *)msg {
    NSNumber *key=self.visible?:@0;
    if (![msg[@"id"] isEqual:key]) return;
    NSString *op=ACText(msg[@"op"]),*kind=ACText(msg[@"kind"]);
    if ([op isEqual:@"localOff"]) {
        ACResources *r=self.contexts[key];
        if (!r.local.active) return;
        [r.local revoke]; r.local=nil;
        [self.transport revokeLocal:key.unsignedLongLongValue];
        ac_refresh(self.app);return;
    }
    if (self.window.attachedSheet) return;
    if ([op isEqual:@"decision"]) {
        [self.transport decide:ACText(msg[@"choice"]) chat:key.unsignedLongLongValue ticket:ACText(msg[@"ticket"])];
        return;
    }
    if ([op isEqual:@"answer"]) {
        ACPermission *gate=[self.transport permissionFor:key.unsignedLongLongValue];
        if (self.busy || self.locked || !self.keys.mode || !gate.questions.count || ![gate.ticket isEqual:msg[@"ticket"]]) {
            mac_note("提问已过期或有其他任务正在提交。");return;
        }
        NSArray *answers=ACList(msg[@"answers"]);
        NSDictionary *body=[gate reply:answers];
        if (!body) {mac_note("请回答每个问题。");return;}
        NSUInteger mask=[self.turns.lastObject[@"toolMask"] unsignedIntegerValue];
        if (((mask&32)!=0)!=self.contexts[key].local.active) {mac_note("本机权限已改变，请直接发送新消息。");return;}
        NSData *choose=ACJSON(@{@"action":@"effort",@"effort":self.turns.lastObject[@"effort"]});
        ac_action(self.app,choose.bytes,choose.length);
        self.continuation=body;
        NSData *reply=ACJSON(@{@"action":@"send",@"id":key,@"text":[answers componentsJoinedByString:@"\n"],@"toolMask":@(mask)});
        ac_action(self.app,reply.bytes,reply.length);
        self.continuation=nil;
        return;
    }
    if ([op isEqual:@"result"]) {
        if (![msg[@"turn"] isKindOfClass:NSNumber.class]||![msg[@"index"] isKindOfClass:NSNumber.class]) return;
        NSUInteger n=[msg[@"turn"] unsignedIntegerValue], index=[msg[@"index"] unsignedIntegerValue];
        if (n>=self.turns.count) return;
        NSArray *cards=ACList(ACDecode([ACText(self.turns[n][@"details"]) dataUsingEncoding:NSUTF8StringEncoding]));
        if (index>=cards.count) return;
        NSDictionary *card=ACDict(cards[index]);
        if ([card[@"kind"] isEqual:@"image"] && ([kind isEqual:@"preview"]||[kind isEqual:@"save"])) {
            ACPresentArtifact(ACText(card[@"uuid"]),key.unsignedLongLongValue,self.window,^(NSDictionary *event){[self emit:event];},[kind isEqual:@"save"]);
        } else if ([card[@"kind"] isEqual:@"link"] && [kind isEqual:@"open"]) {
            NSURL *url=ACPublicLink(ACText(card[@"url"]));
            if (url) [NSWorkspace.sharedWorkspace openURL:url];
        } else if ([card[@"kind"] isEqual:@"download"] && [kind isEqual:@"download"]) {
            [self.transport saveFile:card window:self.window];
        } else if ([card[@"kind"] isEqual:@"approval"] && [kind isEqual:@"review"] && n+1==self.turns.count) {
            ACPermission *gate=[self.transport permissionFor:key.unsignedLongLongValue];
            if (!gate || ![card[@"ticket"] isEqual:gate.ticket]) { mac_note("授权已失效，请重新连接服务。");return; }
            if (self.locked||self.busy||!self.keys.mode) { mac_note("请先检查密钥并等待当前提交完成。");return; }
            [gate decideInWindow:self.window completion:^(NSDictionary *body,NSString *label){
                if (!body) { mac_note(label.UTF8String);return; }
                if (![self.visible isEqual:key] || self.locked || self.busy || !self.keys.mode ||
                    [self.transport permissionFor:key.unsignedLongLongValue]!=gate) {
                    mac_note("对话状态已改变，没有发送决定。");return;
                }
                NSString *effort=ACText(self.turns.lastObject[@"effort"]);
                NSData *choose=ACJSON(@{@"action":@"effort",@"effort":effort});
                ac_action(self.app,choose.bytes,choose.length);
                self.continuation=body;
                NSData *data=ACJSON(@{@"action":@"send",@"id":key,@"text":label,@"toolMask":@([self.turns.lastObject[@"toolMask"] unsignedIntegerValue] | 16)});
                ac_action(self.app,data.bytes,data.length);
                self.continuation=nil;
            }];
        }
        return;
    }
    if (self.locked) { mac_note("请等本轮结束后再调整附件和服务。");return; }
    ACResources *r=self.contexts[key];
    if (!r) { r=[ACResources new];self.contexts[key]=r; }
    if ([op isEqual:@"budget"] && [@[@25,@50,@100,@200] containsObject:msg[@"value"]?:@0]) {
        r.budgetCents=[msg[@"value"] unsignedIntegerValue];ac_refresh(self.app);return;
    }
    if ([op isEqual:@"localOn"] || [op isEqual:@"directory"]) {
        [r configure:op inWindow:self.window changed:^(NSString *note){
            if (![self.visible isEqual:key] || self.contexts[key]!=r || self.locked) {
                [r.local revoke];r.local=nil;
            }
            [self.transport forget:key.unsignedLongLongValue];
            ac_refresh(self.app);
            if (note) mac_note(note.UTF8String);
        }];
        return;
    }
    if ([op isEqual:@"add"] && [@[@"store",@"mcp",@"data",@"video",@"image",@"search"] containsObject:kind]) {
        [r configure:kind inWindow:self.window changed:^(NSString *note){
            if (!note && [kind isEqual:@"mcp"]) [self.transport forget:key.unsignedLongLongValue];
            ac_refresh(self.app);
            if (note) mac_note(note.UTF8String);
        }];
        return;
    }
    if ([op isEqual:@"docs"]) {
        [self.transport forget:key.unsignedLongLongValue];
        r.endpoint=@"https://developers.openai.com/mcp";r.accessToken=nil;r.deferred=YES;
    } else if ([op isEqual:@"defer"]) r.deferred=[msg[@"value"] isEqual:@YES];
    else if ([op isEqual:@"remove"]) {
        if ([kind isEqual:@"mcp"]) { r.endpoint=nil;r.accessToken=nil;[self.transport forget:key.unsignedLongLongValue]; }
        else if ([kind isEqual:@"store"]) r.vectorID=nil;
        else for (ACFile *f in r.files.copy) if ([f.token isEqual:msg[@"token"]]) [r.files removeObject:f];
    }
    ac_refresh(self.app);
}
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    if (!message.frameInfo.isMainFrame || ![message.body isKindOfClass:NSDictionary.class] ||
        ![message.frameInfo.request.URL.URLByStandardizingPath isEqual:self.page.URLByStandardizingPath]) return;
    NSDictionary *msg = message.body;
    NSString *action = msg[@"action"];
    if (![action isKindOfClass:NSString.class]) return;
    if ([action isEqual:@"workspace"]) { [self toolAction:msg];return; }
    if (self.window.attachedSheet && ![action isEqual:@"sky"] && ![action isEqual:@"stop"]) return;
    if (([action isEqual:@"new"] || [action isEqual:@"open"]) && !self.visible.unsignedLongLongValue) {
        // An unsent draft has no durable chat identifier.
        [self.contexts[@0].local revoke]; self.contexts[@0].local=nil;
    }
    if ([action isEqual:@"send"] || [action isEqual:@"retry"]) {
        if (![msg[@"id"] isEqual:self.visible]) return;
        ACResources *r=self.contexts[self.visible];
        NSUInteger mask=[msg[@"toolMask"] isKindOfClass:NSNumber.class]?[msg[@"toolMask"] unsignedIntegerValue]&15:0;
        // Never accept the local capability bit from WebKit or a history file.
        if (r.local.active) mask=(mask&~6u)|32;
        if ([action isEqual:@"retry"] && ([self.turns.lastObject[@"toolMask"] unsignedIntegerValue]&32) && !r.local.active) {
            mac_note("原消息使用了本机命令。请重新开启本机完全访问，或作为新消息发送。");return;
        }
        NSString *problem=[r validateMask:mask];
        if (problem) { mac_note(problem.UTF8String);return; }
        if ([action isEqual:@"retry"] && ([self.turns.lastObject[@"toolMask"] unsignedIntegerValue]&16) && !r.hasResources) {
            mac_note("原消息使用了附件或远程服务，请先重新添加，或作为新消息发送。");return;
        }
        NSMutableDictionary *request=msg.mutableCopy;
        request[@"toolMask"]=@(mask | (r.hasResources?16:0));
        msg=request;
    }
    if ([action isEqual:@"sky"]) {
        // Only 512 bytes per keyframe. No chat state, text, or network access.
        NSNumber *at = msg[@"at"];
        if (![at isKindOfClass:NSNumber.class] || !isfinite(at.doubleValue)) return;
        float frame[128];
        BOOL wave = [msg[@"style"] isEqual:@"wave"];
        int32_t rc = wave ? ac_wave(at.doubleValue,frame,128) : ac_sky(at.doubleValue,frame,128);
        if (rc == 0) {
            NSData *bytes = [NSData dataWithBytes:frame length:sizeof(frame)];
            [self emit:@{@"type":@"sky", @"style":wave?@"wave":@"night", @"at":at, @"data":[bytes base64EncodedStringWithOptions:0]}];
        }
        return;
    }
    if ([action isEqual:@"copy"]) {
        NSString *text = msg[@"text"];
        if (![text isKindOfClass:NSString.class]) return;
        [NSPasteboard.generalPasteboard clearContents];
        if ([NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString]) mac_note("已复制");
        return;
    }
    NSDictionary *links = @{@"studio":@"https://fallenstar.studio/",
                            @"updates":@"https://github.com/J-x-Z/aether-chat/releases/latest"};
    if (links[action]) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:links[action]]]; return;
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:msg options:0 error:nil];
    if (data) ac_action(self.app,data.bytes,data.length);
    if ([action isEqual:@"ready"]) {
        if (self.historyFailure) mac_note("部分本地对话未能读取，原文件仍保留在本机。");
        if (self.keys.readFailed) mac_note("无法读取钥匙串，请重新设置密钥。");
    }
}
@end

int32_t mac_platform(void) { return ACBridge?0:1; }
int32_t mac_run(ACApp app) {
    @autoreleasepool {
        NSArray *args = NSProcessInfo.processInfo.arguments;
        if (args.count == 2 && [args[1] isEqualToString:@"--check-keychain"]) {
            [KeyStore disablePromptsForCommandLine];
            KeyStore *probe = [KeyStore new];
            if (probe.mode == 2) { puts("ready"); return 0; }
            return probe.readFailed ? 2 : 1;
        }
        if (args.count == 2 && [args[1] isEqualToString:@"--mcp"]) {
            ACBridge = [ACMCP new];
            return [ACBridge serve:app];
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        shell = [Shell new];
        shell.app = app;
        NSApp.delegate = shell;
        [NSApp run];
    }
    return 0;
}
uint64_t mac_millis(void) { return (uint64_t)(NSDate.date.timeIntervalSince1970 * 1000); }
int32_t mac_key_mode(void) { return (int32_t)(ACBridge ? ACBridge.keys.mode : shell.keys.mode); }
void mac_edit_key(void) { if (!ACBridge) [shell editKey:nil]; }
static Transport *activeTransport(void) { return ACBridge ? ACBridge.transport : shell.transport; }
void mac_watch(uint64_t i, const void *data, uint64_t n) {
    [activeTransport() watch:i response:stringOf(data,n)];
}
void mac_cancel_job(uint64_t i) { [activeTransport() cancelJob:i]; }
void mac_snapshot(const void *data,uint64_t n) {
    if (ACBridge) return;
    NSDictionary *state = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:data length:n] options:0 error:nil];
    if (state) [shell publish:state];
}
void mac_delta(uint64_t i,const void *data,uint64_t n) {
    if (ACBridge) return;
    [shell emit:@{@"type":@"delta",@"id":@(i),@"text":stringOf(data,n)}];
}
void mac_note(const char *text) { if (ACBridge) { ACBridge.note = @(text); return; } [shell emit:@{@"type":@"note",@"text":@(text)}]; }
void mac_post(uint64_t i,const void *data,uint64_t n) {
    [activeTransport() post:[NSData dataWithBytes:data length:n] chat:i resources:shell.contexts[@(i)] continuation:shell.continuation];
}
const void *mac_compact(const void *p,uint64_t n,uint64_t *length) {
    static NSData *frame;
    frame=[activeTransport() compact:[NSData dataWithBytesNoCopy:(void *)p length:n freeWhenDone:NO]];
    *length=frame.length;return frame.bytes;
}
void mac_forget(uint64_t i) {
    [shell.contexts[@(i)].local revoke];
    [shell.contexts removeObjectForKey:@(i)];
    [shell.transport forget:i];
    ACRemoveArtifacts(i);
}
void mac_stop(void) { [activeTransport() stop]; }

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import "Aether.h"
#import "History.h"
#import "KeyStore.h"
#import "Transport.h"
#import "Toolchain.h"
#import "MCP.h"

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
@property(nonatomic) BOOL historyFailure;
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
    [self.keys editInWindow:self.window onChange:^(NSString *note) {
        ac_refresh(self.app);
        [self emit:@{@"type":@"note",@"text":note}];
    }];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self menus];
    [self useAppearance:[NSUserDefaults.standardUserDefaults stringForKey:@"AetherAppearance"]];
    ACWarmCompiler();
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
- (void)applicationWillTerminate:(NSNotification *)note { ac_quit(self.app); }
- (void)webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action
 decisionHandler:(void (^)(WKNavigationActionPolicy))resolve {
    BOOL permitted = action.targetFrame.isMainFrame && [action.request.URL.URLByStandardizingPath isEqual:self.page.URLByStandardizingPath];
    resolve(permitted ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    [webView loadFileURL:self.page allowingReadAccessToURL:self.page.URLByDeletingLastPathComponent];
}
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    if (!message.frameInfo.isMainFrame || ![message.body isKindOfClass:NSDictionary.class] ||
        ![message.frameInfo.request.URL.URLByStandardizingPath isEqual:self.page.URLByStandardizingPath]) return;
    NSDictionary *msg = message.body;
    NSString *action = msg[@"action"];
    if (![action isKindOfClass:NSString.class]) return;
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
                            @"usage":@"https://platform.openai.com/usage",
                            @"credits":@"https://platform.openai.com/settings/organization/billing/credit-grants"};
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
    if (state) [shell emit:@{@"type":@"state",@"value":state}];
}
void mac_delta(uint64_t i,const void *data,uint64_t n) {
    if (ACBridge) return;
    [shell emit:@{@"type":@"delta",@"id":@(i),@"text":stringOf(data,n)}];
}
void mac_note(const char *text) { if (ACBridge) { ACBridge.note = @(text); return; } [shell emit:@{@"type":@"note",@"text":@(text)}]; }
void mac_post(const void *data,uint64_t n) { [activeTransport() post:[NSData dataWithBytes:data length:n]]; }
void mac_stop(void) { [activeTransport() stop]; }

#import "KeyStore.h"
#import <Security/Security.h>

static NSDictionary *query(void) {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: @"local.aetherlang.AetherChat.openai.v4",
             (__bridge id)kSecAttrAccount: @"OpenAI API"};
}

@implementation KeyStore {
    NSString *_secret;
    BOOL _saved;
    BOOL _readFailed;
}
@synthesize readFailed = _readFailed;

+ (void)disablePromptsForCommandLine {
    // For the login keychain this is process-local. It cannot grant access.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    SecKeychainSetUserInteractionAllowed(false);
#pragma clang diagnostic pop
}

- (instancetype)init {
    if ((self = [super init])) {
        NSMutableDictionary *q = query().mutableCopy;
        q[(__bridge id)kSecReturnData] = @YES;
        q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
        CFTypeRef item = NULL;
        OSStatus result = SecItemCopyMatching((__bridge CFDictionaryRef)q, &item);
        if (result == errSecSuccess) {
            NSData *bytes = CFBridgingRelease(item);
            _secret = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
            _saved = _secret.length > 0;
        } else { _readFailed = result != errSecItemNotFound; }
    }
    return self;
}

- (NSInteger)mode { return _secret.length ? (_saved ? 2 : 1) : 0; }

- (NSString *)redactCredential:(NSString *)text {
    return _secret.length ? [text stringByReplacingOccurrencesOfString:_secret withString:@"[已隐藏]"] : text;
}
- (void)authorize:(NSMutableURLRequest *)request {
    if (_secret.length) [request setValue:[@"Bearer " stringByAppendingString:_secret] forHTTPHeaderField:@"Authorization"];
}

- (BOOL)store:(NSString *)value {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *fields = @{(__bridge id)kSecValueData:data,
                             (__bridge id)kSecAttrLabel:@"Aether Chat 1.4 · OpenAI API"};
    OSStatus r = SecItemUpdate((__bridge CFDictionaryRef)query(), (__bridge CFDictionaryRef)fields);
    if (r == errSecItemNotFound) {
        NSMutableDictionary *q = query().mutableCopy;
        [q addEntriesFromDictionary:fields];
        r = SecItemAdd((__bridge CFDictionaryRef)q, NULL);
    }
    return r == errSecSuccess;
}

- (void)openKeys:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://platform.openai.com/api-keys"]];
}

- (void)removeInWindow:(NSWindow *)window onChange:(void (^)(NSString *))changed {
    NSAlert *confirm = [NSAlert new];
    confirm.messageText = @"从这台 Mac 移除密钥？";
    confirm.informativeText = @"会清除应用内和钥匙串中的这把密钥。OpenAI 平台上的密钥仍然有效。";
    NSButton *remove = [confirm addButtonWithTitle:@"移除"];
    remove.hasDestructiveAction = YES;
    [confirm addButtonWithTitle:@"取消"];
    [confirm beginSheetModalForWindow:window completionHandler:^(NSModalResponse result) {
        if (result != NSAlertFirstButtonReturn) return;
        OSStatus r = SecItemDelete((__bridge CFDictionaryRef)query());
        if (r != errSecSuccess && r != errSecItemNotFound) {
            changed(@"钥匙串未允许移除，密钥仍保留。"); return;
        }
        self->_secret = nil; self->_saved = NO;
        changed(@"已从本机移除密钥。");
    }];
}

- (void)editInWindow:(NSWindow *)window onChange:(void (^)(NSString *))changed {
    if (window.attachedSheet) return;
    NSAlert *sheet = [NSAlert new];
    sheet.messageText = self.mode ? @"管理 OpenAI API 密钥" : @"设置 OpenAI API 密钥";
    sheet.informativeText = self.mode == 2 ? @"密钥已存入本机钥匙串。可以在此替换或移除。" :
        self.mode == 1 ? @"当前密钥仅在本次运行中使用。退出后将从内存清除。" :
        @"使用获赠额度所在项目的密钥。保存后，发送消息时才会请求 OpenAI。";
    NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0,0,338,100)];
    NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0,65,338,30)];
    field.placeholderString = self.mode ? @"输入新密钥以替换" : @"粘贴 API 密钥";
    field.font = [NSFont systemFontOfSize:14];
    field.bezelStyle = NSTextFieldRoundedBezel;
    field.cell.scrollable = YES;
    field.cell.usesSingleLineMode = YES;
    [field setAccessibilityLabel:@"OpenAI API 密钥"];
    [box addSubview:field];
    NSButton *remember = [NSButton checkboxWithTitle:@"保存到这台 Mac 的钥匙串" target:nil action:NULL];
    remember.state = NSControlStateValueOn;
    remember.frame = NSMakeRect(-1,33,333,23);
    [box addSubview:remember];
    NSButton *link = [NSButton buttonWithTitle:@"在 OpenAI 平台管理密钥 ↗" target:self action:@selector(openKeys:)];
    link.bordered = NO;
    link.contentTintColor = NSColor.linkColor;
    link.font = [NSFont systemFontOfSize:12];
    link.frame = NSMakeRect(-2,1,334,23);
    link.alignment = NSTextAlignmentLeft;
    [box addSubview:link];
    sheet.accessoryView = box;
    [sheet addButtonWithTitle:self.mode ? @"更新" : @"使用密钥"];
    [sheet addButtonWithTitle:@"取消"];
    if (self.mode) { [sheet addButtonWithTitle:@"移除密钥…"]; }
    sheet.window.initialFirstResponder = field;
    [sheet beginSheetModalForWindow:window completionHandler:^(NSModalResponse result) {
        NSString *value = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        field.stringValue = @"";
        if (result == NSAlertThirdButtonReturn) { [self removeInWindow:window onChange:changed]; return; }
        if (result != NSAlertFirstButtonReturn) return;
        if (value.length < 12 || value.length > 1024 ||
            [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithRange:NSMakeRange(33,94)].invertedSet].location != NSNotFound) {
            changed(@"请粘贴完整的 OpenAI API 密钥，密钥中不能有空格或换行。"); return;
        }
        BOOL wantSave = remember.state == NSControlStateValueOn;
        BOOL hadSaved = self->_saved;
        self->_saved = wantSave && [self store:value];
        self->_secret = value;
        if (self->_saved) { changed(@"密钥已保存到本机钥匙串。"); }
        else if (wantSave) { changed(@"无法写入钥匙串，新密钥仅本次有效。"); }
        else if (hadSaved) { changed(@"新密钥仅本次使用，重启后将恢复钥匙串中的密钥。"); }
        else { changed(@"已设置密钥，仅本次使用。"); }
    }];
}
@end

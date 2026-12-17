#import "MacShell.h"
#import "KeyStore.h"
#include <spawn.h>
#include <poll.h>
#include <fcntl.h>
#include <unistd.h>
#include <signal.h>
#include <sys/wait.h>
#include <errno.h>

@implementation ACMacGrant {
    BOOL _revoked;
}
- (instancetype)initWithDirectory:(NSURL *)directory {
    BOOL folder=NO;
    if (!directory.isFileURL || !directory.path.isAbsolutePath ||
        ![NSFileManager.defaultManager fileExistsAtPath:directory.path isDirectory:&folder] || !folder) return nil;
    if ((self=[super init])) _directory=directory.URLByStandardizingPath;
    return self;
}
- (BOOL)isActive { @synchronized(self) {return !_revoked;} }
- (void)revoke { @synchronized(self) { _revoked=YES; } }
@end

// This is a last line of defense for ordinary command output, not a sandbox.
NSString *ACRedactLocal(NSString *text,KeyStore *keys) {
    NSString *s=[keys redactCredential:text]?:@"";
    static NSArray *patterns;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSMutableArray *result=[NSMutableArray new];
        for (NSString *regex in @[
            @"(?s)-----BEGIN [^-\\r\\n]*PRIVATE KEY-----.*?(?:-----END [^-\\r\\n]*PRIVATE KEY-----|$)",
            @"(?i)(?:sk-[a-z0-9_-]{8,}|gh[pousr]_[a-z0-9_]{12,}|github[_]pat[_][a-z0-9_]+|xox[baprs]-[a-z0-9-]+|AKIA[A-Z0-9]{16})",
            @"(?im)(?:authorization\\s*:|bearer\\s+|[\\w.-]{0,48}(?:api[_-]?key|access[_-]?token|secret|password|passwd|private[_-]?key|token)\\s*[\"']?\\s*[:=])[^\\r\\n]+",
            @"(?i)https?://[^/\\s]+:[^/\\s]+@"
        ]) [result addObject:[NSRegularExpression regularExpressionWithPattern:regex options:0 error:nil]];
        patterns=result;
    });
    for (NSRegularExpression *pattern in patterns)
        s=[pattern stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0,s.length) withTemplate:@"[已隐藏]"];
    return s;
}
static NSString *bounded(NSString *s,NSUInteger n) {
    if (!n) return @"";
    if (s.length<=n) return s;
    NSUInteger end=n-1;
    if (end && CFStringIsSurrogateHighCharacter([s characterAtIndex:end-1])) --end;
    return [[s substringToIndex:end] stringByAppendingString:@"…"];
}
NSString *ACCommandPreview(NSString *text,KeyStore *keys) {
    NSString *first=[ACRedactLocal(text,keys) componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet].firstObject;
    return bounded(first,220);
}
static NSString *decoded(NSData *bytes) {
    if (!bytes.length) return @"";
    for (NSUInteger drop=0;drop<4 && drop<bytes.length;drop++) {
        NSString *s=[[NSString alloc] initWithBytes:bytes.bytes length:bytes.length-drop encoding:NSUTF8StringEncoding];
        if (s) return s;
    }
    return @"[非 UTF-8 输出，已省略]";
}
static void closeFD(int *fd) {
    if (*fd>=0) { close(*fd);*fd=-1; }
}
static BOOL makePipe(int fds[2]) {
    if (pipe(fds)) return NO;
    return fcntl(fds[0],F_SETFD,FD_CLOEXEC)==0 && fcntl(fds[1],F_SETFD,FD_CLOEXEC)==0 &&
           fcntl(fds[0],F_SETFL,O_NONBLOCK)==0;
}
static int spawnShell(NSURL *directory,NSString *command,int out,int err,pid_t *pid) {
    // Do not source startup files, inherit app file descriptors or pass on
    // credentials from the app's process environment.
    NSString *home=NSHomeDirectory();
    NSArray *environment=@[
        [@"HOME=" stringByAppendingString:home],
        [NSString stringWithFormat:@"PATH=%@/.local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",home],
        [@"USER=" stringByAppendingString:NSUserName()], [@"LOGNAME=" stringByAppendingString:NSUserName()],
        [@"TMPDIR=" stringByAppendingString:NSTemporaryDirectory()],@"SHELL=/bin/zsh",
        @"LANG=en_US.UTF-8",@"TERM=dumb",@"GIT_TERMINAL_PROMPT=0"
    ];
    char *args[]={"/bin/zsh","-f","-c",(char *)command.UTF8String,NULL};
    char *env[16]={0};
    for (NSUInteger i=0;i<environment.count;i++) env[i]=(char *)[environment[i] UTF8String];
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    int rc=posix_spawn_file_actions_init(&actions);
    if (rc) return rc;
    rc=posix_spawnattr_init(&attr);
    if (rc) {posix_spawn_file_actions_destroy(&actions);return rc;}
    if (!rc) rc=posix_spawnattr_setflags(&attr,POSIX_SPAWN_SETPGROUP|POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (!rc) rc=posix_spawnattr_setpgroup(&attr,0);
    if (!rc) rc=posix_spawn_file_actions_addopen(&actions,STDIN_FILENO,"/dev/null",O_RDONLY,0);
    if (!rc) rc=posix_spawn_file_actions_adddup2(&actions,out,STDOUT_FILENO);
    if (!rc) rc=posix_spawn_file_actions_adddup2(&actions,err,STDERR_FILENO);
    if (!rc) {
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
        if (@available(macOS 26.0,*)) rc=posix_spawn_file_actions_addchdir(&actions,directory.fileSystemRepresentation);
        else
#endif
        rc=posix_spawn_file_actions_addchdir_np(&actions,directory.fileSystemRepresentation);
    }
    if (!rc) rc=posix_spawn(pid,args[0],&actions,&attr,args,env);
    posix_spawnattr_destroy(&attr);posix_spawn_file_actions_destroy(&actions);
    return rc;
}
static void drain(int *fd,NSMutableData *buf) {
    if (*fd<0) return;
    for (int i=0;i<12;i++) {
        char block[8192];
        ssize_t n=read(*fd,block,sizeof(block));
        if (n<=0) {
            if (n==0 || (errno!=EAGAIN && errno!=EINTR)) closeFD(fd);
            break;
        }
        // Keep draining both pipes even after the capture limit.
        NSUInteger left=1024*128-buf.length;
        if (left) [buf appendBytes:block length:MIN((NSUInteger)n,left)];
    }
}
@implementation ACMacExecutor {
    ACMacGrant *_grant;
    KeyStore *_keys;
    BOOL _stopped;
    pid_t _group;
}
- (instancetype)initWithGrant:(ACMacGrant *)grant keys:(KeyStore *)keys {
    if ((self=[super init])) {_grant=grant;_keys=keys;}
    return self;
}
- (void)stop {
    @synchronized(self) {
        _stopped=YES;
        if (_group>1) kill(-_group,SIGKILL);
    }
}
- (void)execute:(NSString *)command timeout:(NSInteger)milliseconds limit:(NSUInteger)limit
           done:(void (^)(NSDictionary *))done {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool {
            NSMutableData *out=[NSMutableData new], *err=[NSMutableData new];
            int o[2]={-1,-1},e[2]={-1,-1},status=0,exitCode=126;
            pid_t pid=0;BOOL timedOut=NO,started=NO;
            if (makePipe(o) && makePipe(e)) {
                @synchronized(self) {
                    if (!self->_stopped && self->_grant.active && !self->_group && command.length &&
                        [command lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=65536 &&
                        strlen(command.UTF8String)==[command lengthOfBytesUsingEncoding:NSUTF8StringEncoding] &&
                        spawnShell(self->_grant.directory,command,o[1],e[1],&pid)==0 && pid>1) {
                        self->_group=pid;started=YES;
                    }
                }
            }
            closeFD(&o[1]);closeFD(&e[1]);
            if (started) {
                double end=NSProcessInfo.processInfo.systemUptime+MAX(1,MIN(milliseconds,1800000))/1000.;
                for (;;) {
                    drain(o,out);drain(e,err);
                    @synchronized(self) {
                        pid_t result=waitpid(pid,&status,WNOHANG);
                        if (result==pid || (result<0 && errno!=EINTR)) {
                            self->_group=0;
                            if (result==pid) exitCode=WIFEXITED(status)?WEXITSTATUS(status):128+WTERMSIG(status);
                            break;
                        }
                        if (!timedOut && (NSProcessInfo.processInfo.systemUptime>=end || !self->_grant.active)) {
                            timedOut=YES;kill(-pid,SIGKILL);
                        }
                    }
                    struct pollfd pipes[]={{o[0],POLLIN,0},{e[0],POLLIN,0}};
                    poll(pipes,2,30);
                }
                drain(o,out);drain(e,err);
            }
            closeFD(&o[0]);closeFD(&e[0]);
            dispatch_async(dispatch_get_main_queue(),^{
                @synchronized(self) {if(self->_stopped || !self->_grant.active) return;}
                NSString *stdoutText=ACRedactLocal(decoded(out),self->_keys);
                NSString *stderrText=started?ACRedactLocal(decoded(err),self->_keys):@"本机 Shell 未能启动，请检查起始目录是否存在。";
                NSUInteger cap=MAX(1,MIN(limit,32768));
                NSUInteger errorLimit=MIN(stderrText.length,MAX(cap/3,cap-MIN(cap,stdoutText.length)));
                NSDictionary *outcome=timedOut?@{@"type":@"timeout"}:@{@"type":@"exit",@"exit_code":@(exitCode)};
                done(@{@"stdout":bounded(stdoutText,cap-errorLimit),@"stderr":bounded(stderrText,errorLimit),@"outcome":outcome});
            });
        }
    });
}
@end

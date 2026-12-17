#import "History.h"
#import "MCP.h"
#include <sys/stat.h>

static NSURL *directory;
static NSURL *fileFor(uint64_t i) {
    return [directory URLByAppendingPathComponent:[NSString stringWithFormat:@"%llu.json",i]];
}
BOOL loadHistory(ACApp app) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *base = [manager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                        appropriateForURL:nil create:YES error:nil];
    if (!base) return NO;
    directory = [base URLByAppendingPathComponent:@"Aether Chat/Threads" isDirectory:YES];
    if (![manager createDirectoryAtURL:directory withIntermediateDirectories:YES
                           attributes:@{NSFilePosixPermissions:@0700} error:nil]) return NO;
    NSArray<NSURL *> *items = [manager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil
                                                      options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    BOOL ok = items != nil;
    for (NSURL *file in items) @autoreleasepool {
        if (![file.pathExtension isEqual:@"json"]) continue;
        uint64_t i = file.URLByDeletingPathExtension.lastPathComponent.longLongValue;
        if (!i || ![file.lastPathComponent isEqual:fileFor(i).lastPathComponent]) continue;
        struct stat st;
        if (lstat(file.fileSystemRepresentation,&st) || !S_ISREG(st.st_mode) || st.st_size > 8388608) {
            ok = NO; continue;
        }
        NSData *bytes = [NSData dataWithContentsOfURL:file];
        if (!bytes || !ac_restore(app,i,bytes.bytes,bytes.length)) ok = NO;
    }
    return ok;
}
int32_t mac_save(uint64_t i, const void *data, uint64_t n) {
    if (ACBridge) return [ACBridge record:i bytes:data length:n];
    if (!directory) return 0;
    NSURL *file = fileFor(i);
    NSData *bytes = [NSData dataWithBytes:data length:n];
    if (![bytes writeToURL:file options:NSDataWritingAtomic error:nil]) return 0;
    return chmod(file.fileSystemRepresentation,0600) == 0;
}
int32_t mac_delete(uint64_t i) {
    if (ACBridge) return 1;
    if (!directory) return 0;
    NSError *error = nil;
    BOOL ok=[NSFileManager.defaultManager removeItemAtURL:fileFor(i) error:&error] || error.code == NSFileNoSuchFileError;
    if (ok) mac_forget(i);
    return ok;
}

// AetherLang owns the state for the entire STA message loop. The host
// copies each borrowed buffer synchronously. See Core.cs for the opcodes.
#include "../mac/Aether.h"
typedef uint64_t (*Host)(int, uint64_t, const void *, uint64_t);
static Host host;
extern int main(void);
void __main(void) {} // no C++ static initializers
int ac_boot(Host h) { host=h; return main(); }

int32_t mac_platform(void) { return 2; }
int32_t mac_run(ACApp p) { return (int)host(0,(uintptr_t)p,0,0); }
uint64_t mac_millis(void) { return host(1,0,0,0); }
int32_t mac_key_mode(void) { return (int)host(2,0,0,0); }
void mac_edit_key(void) { host(3,0,0,0); }
void mac_watch(uint64_t i,const void *p,uint64_t n) { host(4,i,p,n); }
void mac_cancel_job(uint64_t i) { host(5,i,0,0); }
void mac_snapshot(const void *p,uint64_t n) { host(6,0,p,n); }
void mac_delta(uint64_t i,const void *p,uint64_t n) { host(7,i,p,n); }
void mac_note(const char *s) { host(8,0,s,0); }
int32_t mac_save(uint64_t i,const void *p,uint64_t n) { return (int)host(9,i,p,n); }
int32_t mac_delete(uint64_t i) { return (int)host(10,i,0,0); }
void mac_post(uint64_t i,const void *p,uint64_t n) { host(11,i,p,n); }
void mac_stop(void) { host(12,0,0,0); }
const char *mac_toolchain(void) { return (const char *)(uintptr_t)host(13,0,0,0); }
const char *mac_cocoa_way(void) { return (const char *)(uintptr_t)host(14,0,0,0); }
// The Windows host strips tool payloads before passing SSE events to ac_chunk.
const void *mac_compact(const void *p,uint64_t n,uint64_t *len) { *len=n;return p; }

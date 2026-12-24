#pragma once
#include <stdint.h>

// AetherLang owns the model. The platform borrows the pointer for mac_run's
// lifetime. All callbacks and in-flight URLSession state are main-thread only.
typedef void *ACApp;
const char *ac_guidance(void);
const char *ac_explanation(int32_t);
const char *mac_toolchain(void);
const char *mac_cocoa_way(void);
void ac_limits(ACApp, const void *, uint64_t);
void ac_local_progress(ACApp, uint64_t, const void *, uint64_t);
void ac_action(ACApp, const void *, uint64_t);
int32_t ac_restore(ACApp, uint64_t id, const void *, uint64_t);
int32_t ac_poll(ACApp, uint64_t, int32_t, const void *, uint64_t, int32_t);
void ac_quit(ACApp);
void ac_refresh(ACApp);
int32_t ac_wave(double seconds, float *output, uint64_t capacity);
int32_t ac_sky(double seconds, float *output, uint64_t capacity);
int32_t ac_chunk(ACApp, const void *, uint64_t);
void ac_end(ACApp, int32_t http, const void *, uint64_t);

uint64_t ac_price(uint64_t input,uint64_t cached,uint64_t output);
int32_t ac_pause(uint64_t cost,uint64_t rounds,uint64_t commands,uint64_t cents);
int32_t mac_platform(void);
int32_t mac_run(ACApp);
uint64_t mac_millis(void);
int32_t mac_key_mode(void);
void mac_edit_key(void);
void mac_watch(uint64_t, const void *, uint64_t);
void mac_cancel_job(uint64_t);
void mac_snapshot(const void *, uint64_t);
void mac_delta(uint64_t, const void *, uint64_t);
void mac_note(const char *);
int32_t mac_save(uint64_t, const void *, uint64_t);
int32_t mac_delete(uint64_t);
void mac_post(uint64_t, const void *, uint64_t);
void mac_stop(void);
const void *mac_compact(const void *,uint64_t,uint64_t *);
void mac_forget(uint64_t id);

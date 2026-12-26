#pragma once
#include <stdint.h>

int32_t isolated_probe_file(const char *path);
int32_t isolated_probe_network(uint16_t port);
int32_t isolated_probe_process(void);
int32_t isolated_probe_descriptors(void);
int32_t isolated_probe_handles(void);
int32_t isolated_probe_listen(void);
int32_t isolated_probe_is_running(int32_t process);
int32_t isolated_probe_memory(uint64_t bytes);
int32_t isolated_probe_identity(void);
int32_t isolated_probe_signal(int32_t process);
int32_t isolated_probe_end_helper(const char *program);
int32_t isolated_probe_windows(const char *name);
#ifdef __linux__
int32_t isolated_probe_filter(void);
#endif
void isolated_probe_spin(void);
void isolated_probe_crash(void);
void isolated_probe_fault(void);
void isolated_probe_overflow(void);

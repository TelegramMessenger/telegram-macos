#pragma once
#include <stdint.h>

typedef struct {
    int64_t process;
    int64_t job;
    int64_t input;
    int64_t output;
    int32_t failure;
    int64_t memory_watch;
    int32_t shows_window;
    int64_t report;
} isolated_process;

isolated_process isolated_process_launch(const char *program, int32_t cpu_seconds);
int32_t isolated_process_is_contained(isolated_process process);
int64_t isolated_process_allow_cpu(isolated_process process, int32_t seconds);
int32_t isolated_process_is_over_cpu(isolated_process process, int64_t limit);
void isolated_process_kill(isolated_process process);
void isolated_process_wait(isolated_process process);
void isolated_process_close(isolated_process process);
uint64_t isolated_process_culprit(isolated_process process);
int32_t isolated_process_report_crashes(isolated_process process);
uint64_t isolated_process_current_request(void);
void isolated_process_adopt_request(uint64_t request);

#if defined(__linux__) && !defined(__ANDROID__)
int32_t isolated_process_status_value(const char *path, const char *name);
int32_t isolated_process_end_status(isolated_process process, int32_t *signal);
#endif

#ifdef _WIN32
void isolated_process_share_file(const char *path);
isolated_process isolated_process_launch_window(const char *program, int32_t cpu_seconds);
#endif

isolated_process isolated_process_enter(void);
int64_t isolated_process_read(isolated_process process, uint8_t *bytes, int64_t count);
int32_t isolated_process_write(isolated_process process, const uint8_t *bytes, int64_t count);
_Noreturn void isolated_process_exit(int32_t status);

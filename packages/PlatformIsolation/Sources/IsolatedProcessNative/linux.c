#if defined(__linux__) && !defined(__ANDROID__)
#define _GNU_SOURCE
#include "IsolatedProcessNative.h"
#include <errno.h>
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <malloc.h>
#include <sched.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

enum { channel_descriptor = 3, report_descriptor = 4, spare_descriptor = 16 };
static const rlim_t memory_limit = (rlim_t)1 << 30;
static const rlim_t descriptor_limit = 32;
static const rlim_t stack_limit = (rlim_t)8 << 20;

static void limit(int resource, rlim_t soft, rlim_t hard) {
    struct rlimit value = { soft, hard };
    if (setrlimit(resource, &value)) _exit(EXIT_FAILURE);
}

static _Noreturn void become_helper(const char *program, int channel, int report, pid_t parent, int32_t cpu_seconds) {
    if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != parent || setsid() < 0) _exit(EXIT_FAILURE);
    int socket = fcntl(channel, F_DUPFD, spare_descriptor);
    int reporter = fcntl(report, F_DUPFD, spare_descriptor);
    int null = open("/dev/null", O_RDWR);
    int spare = null < 0 ? -1 : fcntl(null, F_DUPFD, spare_descriptor);
    if (socket < 0 || reporter < 0 || spare < 0) _exit(EXIT_FAILURE);
    for (int descriptor = 0; descriptor < channel_descriptor; descriptor++) {
        if (dup2(spare, descriptor) < 0) _exit(EXIT_FAILURE);
    }
    if (dup2(socket, channel_descriptor) < 0 || dup2(reporter, report_descriptor) < 0 || syscall(SYS_close_range, report_descriptor + 1, ~0U, 0)) _exit(EXIT_FAILURE);
    for (int number = 1; number < 32; number++) signal(number, SIG_DFL);
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
    struct rlimit stack;
    if (getrlimit(RLIMIT_STACK, &stack)) _exit(EXIT_FAILURE);
    if (stack.rlim_cur > stack_limit) limit(RLIMIT_STACK, stack_limit, stack_limit);
    limit(RLIMIT_AS, memory_limit, memory_limit);
    limit(RLIMIT_CPU, (rlim_t)cpu_seconds, RLIM_INFINITY);
    limit(RLIMIT_NOFILE, descriptor_limit, descriptor_limit);
    limit(RLIMIT_CORE, 0, 0);
    limit(RLIMIT_FSIZE, 0, 0);
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)) _exit(EXIT_FAILURE);
    char *const arguments[] = { (char *)program, NULL };
    char *const environment[] = { "SWIFT_BACKTRACE=enable=no", NULL };
    execve(program, arguments, environment);
    _exit(EXIT_FAILURE);
}

isolated_process isolated_process_launch(const char *program, int32_t cpu_seconds) {
    isolated_process process = { -1, -1, -1, -1, 0, .report = -1 };
    int channel[2], report[2];
    if (access(program, X_OK) || socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, channel)) {
        process.failure = errno;
        return process;
    }
    if (pipe2(report, O_CLOEXEC | O_NONBLOCK)) {
        process.failure = errno;
        close(channel[0]);
        close(channel[1]);
        return process;
    }
    pid_t parent = getpid(), child = fork();
    if (child == 0) become_helper(program, channel[1], report[1], parent, cpu_seconds);
    if (child < 0) {
        process.failure = errno;
        close(channel[0]);
        close(report[0]);
    } else {
        process.process = child;
        process.input = process.output = channel[0];
        process.report = report[0];
    }
    close(channel[1]);
    close(report[1]);
    return process;
}

int32_t isolated_process_status_value(const char *path, const char *name) {
    FILE *file = fopen(path, "re");
    if (!file) return -1;
    char *line = NULL;
    size_t capacity = 0, length = strlen(name);
    int32_t value = -1;
    while (value < 0 && getline(&line, &capacity, file) > 0) {
        if (!strncmp(line, name, length)) value = atoi(line + length);
    }
    free(line);
    fclose(file);
    return value;
}

int32_t isolated_process_is_contained(isolated_process process) {
    char path[64];
    snprintf(path, sizeof(path), "/proc/%d/status", (int)process.process);
    int inherited = isolated_process_status_value("/proc/thread-self/status", "Seccomp_filters:");
    return inherited >= 0 && isolated_process_status_value(path, "Seccomp_filters:") > inherited && isolated_process_status_value(path, "Seccomp:") == SECCOMP_MODE_FILTER
        && isolated_process_status_value(path, "NoNewPrivs:") == 1;
}

static int64_t cpu_seconds_used(isolated_process process) {
    clockid_t clock;
    struct timespec used;
    if (clock_getcpuclockid((pid_t)process.process, &clock) || clock_gettime(clock, &used)) return -1;
    return (int64_t)used.tv_sec;
}

int64_t isolated_process_allow_cpu(isolated_process process, int32_t seconds) {
    int64_t used = cpu_seconds_used(process);
    struct rlimit value = { (rlim_t)used + 1 + (rlim_t)seconds, RLIM_INFINITY };
    return used < 0 || prlimit((pid_t)process.process, RLIMIT_CPU, &value, NULL) ? 0 : (int64_t)value.rlim_cur;
}

int32_t isolated_process_is_over_cpu(isolated_process process, int64_t limit) { return cpu_seconds_used(process) > limit; }

void isolated_process_kill(isolated_process process) { kill((pid_t)process.process, SIGKILL); }

void isolated_process_wait(isolated_process process) {
    siginfo_t info;
    while (waitid(P_PID, (id_t)process.process, &info, WEXITED | WNOWAIT) && errno == EINTR) {}
}

int32_t isolated_process_end_status(isolated_process process, int32_t *signal) {
    siginfo_t info = { 0 };
    while (waitid(P_PID, (id_t)process.process, &info, WEXITED | WNOWAIT) && errno == EINTR) {}
    *signal = info.si_code == CLD_EXITED ? 0 : info.si_status;
    return info.si_code == CLD_EXITED ? info.si_status : 0;
}

void isolated_process_close(isolated_process process) {
    while (waitpid((pid_t)process.process, NULL, 0) < 0 && errno == EINTR) {}
    close((int)process.input);
    close((int)process.report);
}

uint64_t isolated_process_culprit(isolated_process process) {
    uint64_t request = 0;
    return read((int)process.report, &request, sizeof(request)) == sizeof(request) ? request : 0;
}

struct landlock_rules {
    uint64_t file;
    uint64_t network;
    uint64_t scope;
};

static int deny_files_and_network(void) {
    enum { create_ruleset = 444, restrict_self = 446, version_flag = 1 };
    long version = syscall(create_ruleset, NULL, 0, version_flag);
    if (version < 1) return -1;
    struct landlock_rules rules = { ((uint64_t)1 << 13) - 1, 0, 0 };
    if (version >= 2) rules.file |= 1 << 13;
    if (version >= 3) rules.file |= 1 << 14;
    if (version >= 4) rules.network = 3;
    if (version >= 5) rules.file |= 1 << 15;
    if (version >= 6) rules.scope = 3;
    size_t size = version >= 6 ? sizeof(rules) : version >= 4 ? offsetof(struct landlock_rules, scope) : offsetof(struct landlock_rules, network);
    int ruleset = (int)syscall(create_ruleset, &rules, size, 0);
    if (ruleset < 0) return -1;
    long result = syscall(restrict_self, ruleset, 0);
    close(ruleset);
    return result ? -1 : 0;
}

#if defined(__x86_64__)
#define SYSTEM_ARCHITECTURE AUDIT_ARCH_X86_64
#elif defined(__aarch64__)
#define SYSTEM_ARCHITECTURE AUDIT_ARCH_AARCH64
#endif

#define LOAD(offset) BPF_STMT(BPF_LD | BPF_W | BPF_ABS, (offset))
#define LOW(index) (offsetof(struct seccomp_data, args) + 8 * (index))
#define HIGH(index) (LOW(index) + 4)
#define EQUAL(value, yes, no) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (value), (yes), (no))
#define HAS(bits, yes, no) BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, (bits), (yes), (no))
#define ALLOW BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW)
#define REFUSE(code) BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | (code))
#define KILL BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS)

static const int allowed_calls[] = {
    SYS_read, SYS_readv, SYS_write, SYS_writev, SYS_close, SYS_lseek, SYS_fstat,
    SYS_munmap, SYS_mremap, SYS_madvise, SYS_brk,
    SYS_futex, SYS_set_robust_list, SYS_rseq, SYS_sched_yield, SYS_sched_getaffinity, SYS_getcpu,
    SYS_getpid, SYS_gettid, SYS_getuid, SYS_geteuid, SYS_getgid, SYS_getegid, SYS_uname, SYS_getrandom,
    SYS_rt_sigaction, SYS_rt_sigprocmask, SYS_rt_sigreturn, SYS_sigaltstack, SYS_restart_syscall,
    SYS_clock_gettime, SYS_clock_getres, SYS_clock_nanosleep, SYS_nanosleep, SYS_gettimeofday,
    SYS_epoll_create1, SYS_epoll_ctl, SYS_epoll_pwait, SYS_ppoll, SYS_eventfd2, SYS_timerfd_create, SYS_timerfd_settime,
    SYS_exit, SYS_exit_group,
#ifdef __x86_64__
    SYS_time, SYS_poll, SYS_epoll_wait, SYS_arch_prctl,
#endif
};

static int deny_system_calls(void) {
    const struct sock_filter start[] = {
        LOAD(offsetof(struct seccomp_data, arch)), EQUAL(SYSTEM_ARCHITECTURE, 1, 0), KILL,
        LOAD(offsetof(struct seccomp_data, nr)), BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, 0x40000000, 0, 1), KILL,
    };
    const struct sock_filter end[] = {
        EQUAL(SYS_mmap, 1, 0), EQUAL(SYS_mprotect, 0, 4), LOAD(LOW(2)), HAS(PROT_EXEC, 0, 1), REFUSE(EPERM), ALLOW,
        EQUAL(SYS_clone, 0, 4), LOAD(LOW(0)), HAS(CLONE_THREAD, 1, 0), REFUSE(EPERM), ALLOW,
        EQUAL(SYS_clone3, 0, 1), REFUSE(ENOSYS),
        EQUAL(SYS_fcntl, 0, 9), LOAD(LOW(1)), EQUAL(F_DUPFD, 6, 0), EQUAL(F_DUPFD_CLOEXEC, 5, 0), EQUAL(F_GETFD, 4, 0), EQUAL(F_SETFD, 3, 0), EQUAL(F_GETFL, 2, 0), EQUAL(F_SETFL, 1, 0), REFUSE(EPERM), ALLOW,
        EQUAL(SYS_prctl, 0, 4), LOAD(LOW(0)), EQUAL(PR_SET_NAME, 1, 0), REFUSE(EPERM), ALLOW,
        EQUAL(SYS_tgkill, 0, 4), LOAD(LOW(0)), EQUAL((uint32_t)getpid(), 1, 0), REFUSE(EPERM), ALLOW,
        EQUAL(SYS_prlimit64, 0, 8), LOAD(LOW(0)), EQUAL(0, 0, 4), LOAD(LOW(2)), EQUAL(0, 0, 2), LOAD(HIGH(2)), EQUAL(0, 1, 0), REFUSE(EPERM), ALLOW,
        REFUSE(EPERM),
    };
    enum { allowed_count = sizeof(allowed_calls) / sizeof(*allowed_calls), start_count = sizeof(start) / sizeof(*start), end_count = sizeof(end) / sizeof(*end) };
    struct sock_filter filter[start_count + 2 * allowed_count + end_count];
    memcpy(filter, start, sizeof(start));
    for (int index = 0; index < allowed_count; index++) {
        filter[start_count + 2 * index] = (struct sock_filter)EQUAL((uint32_t)allowed_calls[index], 0, 1);
        filter[start_count + 2 * index + 1] = (struct sock_filter)ALLOW;
    }
    memcpy(filter + start_count + 2 * allowed_count, end, sizeof(end));
    struct sock_fprog program = { sizeof(filter) / sizeof(*filter), filter };
    return (int)syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_TSYNC, &program);
}

static int still_reaches_out(void) {
    if (open("/", O_RDONLY | O_CLOEXEC) >= 0 || open("/proc/self/status", O_RDONLY | O_CLOEXEC) >= 0) return 1;
    return socket(AF_INET, SOCK_STREAM, 0) >= 0 || socket(AF_UNIX, SOCK_STREAM, 0) >= 0 || prctl(PR_GET_SECCOMP) != -1;
}

isolated_process isolated_process_enter(void) {
    isolated_process process = { getpid(), -1, channel_descriptor, channel_descriptor, 1, .report = report_descriptor };
    int type = 0;
    socklen_t size = sizeof(type);
    if (getsockopt(channel_descriptor, SOL_SOCKET, SO_TYPE, &type, &size) || type != SOCK_STREAM) return process;
    if (isolated_process_status_value("/proc/self/status", "Threads:") != 1 || mallopt(M_ARENA_MAX, 1) != 1) return process;
    if (syscall(SYS_close_range, report_descriptor + 1, ~0U, 0) || prctl(PR_SET_DUMPABLE, 0) || prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)) return process;
    if (deny_files_and_network() || deny_system_calls() || still_reaches_out()) return process;
    process.failure = 0;
    return process;
}
#endif

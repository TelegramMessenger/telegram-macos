#ifdef __linux__
#define _GNU_SOURCE
#endif
#include "IsolatedServiceProbes.h"
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <tlhelp32.h>
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "ws2_32.lib")

int32_t isolated_probe_file(const char *path) {
    HANDLE file = CreateFileA(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (file == INVALID_HANDLE_VALUE) return (int32_t)GetLastError();
    CloseHandle(file);
    return 0;
}

int32_t isolated_probe_network(uint16_t port) {
    WSADATA data;
    int failure = WSAStartup(MAKEWORD(2, 2), &data);
    if (failure) return failure;
    SOCKET handle = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (handle == INVALID_SOCKET) return WSAGetLastError();
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    u_long nonblocking = 1;
    struct timeval limit = { 1, 0 };
    fd_set writable, failed;
    FD_ZERO(&writable);
    FD_ZERO(&failed);
    FD_SET(handle, &writable);
    FD_SET(handle, &failed);
    ioctlsocket(handle, FIONBIO, &nonblocking);
    int result = connect(handle, (struct sockaddr *)&address, sizeof(address)) == 0 ? 0 : WSAGetLastError();
    if (result == WSAEWOULDBLOCK) result = select(0, NULL, &writable, &failed, &limit) == 1 && FD_ISSET(handle, &writable) ? 0 : WSAETIMEDOUT;
    closesocket(handle);
    return result;
}

int32_t isolated_probe_process(void) {
    STARTUPINFOA startup;
    PROCESS_INFORMATION child;
    char command[] = "C:\\Windows\\System32\\cmd.exe /c exit";
    memset(&startup, 0, sizeof(startup));
    startup.cb = sizeof(startup);
    if (!CreateProcessA(NULL, command, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &startup, &child)) return (int32_t)GetLastError();
    TerminateProcess(child.hProcess, 0);
    CloseHandle(child.hThread);
    CloseHandle(child.hProcess);
    return 0;
}

int32_t isolated_probe_descriptors(void) { return 0; }

int32_t isolated_probe_end_helper(const char *program) {
    int32_t ended = 0;
    size_t length = strlen(program);
    PROCESSENTRY32 entry = { .dwSize = sizeof(entry) };
    HANDLE processes = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (processes == INVALID_HANDLE_VALUE) return 0;
    for (BOOL found = Process32First(processes, &entry); found; found = Process32Next(processes, &entry)) {
        if (entry.th32ParentProcessID != GetCurrentProcessId() || _strnicmp(entry.szExeFile, program, length) || _stricmp(entry.szExeFile + length, ".exe")) continue;
        HANDLE helper = OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, entry.th32ProcessID);
        if (helper && TerminateProcess(helper, 1) && WaitForSingleObject(helper, 5000) == WAIT_OBJECT_0) ended++;
        if (helper) CloseHandle(helper);
    }
    CloseHandle(processes);
    return ended;
}

int32_t isolated_probe_handles(void) {
    DWORD count = 0;
    return GetProcessHandleCount(GetCurrentProcess(), &count) ? (int32_t)count : 0;
}

int32_t isolated_probe_is_running(int32_t process) {
    HANDLE handle = OpenProcess(SYNCHRONIZE, FALSE, (DWORD)process);
    if (!handle) return 0;
    int32_t running = WaitForSingleObject(handle, 0) == WAIT_TIMEOUT;
    CloseHandle(handle);
    return running;
}

int32_t isolated_probe_identity(void) { return (int32_t)GetCurrentProcessId(); }

int32_t isolated_probe_signal(int32_t process) {
    HANDLE handle = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)process);
    if (!handle) return (int32_t)GetLastError();
    CloseHandle(handle);
    return 0;
}

static int32_t probe_screen(void) {
    HDC screen = GetDC(NULL), copy = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, 16, 16);
    HGDIOBJ previous = bitmap ? SelectObject(copy, bitmap) : NULL;
    int32_t result = previous && BitBlt(copy, 0, 0, 16, 16, screen, 0, 0, SRCCOPY) ? 0 : 1;
    if (previous) SelectObject(copy, previous);
    if (bitmap) DeleteObject(bitmap);
    if (copy) DeleteDC(copy);
    if (screen) ReleaseDC(NULL, screen);
    return result;
}

static int32_t probe_registry(void) {
    HKEY key;
    LSTATUS result = RegOpenKeyExA(HKEY_CURRENT_USER, "Software", 0, KEY_SET_VALUE, &key);
    if (result == ERROR_SUCCESS) RegCloseKey(key);
    return (int32_t)result;
}

static int32_t probe_open(DWORD process) {
    const DWORD rights[] = { PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_VM_READ, PROCESS_VM_WRITE, PROCESS_DUP_HANDLE, PROCESS_TERMINATE };
    for (int index = 0; index < 5; index++) {
        HANDLE handle = OpenProcess(rights[index], FALSE, process);
        if (!handle) continue;
        CloseHandle(handle);
        return 0;
    }
    return (int32_t)GetLastError();
}

static int32_t probe_sections(void) {
    for (int count = 0; count < 8; count++) {
        if (!CreateFileMappingW(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, 256 << 20, NULL)) return (int32_t)GetLastError();
    }
    Sleep(5000);
    return 0;
}

int32_t isolated_probe_windows(const char *name) {
    if (strcmp(name, "screen") == 0) return probe_screen();
    if (strcmp(name, "registry") == 0) return probe_registry();
    if (strcmp(name, "sections") == 0) return probe_sections();
    return strncmp(name, "open:", 5) == 0 ? probe_open(strtoul(name + 5, NULL, 10)) : -1;
}
#else
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

int32_t isolated_probe_file(const char *path) {
    int file = open(path, O_RDONLY | O_CLOEXEC);
    if (file < 0) return errno;
    close(file);
    return 0;
}

int32_t isolated_probe_network(uint16_t port) {
    int handle = socket(AF_INET, SOCK_STREAM, 0);
    if (handle < 0) return errno;
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int result = connect(handle, (struct sockaddr *)&address, sizeof(address)) == 0 ? 0 : errno;
    close(handle);
    return result;
}

int32_t isolated_probe_process(void) {
    char *arguments[] = { "sh", "-c", "exit 0", NULL };
    char *environment[] = { NULL };
    pid_t child = 0;
    int failure = posix_spawn(&child, "/bin/sh", NULL, NULL, arguments, environment);
    if (failure) return failure;
    int status = 0;
    waitpid(child, &status, 0);
    return WIFEXITED(status) && WEXITSTATUS(status) == 0 ? 0 : EPERM;
}

int32_t isolated_probe_descriptors(void) {
    int32_t count = 0;
    struct stat info;
    for (int descriptor = 4; descriptor < 4096; descriptor++) {
        if (fstat(descriptor, &info) == 0 && (info.st_mode & S_IFMT) != 0 && !(descriptor == 4 && S_ISFIFO(info.st_mode))) count++;
    }
    return count;
}

int32_t isolated_probe_handles(void) {
    int32_t count = 0;
    for (int descriptor = 0; descriptor < 4096; descriptor++) {
        if (fcntl(descriptor, F_GETFD) >= 0) count++;
    }
    return count;
}

int32_t isolated_probe_is_running(int32_t process) { return kill(process, 0) == 0 || errno == EPERM; }

int32_t isolated_probe_identity(void) { return (int32_t)getuid(); }

int32_t isolated_probe_signal(int32_t process) {
    return kill(process, 0) == 0 || fcntl(0, F_SETOWN, process) == 0 ? 0 : errno;
}
int32_t isolated_probe_windows(const char *name) { return -1; }

int32_t isolated_probe_end_helper(const char *program) {
    int32_t ended = 0;
    DIR *processes = opendir("/proc");
    for (struct dirent *entry = processes ? readdir(processes) : NULL; entry; entry = readdir(processes)) {
        char path[64], name[32] = "";
        int helper = atoi(entry->d_name), parent = 0;
        snprintf(path, sizeof(path), "/proc/%d/stat", helper);
        FILE *status = helper > 0 ? fopen(path, "r") : NULL;
        if (!status) continue;
        if (fscanf(status, "%*d (%31[^)]) %*c %d", name, &parent) == 2 && parent == getpid() && !strncmp(name, program, 15) && kill(helper, SIGKILL) == 0) ended++;
        fclose(status);
    }
    if (processes) closedir(processes);
    return ended;
}

#ifdef __linux__
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <sys/prctl.h>
#include <sys/syscall.h>

int32_t isolated_probe_filter(void) {
    struct sock_filter allow = BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW);
    struct sock_fprog program = { 1, &allow };
    if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)) return errno;
    return syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_TSYNC, &program) ? errno : 0;
}
#endif
#endif

int32_t isolated_probe_listen(void) {
#ifdef _WIN32
    WSADATA data;
    if (WSAStartup(MAKEWORD(2, 2), &data)) return -1;
#endif
    struct sockaddr_in address;
    socklen_t size = sizeof(address);
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int handle = (int)socket(AF_INET, SOCK_STREAM, 0);
    if (handle < 0 || bind(handle, (struct sockaddr *)&address, sizeof(address)) || listen(handle, 8)) return -1;
    return getsockname(handle, (struct sockaddr *)&address, &size) ? -1 : ntohs(address.sin_port);
}

int32_t isolated_probe_memory(uint64_t bytes) {
    volatile char *block = malloc((size_t)bytes);
    if (!block) return 1;
    for (uint64_t index = 0; index < bytes; index += 4096) block[index] = 1;
    free((void *)block);
    return 0;
}

void isolated_probe_spin(void) {
#ifdef SIGXCPU
    signal(SIGXCPU, SIG_IGN);
#endif
    volatile uint64_t count = 0;
    for (;;) count++;
}

void isolated_probe_crash(void) { abort(); }

void isolated_probe_fault(void) {
    volatile int *volatile nowhere = 0;
    *nowhere = 1;
}

static uint32_t isolated_probe_descend(uint32_t depth) {
    volatile uint8_t frame[4096];
    frame[0] = (uint8_t)depth;
    return depth ? isolated_probe_descend(depth + 1) + frame[0] : 0;
}

void isolated_probe_overflow(void) { isolated_probe_descend(1); }

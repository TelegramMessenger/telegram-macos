#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include "IsolatedProcessNative.h"
#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <stdio.h>
#include <stdlib.h>
#include <userenv.h>
#include <wchar.h>
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "userenv.lib")

static const SIZE_T memory_limit = (SIZE_T)1 << 30;
static const DWORD memory_check_interval = 250;
static const JOBOBJECTINFOCLASS job_memory_information = JobObjectReserved11Information;
static const wchar_t channel_variable[] = L"TG_ISOLATED_CHANNEL";
enum { path_capacity = 1024 };

typedef struct {
    SIZE_T private_bytes;
    SIZE_T peak_private_bytes;
    SIZE_T shared_bytes;
    SIZE_T reserved[2];
} job_memory_usage;

static HANDLE handle_of(int64_t value) { return (HANDLE)(intptr_t)value; }

static BOOL limit_job(HANDLE job, int64_t cpu_time) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = { 0 };
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_ACTIVE_PROCESS | JOB_OBJECT_LIMIT_PROCESS_MEMORY
        | JOB_OBJECT_LIMIT_PROCESS_TIME | JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
    limits.BasicLimitInformation.ActiveProcessLimit = 1;
    limits.BasicLimitInformation.PerProcessUserTimeLimit.QuadPart = cpu_time;
    limits.ProcessMemoryLimit = memory_limit;
    return SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits));
}

static HANDLE create_job(int32_t cpu_seconds) {
    JOBOBJECT_BASIC_UI_RESTRICTIONS interface_limits = { JOB_OBJECT_UILIMIT_DESKTOP | JOB_OBJECT_UILIMIT_DISPLAYSETTINGS | JOB_OBJECT_UILIMIT_EXITWINDOWS
        | JOB_OBJECT_UILIMIT_GLOBALATOMS | JOB_OBJECT_UILIMIT_HANDLES | JOB_OBJECT_UILIMIT_READCLIPBOARD | JOB_OBJECT_UILIMIT_SYSTEMPARAMETERS
        | JOB_OBJECT_UILIMIT_WRITECLIPBOARD };
    HANDLE job = CreateJobObjectW(NULL, NULL);
    if (job && limit_job(job, (int64_t)cpu_seconds * 10000000)
        && SetInformationJobObject(job, JobObjectBasicUIRestrictions, &interface_limits, sizeof(interface_limits))) return job;
    if (job) CloseHandle(job);
    return NULL;
}

static BOOL is_contained(HANDLE process, HANDLE job) {
    HANDLE token = NULL;
    DWORD container = 0, size = 0;
    BOOL in_job = FALSE;
    union { TOKEN_GROUPS groups; BYTE bytes[1024]; } capabilities;
    if (!IsProcessInJob(process, job, &in_job) || !in_job || !OpenProcessToken(process, TOKEN_QUERY, &token)) return FALSE;
    BOOL result = GetTokenInformation(token, TokenIsAppContainer, &container, sizeof(container), &size) && container
        && GetTokenInformation(token, TokenCapabilities, &capabilities, sizeof(capabilities), &size) && capabilities.groups.GroupCount == 0;
    CloseHandle(token);
    return result;
}

static void CALLBACK check_memory(PTP_CALLBACK_INSTANCE instance, void *job, PTP_TIMER timer) {
    job_memory_usage usage = { 0 };
    if (QueryInformationJobObject(job, job_memory_information, &usage, sizeof(usage), NULL)
        && usage.private_bytes + usage.shared_bytes > memory_limit) TerminateJobObject(job, EXIT_FAILURE);
}

static PTP_TIMER watch_memory(HANDLE job) {
    ULARGE_INTEGER now = { 0 };
    PTP_TIMER timer = CreateThreadpoolTimer(check_memory, job, NULL);
    if (timer) SetThreadpoolTimer(timer, (FILETIME *)&now, memory_check_interval, memory_check_interval / 4);
    return timer;
}

static void stop_watching(PTP_TIMER timer) {
    if (!timer) return;
    SetThreadpoolTimer(timer, NULL, 0, 0);
    WaitForThreadpoolTimerCallbacks(timer, TRUE);
    CloseThreadpoolTimer(timer);
}

static BOOL allow_containers(PACL current, DWORD rights, DWORD inheritance, PACL *allowed) {
    BYTE every_container[SECURITY_MAX_SID_SIZE];
    DWORD size = sizeof(every_container);
    if (!current || !CreateWellKnownSid(WinBuiltinAnyPackageSid, NULL, every_container, &size)) return FALSE;
    for (DWORD index = 0; index < current->AceCount; index++) {
        ACCESS_ALLOWED_ACE *entry = NULL;
        if (GetAce(current, index, (void **)&entry) && entry->Header.AceType == ACCESS_ALLOWED_ACE_TYPE && !(entry->Header.AceFlags & INHERIT_ONLY_ACE)
            && (entry->Header.AceFlags & inheritance) == inheritance && (entry->Mask & rights) == rights && EqualSid(&entry->SidStart, every_container)) return FALSE;
    }
    EXPLICIT_ACCESSW access = { rights, GRANT_ACCESS, inheritance, { NULL, NO_MULTIPLE_TRUSTEE, TRUSTEE_IS_SID, TRUSTEE_IS_UNKNOWN, (LPWSTR)every_container } };
    return SetEntriesInAclW(1, &access, current, allowed) == ERROR_SUCCESS;
}

static void share_window_station(void) {
    HWINSTA station = GetProcessWindowStation();
    USEROBJECTFLAGS flags = { 0 };
    PSECURITY_DESCRIPTOR descriptor = NULL;
    PACL current = NULL, allowed = NULL;
    DWORD size = 0;
    if (!station || !GetUserObjectInformationW(station, UOI_FLAGS, &flags, sizeof(flags), &size) || flags.dwFlags & WSF_VISIBLE) return;
    if (GetSecurityInfo(station, SE_WINDOW_OBJECT, DACL_SECURITY_INFORMATION, NULL, NULL, &current, NULL, &descriptor) != ERROR_SUCCESS) return;
    if (allow_containers(current, WINSTA_READATTRIBUTES, NO_INHERITANCE, &allowed)) {
        SetSecurityInfo(station, SE_WINDOW_OBJECT, DACL_SECURITY_INFORMATION, NULL, NULL, allowed, NULL);
        LocalFree(allowed);
    }
    LocalFree(descriptor);
}

static void share_file(wchar_t *path, DWORD rights, DWORD inheritance) {
    PSECURITY_DESCRIPTOR descriptor = NULL;
    PACL current = NULL, allowed = NULL;
    if (GetNamedSecurityInfoW(path, SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, NULL, NULL, &current, NULL, &descriptor) != ERROR_SUCCESS) return;
    if (allow_containers(current, rights, inheritance, &allowed)) {
        SetNamedSecurityInfoW(path, SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, NULL, NULL, allowed, NULL);
        LocalFree(allowed);
    }
    LocalFree(descriptor);
}

static void share_files(wchar_t *path, size_t folder, const wchar_t *pattern, DWORD rights, DWORD inheritance) {
    WIN32_FIND_DATAW found;
    size_t length = wcslen(pattern) + 1;
    if (folder + length > path_capacity) return;
    wmemcpy(path + folder, pattern, length);
    HANDLE search = FindFirstFileW(path, &found);
    if (search == INVALID_HANDLE_VALUE) return;
    do {
        length = wcslen(found.cFileName) + 1;
        BOOL is_folder = (found.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
        if (found.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT || folder + length > path_capacity) continue;
        if (is_folder && (!inheritance || !wcscmp(found.cFileName, L".") || !wcscmp(found.cFileName, L".."))) continue;
        wmemcpy(path + folder, found.cFileName, length);
        share_file(path, rights, is_folder ? inheritance : NO_INHERITANCE);
        if (!is_folder) continue;
        path[folder + length - 1] = L'\\';
        share_files(path, folder + length, pattern, rights, inheritance);
    } while (FindNextFileW(search, &found));
    FindClose(search);
}

static void share_files_once(const wchar_t *folder) {
    typedef struct searched { struct searched *next; wchar_t path[path_capacity]; } searched;
    static SRWLOCK lock = SRWLOCK_INIT;
    static searched *folders;
    wchar_t path[path_capacity];
    int length = swprintf(path, path_capacity, L"%ls\\", folder);
    if (length <= 0) return;
    AcquireSRWLockExclusive(&lock);
    searched *known = folders;
    while (known && wcscmp(known->path, path)) known = known->next;
    if (!known) {
        known = malloc(sizeof(*known));
        if (known) {
            known->next = folders;
            wmemcpy(known->path, path, (size_t)length + 1);
            folders = known;
        }
        share_files(path, (size_t)length, L"*", FILE_GENERIC_READ, SUB_CONTAINERS_AND_OBJECTS_INHERIT);
    }
    ReleaseSRWLockExclusive(&lock);
}

static void share_libraries(const wchar_t *program) {
    static SRWLOCK lock = SRWLOCK_INIT;
    static wchar_t shared[path_capacity];
    wchar_t path[path_capacity];
    size_t folder = wcslen(program);
    while (folder && !wcschr(L"\\/", program[folder - 1])) folder--;
    if (!folder || folder >= path_capacity) return;
    wmemcpy(path, program, folder);
    path[folder] = 0;
    AcquireSRWLockExclusive(&lock);
    if (!wcscmp(shared, path)) {
        ReleaseSRWLockExclusive(&lock);
        return;
    }
    wmemcpy(shared, path, folder + 1);
    share_file(path, FILE_READ_ATTRIBUTES | SYNCHRONIZE, NO_INHERITANCE);
    share_files(path, folder, L"*.dll", FILE_GENERIC_READ | FILE_GENERIC_EXECUTE, NO_INHERITANCE);
    ReleaseSRWLockExclusive(&lock);
}

static wchar_t desktop_name[48];
static SRWLOCK profile_lock = SRWLOCK_INIT;

static void wait_for_profiles(void) { AcquireSRWLockExclusive(&profile_lock); }

static BOOL CALLBACK wait_at_exit(PINIT_ONCE once, void *parameter, void **context) { return atexit(wait_for_profiles) == 0; }

static BOOL CALLBACK create_desktop(PINIT_ONCE once, void *parameter, void **context) {
    SECURITY_ATTRIBUTES access = { sizeof(access), NULL, FALSE };
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(L"D:P(A;;GA;;;SY)(A;;GA;;;OW)(A;;0x81;;;AC)S:(ML;;NW;;;LW)", SDDL_REVISION_1,
                                                              &access.lpSecurityDescriptor, NULL)) return FALSE;
    swprintf(desktop_name, sizeof(desktop_name) / sizeof(*desktop_name), L"Telegram.IsolatedHelper.%lu", GetCurrentProcessId());
    HDESK desktop = CreateDesktopW(desktop_name, NULL, NULL, 0, GENERIC_ALL, &access);
    LocalFree(access.lpSecurityDescriptor);
    if (!desktop) return FALSE;
    share_window_station();
    return TRUE;
}

static PSID create_container(wchar_t *name, size_t capacity) {
    static volatile LONG launches = 0;
    PSID identity = NULL;
    swprintf(name, capacity, L"Telegram.IsolatedHelper.%lu.%lu", GetCurrentProcessId(), (DWORD)InterlockedIncrement(&launches));
    HRESULT result = CreateAppContainerProfile(name, name, name, NULL, 0, &identity);
    if (result == HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS) && SUCCEEDED(DeleteAppContainerProfile(name))) {
        result = CreateAppContainerProfile(name, name, name, NULL, 0, &identity);
    }
    return SUCCEEDED(result) ? identity : NULL;
}

static BOOL create_helper(wchar_t *program, HANDLE input, HANDLE output, HANDLE report, HANDLE job, BOOL shows_window, PROCESS_INFORMATION *helper) {
    HANDLE inherited[] = { input, output, report };
    SECURITY_CAPABILITIES container = { 0 };
    DWORD no_children = PROCESS_CREATION_CHILD_PROCESS_RESTRICTED;
    DWORD64 mitigations = PROCESS_CREATION_MITIGATION_POLICY_PROHIBIT_DYNAMIC_CODE_ALWAYS_ON | PROCESS_CREATION_MITIGATION_POLICY_EXTENSION_POINT_DISABLE_ALWAYS_ON
        | PROCESS_CREATION_MITIGATION_POLICY_IMAGE_LOAD_NO_REMOTE_ALWAYS_ON | PROCESS_CREATION_MITIGATION_POLICY_IMAGE_LOAD_NO_LOW_LABEL_ALWAYS_ON;
    static INIT_ONCE desktop = INIT_ONCE_STATIC_INIT, profiles = INIT_ONCE_STATIC_INIT;
    STARTUPINFOEXW startup = { 0 };
    wchar_t name[64], root[MAX_PATH], environment[2 * MAX_PATH + 128];
    const size_t capacity = sizeof(environment) / sizeof(*environment);
    UINT length = GetSystemWindowsDirectoryW(root, MAX_PATH);
    if (!length || length >= MAX_PATH) return FALSE;
    int count = swprintf(environment, capacity, L"LOCALAPPDATA=%ls", root) + 1;
    count += swprintf(environment + count, capacity - count, L"SystemRoot=%ls", root) + 1;
    count += swprintf(environment + count, capacity - count, L"%ls=%llu,%llu,%d,%llu", channel_variable,
                      (unsigned long long)(uintptr_t)input, (unsigned long long)(uintptr_t)output, shows_window, (unsigned long long)(uintptr_t)report) + 1;
    environment[count] = 0;
    SIZE_T size = 0;
    BOOL started = FALSE;
    if (!InitOnceExecuteOnce(&profiles, wait_at_exit, NULL, NULL)) return FALSE;
    if (!shows_window && !InitOnceExecuteOnce(&desktop, create_desktop, NULL, NULL)) return FALSE;
    share_libraries(program);
    share_file(program, FILE_GENERIC_READ | FILE_GENERIC_EXECUTE, NO_INHERITANCE);
    InitializeProcThreadAttributeList(NULL, 5, 0, &size);
    startup.StartupInfo.cb = sizeof(startup);
    startup.StartupInfo.lpDesktop = shows_window ? NULL : desktop_name;
    startup.lpAttributeList = malloc(size);
    if (!startup.lpAttributeList || !InitializeProcThreadAttributeList(startup.lpAttributeList, 5, 0, &size)) goto finish;
    AcquireSRWLockShared(&profile_lock);
    if ((container.AppContainerSid = create_container(name, sizeof(name) / sizeof(*name)))
        && UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES, &container, sizeof(container), NULL, NULL)
        && UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST, &job, sizeof(job), NULL, NULL)
        && UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited, sizeof(inherited), NULL, NULL)
        && UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY, &no_children, sizeof(no_children), NULL, NULL)
        && UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_MITIGATION_POLICY, &mitigations, sizeof(mitigations), NULL, NULL)) {
        started = CreateProcessW(program, NULL, NULL, NULL, TRUE, EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT | CREATE_SUSPENDED | DETACHED_PROCESS,
                                 environment, root, &startup.StartupInfo, helper);
    }
    BOOL is_clean = container.AppContainerSid && SUCCEEDED(DeleteAppContainerProfile(name));
    ReleaseSRWLockShared(&profile_lock);
    if (started && !(is_clean && is_contained(helper->hProcess, job) && ResumeThread(helper->hThread) != (DWORD)-1)) {
        TerminateProcess(helper->hProcess, EXIT_FAILURE);
        CloseHandle(helper->hProcess);
        started = FALSE;
        SetLastError(ERROR_ACCESS_DENIED);
    }
    if (helper->hThread) CloseHandle(helper->hThread);
    DeleteProcThreadAttributeList(startup.lpAttributeList);
finish:
    if (container.AppContainerSid) FreeSid(container.AppContainerSid);
    free(startup.lpAttributeList);
    return started;
}

static wchar_t *wide_path(const char *path) {
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    wchar_t *wide = length > 0 ? malloc((size_t)length * sizeof(wchar_t)) : NULL;
    if (wide) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, length);
    return wide;
}

void isolated_process_share_file(const char *path) {
    wchar_t *file = wide_path(path);
    DWORD attributes = file ? GetFileAttributesW(file) : INVALID_FILE_ATTRIBUTES;
    if (attributes != INVALID_FILE_ATTRIBUTES && !(attributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
        BOOL is_folder = (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
        share_file(file, FILE_GENERIC_READ, is_folder ? SUB_CONTAINERS_AND_OBJECTS_INHERIT : NO_INHERITANCE);
        if (is_folder) share_files_once(file);
    }
    free(file);
}

static isolated_process launch(const char *program, int32_t cpu_seconds, BOOL shows_window) {
    isolated_process process = { 0, 0, 0, 0, ERROR_INVALID_PARAMETER };
    PTP_TIMER memory_watch = NULL;
    HANDLE child_input = NULL, child_output = NULL, child_report = NULL, input = NULL, output = NULL, report = NULL, job = NULL;
    PROCESS_INFORMATION helper = { 0 };
    wchar_t *path = wide_path(program);
    if (!path) return process;
    SetErrorMode(GetErrorMode() | SEM_FAILCRITICALERRORS | SEM_NOOPENFILEERRORBOX);
    if (CreatePipe(&child_input, &output, NULL, 1 << 16) && CreatePipe(&input, &child_output, NULL, 1 << 16) && CreatePipe(&report, &child_report, NULL, 64)
        && SetHandleInformation(child_report, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT)
        && SetHandleInformation(child_input, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT) && SetHandleInformation(child_output, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT)
        && (job = create_job(cpu_seconds)) && (memory_watch = watch_memory(job)) && create_helper(path, child_input, child_output, child_report, job, shows_window, &helper)) {
        process = (isolated_process){ (intptr_t)helper.hProcess, (intptr_t)job, (intptr_t)input, (intptr_t)output, 0, (intptr_t)memory_watch, shows_window, (intptr_t)report };
        if (shows_window) AllowSetForegroundWindow(helper.dwProcessId);
    } else {
        process.failure = GetLastError() ? (int32_t)GetLastError() : ERROR_ACCESS_DENIED;
        if (input) CloseHandle(input);
        if (output) CloseHandle(output);
        if (report) CloseHandle(report);
        stop_watching(memory_watch);
        if (job) CloseHandle(job);
    }
    if (child_input) CloseHandle(child_input);
    if (child_output) CloseHandle(child_output);
    if (child_report) CloseHandle(child_report);
    free(path);
    return process;
}

isolated_process isolated_process_launch(const char *program, int32_t cpu_seconds) { return launch(program, cpu_seconds, FALSE); }

isolated_process isolated_process_launch_window(const char *program, int32_t cpu_seconds) { return launch(program, cpu_seconds, TRUE); }

int32_t isolated_process_is_contained(isolated_process process) { return is_contained(handle_of(process.process), handle_of(process.job)); }

int64_t isolated_process_allow_cpu(isolated_process process, int32_t seconds) {
    JOBOBJECT_BASIC_ACCOUNTING_INFORMATION used;
    if (!QueryInformationJobObject(handle_of(process.job), JobObjectBasicAccountingInformation, &used, sizeof(used), NULL)) return 0;
    limit_job(handle_of(process.job), used.TotalUserTime.QuadPart + (int64_t)seconds * 10000000);
    return 0;
}

int32_t isolated_process_is_over_cpu(isolated_process process, int64_t limit) { return 0; }

void isolated_process_kill(isolated_process process) {
    TerminateJobObject(handle_of(process.job), EXIT_FAILURE);
    CancelIoEx(handle_of(process.input), NULL);
    CancelIoEx(handle_of(process.output), NULL);
}

void isolated_process_wait(isolated_process process) { WaitForSingleObject(handle_of(process.process), INFINITE); }

uint64_t isolated_process_culprit(isolated_process process) {
    uint64_t request = 0;
    DWORD available = 0, received = 0;
    BOOL is_named = PeekNamedPipe(handle_of(process.report), NULL, 0, NULL, &available, NULL) && available >= sizeof(request)
        && ReadFile(handle_of(process.report), &request, sizeof(request), &received, NULL) && received == sizeof(request);
    return is_named ? request : 0;
}

void isolated_process_close(isolated_process process) {
    stop_watching((PTP_TIMER)(intptr_t)process.memory_watch);
    CloseHandle(handle_of(process.input));
    CloseHandle(handle_of(process.output));
    CloseHandle(handle_of(process.report));
    CloseHandle(handle_of(process.process));
    CloseHandle(handle_of(process.job));
}

isolated_process isolated_process_enter(void) {
    isolated_process process = { 0, 0, 0, 0, ERROR_ACCESS_DENIED };
    wchar_t channel[64];
    unsigned long long input = 0, output = 0, report = 0;
    int shows_window = 0;
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX | SEM_NOOPENFILEERRORBOX);
    _set_abort_behavior(0, _WRITE_ABORT_MSG | _CALL_REPORTFAULT);
    DWORD length = GetEnvironmentVariableW(channel_variable, channel, 64);
    if (!length || length >= 64 || swscanf_s(channel, L"%llu,%llu,%d,%llu", &input, &output, &shows_window, &report) != 4) return process;
    HANDLE handles[] = { (HANDLE)(uintptr_t)input, (HANDLE)(uintptr_t)output, (HANDLE)(uintptr_t)report };
    for (int index = 0; index < 3; index++) {
        if (GetFileType(handles[index]) != FILE_TYPE_PIPE || !SetHandleInformation(handles[index], HANDLE_FLAG_INHERIT, 0)) return process;
    }
    if (!is_contained(GetCurrentProcess(), NULL)) return process;
    process = (isolated_process){ (intptr_t)GetCurrentProcess(), 0, (int64_t)input, (int64_t)output, 0, 0, shows_window, (int64_t)report };
    return process;
}

int64_t isolated_process_read(isolated_process process, uint8_t *bytes, int64_t count) {
    DWORD received = 0;
    return ReadFile(handle_of(process.input), bytes, (DWORD)count, &received, NULL) ? (int64_t)received : -1;
}

int32_t isolated_process_write(isolated_process process, const uint8_t *bytes, int64_t count) {
    while (count > 0) {
        DWORD sent = 0;
        if (!WriteFile(handle_of(process.output), bytes, count > 1 << 20 ? 1 << 20 : (DWORD)count, &sent, NULL) || !sent) return -1;
        bytes += sent;
        count -= sent;
    }
    return 0;
}

void isolated_process_exit(int32_t status) {
    TerminateProcess(GetCurrentProcess(), (UINT)status);
    __fastfail(FAST_FAIL_FATAL_APP_EXIT);
}
#endif

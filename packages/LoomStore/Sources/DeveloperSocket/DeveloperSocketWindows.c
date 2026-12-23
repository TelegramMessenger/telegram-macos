#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include "DeveloperSocket.h"
#include <winsock2.h>
#include <ws2tcpip.h>
#include <afunix.h>
#include <windows.h>
#include <aclapi.h>
#include <bcrypt.h>
#include <limits.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#pragma comment(lib, "ws2_32.lib")
#pragma comment(lib, "bcrypt.lib")
#pragma comment(lib, "advapi32.lib")

#ifndef IO_REPARSE_TAG_AF_UNIX
#define IO_REPARSE_TAG_AF_UNIX 0x80000023UL
#endif

static INIT_ONCE wsa_once = INIT_ONCE_STATIC_INIT;
static bool wsa_ready = false;

static BOOL CALLBACK init_winsock_once(PINIT_ONCE once, PVOID param, PVOID *context) {
    (void)once;
    (void)param;
    (void)context;
    WSADATA data;
    wsa_ready = WSAStartup(MAKEWORD(2, 2), &data) == 0;
    return TRUE;
}

static bool ensure_winsock(void) {
    InitOnceExecuteOnce(&wsa_once, init_winsock_once, NULL, NULL);
    return wsa_ready;
}

typedef enum {
    WIN_ENTRY_FREE = 0,
    WIN_ENTRY_SOCKET = 1,
    WIN_ENTRY_FOLDER = 2,
    WIN_ENTRY_FILE = 3,
    WIN_ENTRY_LOCK = 4
} WinEntryKind;

typedef struct {
    WinEntryKind kind;
    SOCKET sock;
    HANDLE handle;
    char *path_ext;
    uint64_t volume;
    uint64_t file_index;
    uint64_t created_ticks;
} WinEntry;

static SRWLOCK entry_lock = SRWLOCK_INIT;
static WinEntry *entry_table = NULL;
static size_t entry_cap = 0;

static int alloc_entry(const WinEntry *item) {
    AcquireSRWLockExclusive(&entry_lock);
    for (size_t i = 0; i < entry_cap; i++) {
        if (entry_table[i].kind == WIN_ENTRY_FREE) {
            entry_table[i] = *item;
            ReleaseSRWLockExclusive(&entry_lock);
            return (int)i;
        }
    }
    size_t next = entry_cap == 0 ? 64 : entry_cap * 2;
    if (next > (size_t)INT_MAX) {
        ReleaseSRWLockExclusive(&entry_lock);
        return -1;
    }
    WinEntry *grown = (WinEntry *)realloc(entry_table, next * sizeof(WinEntry));
    if (!grown) {
        ReleaseSRWLockExclusive(&entry_lock);
        return -1;
    }
    memset(grown + entry_cap, 0, (next - entry_cap) * sizeof(WinEntry));
    for (size_t i = entry_cap; i < next; i++) {
        grown[i].sock = INVALID_SOCKET;
        grown[i].handle = INVALID_HANDLE_VALUE;
    }
    int index = (int)entry_cap;
    grown[index] = *item;
    entry_table = grown;
    entry_cap = next;
    ReleaseSRWLockExclusive(&entry_lock);
    return index;
}

static bool copy_entry_snapshot(int descriptor, WinEntry *out, char **out_path_copy) {
    if (descriptor < 0) return false;
    AcquireSRWLockShared(&entry_lock);
    if ((size_t)descriptor >= entry_cap || entry_table[descriptor].kind == WIN_ENTRY_FREE) {
        ReleaseSRWLockShared(&entry_lock);
        return false;
    }
    *out = entry_table[descriptor];
    char *dup = NULL;
    if (out_path_copy && out->path_ext) {
        size_t len = strlen(out->path_ext);
        dup = (char *)malloc(len + 1);
        if (!dup) {
            ReleaseSRWLockShared(&entry_lock);
            return false;
        }
        memcpy(dup, out->path_ext, len + 1);
    }
    out->path_ext = dup;
    ReleaseSRWLockShared(&entry_lock);
    if (out_path_copy) *out_path_copy = dup;
    return true;
}

static bool take_entry(int descriptor, WinEntry *out) {
    if (descriptor < 0) return false;
    AcquireSRWLockExclusive(&entry_lock);
    if ((size_t)descriptor >= entry_cap || entry_table[descriptor].kind == WIN_ENTRY_FREE) {
        ReleaseSRWLockExclusive(&entry_lock);
        return false;
    }
    *out = entry_table[descriptor];
    memset(&entry_table[descriptor], 0, sizeof(WinEntry));
    entry_table[descriptor].sock = INVALID_SOCKET;
    entry_table[descriptor].handle = INVALID_HANDLE_VALUE;
    ReleaseSRWLockExclusive(&entry_lock);
    return true;
}

static void close_open_file_for_path(const char *path_ext) {
    if (!path_ext) return;
    AcquireSRWLockExclusive(&entry_lock);
    for (size_t i = 0; i < entry_cap; i++) {
        if (entry_table[i].kind == WIN_ENTRY_FILE && entry_table[i].path_ext
            && _stricmp(entry_table[i].path_ext, path_ext) == 0
            && entry_table[i].handle != INVALID_HANDLE_VALUE) {
            CloseHandle(entry_table[i].handle);
            entry_table[i].handle = INVALID_HANDLE_VALUE;
        }
    }
    ReleaseSRWLockExclusive(&entry_lock);
}

static double monotonic_seconds(void) {
    static LARGE_INTEGER freq = { 0 };
    if (freq.QuadPart == 0) QueryPerformanceFrequency(&freq);
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    return freq.QuadPart > 0 ? (double)now.QuadPart / (double)freq.QuadPart : 0.0;
}

static bool is_ascii_letter(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static bool normalize_utf8_win_path(const char *path, char *out, size_t capacity) {
    if (!path || !out || capacity == 0) return false;
    const char *p = path;
    if (p[0] == '/' && is_ascii_letter(p[1]) && p[2] == ':' && (p[3] == '/' || p[3] == '\\' || p[3] == '\0')) {
        p++;
    }
    if (!is_ascii_letter(p[0]) || p[1] != ':' || (p[2] != '/' && p[2] != '\\' && p[2] != '\0')) {
        return false;
    }
    size_t out_len = 0;
    for (size_t i = 0; p[i] != '\0'; i++) {
        char c = p[i] == '/' ? '\\' : p[i];
        if (c == '\\' && out_len > 0 && out[out_len - 1] == '\\') continue;
        if (out_len + 1 >= capacity) return false;
        out[out_len++] = c;
    }
    if (out_len == 2) {
        if (out_len + 1 >= capacity) return false;
        out[out_len++] = '\\';
    }
    while (out_len > 3 && out[out_len - 1] == '\\') out_len--;
    out[out_len] = '\0';
    return true;
}

static wchar_t *utf8_to_wide(const char *utf8) {
    if (!utf8) return NULL;
    int needed = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, -1, NULL, 0);
    if (needed <= 0) return NULL;
    wchar_t *wide = (wchar_t *)malloc((size_t)needed * sizeof(wchar_t));
    if (!wide) return NULL;
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, -1, wide, needed) <= 0) {
        free(wide);
        return NULL;
    }
    return wide;
}

static char *wide_to_utf8(const wchar_t *wide) {
    if (!wide) return NULL;
    int needed = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, -1, NULL, 0, NULL, NULL);
    if (needed <= 0) return NULL;
    char *utf8 = (char *)malloc((size_t)needed);
    if (!utf8) return NULL;
    if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, -1, utf8, needed, NULL, NULL) <= 0) {
        free(utf8);
        return NULL;
    }
    return utf8;
}

static wchar_t *make_extended_win_path(const char *path) {
    if (!path) return NULL;
    if (strncmp(path, "\\\\?\\", 4) == 0) return utf8_to_wide(path);
    size_t raw_len = strlen(path);
    if (raw_len == 0 || raw_len > 32000) return NULL;
    char *norm = (char *)malloc(raw_len + 8);
    if (!norm) return NULL;
    if (!normalize_utf8_win_path(path, norm, raw_len + 8)) {
        free(norm);
        return NULL;
    }
    size_t norm_len = strlen(norm);
    char *prefixed = (char *)malloc(norm_len + 5);
    if (!prefixed) {
        free(norm);
        return NULL;
    }
    memcpy(prefixed, "\\\\?\\", 4);
    memcpy(prefixed + 4, norm, norm_len + 1);
    free(norm);
    wchar_t *wide = utf8_to_wide(prefixed);
    free(prefixed);
    return wide;
}

static bool valid_component_utf8(const char *start, size_t len) {
    if (len == 0) return false;
    if (len == 1 && start[0] == '.') return false;
    if (len == 2 && start[0] == '.' && start[1] == '.') return false;
    for (size_t i = 0; i < len; i++) {
        char c = start[i];
        if (c == '/' || c == '\\' || c == ':' || c == '\0') return false;
    }
    return true;
}

static char *join_ext_path(const char *parent_ext, const char *leaf) {
    size_t p_len = strlen(parent_ext);
    size_t l_len = strlen(leaf);
    bool need_sep = (p_len > 0 && parent_ext[p_len - 1] != '\\');
    char *joined = (char *)malloc(p_len + (need_sep ? 1 : 0) + l_len + 1);
    if (!joined) return NULL;
    memcpy(joined, parent_ext, p_len);
    size_t pos = p_len;
    if (need_sep) joined[pos++] = '\\';
    memcpy(joined + pos, leaf, l_len + 1);
    return joined;
}

static bool get_token_user_sid(HANDLE token, TOKEN_USER **out_user) {
    DWORD size = 0;
    GetTokenInformation(token, TokenUser, NULL, 0, &size);
    if (size == 0) return false;
    TOKEN_USER *user = (TOKEN_USER *)malloc(size);
    if (!user) return false;
    if (!GetTokenInformation(token, TokenUser, user, size, &size)) {
        free(user);
        return false;
    }
    *out_user = user;
    return true;
}

static bool get_current_user_sid(TOKEN_USER **out_user) {
    HANDLE token = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return false;
    bool ok = get_token_user_sid(token, out_user);
    CloseHandle(token);
    return ok;
}

static bool set_handle_private_acl(HANDLE handle, bool is_directory) {
    TOKEN_USER *self_user = NULL;
    if (!get_current_user_sid(&self_user)) return false;
    EXPLICIT_ACCESSW ea;
    ZeroMemory(&ea, sizeof(ea));
    ea.grfAccessPermissions = FILE_ALL_ACCESS;
    ea.grfAccessMode = SET_ACCESS;
    ea.grfInheritance = is_directory ? (CONTAINER_INHERIT_ACE | OBJECT_INHERIT_ACE) : NO_INHERITANCE;
    ea.Trustee.TrusteeForm = TRUSTEE_IS_SID;
    ea.Trustee.TrusteeType = TRUSTEE_IS_USER;
    ea.Trustee.ptstrName = (LPWCH)self_user->User.Sid;
    PACL dacl = NULL;
    bool ok = false;
    if (SetEntriesInAclW(1, &ea, NULL, &dacl) == ERROR_SUCCESS && dacl != NULL) {
        ok = SetSecurityInfo(handle, SE_FILE_OBJECT,
                             DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
                             NULL, NULL, dacl, NULL) == ERROR_SUCCESS;
        LocalFree(dacl);
    }
    free(self_user);
    return ok;
}

static bool set_handle_inherited_acl(HANDLE handle) {
    ACL empty_dacl;
    if (!InitializeAcl(&empty_dacl, sizeof(empty_dacl), ACL_REVISION)) return false;
    return SetSecurityInfo(handle, SE_FILE_OBJECT,
                           DACL_SECURITY_INFORMATION | UNPROTECTED_DACL_SECURITY_INFORMATION,
                           NULL, NULL, &empty_dacl, NULL) == ERROR_SUCCESS;
}

static bool check_handle_owner_and_private_dacl(HANDLE handle, bool *out_owned, bool *out_private) {
    if (out_owned) *out_owned = false;
    if (out_private) *out_private = false;
    TOKEN_USER *self_user = NULL;
    if (!get_current_user_sid(&self_user)) return false;
    PSID owner = NULL;
    PACL dacl = NULL;
    PSECURITY_DESCRIPTOR sd = NULL;
    bool owned = false;
    bool is_private = false;
    if (GetSecurityInfo(handle, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                        &owner, NULL, &dacl, NULL, &sd) == ERROR_SUCCESS) {
        owned = owner != NULL && EqualSid(owner, self_user->User.Sid) != 0;
        if (owned && dacl != NULL) {
            SECURITY_DESCRIPTOR_CONTROL control = 0;
            DWORD revision = 0;
            if (GetSecurityDescriptorControl(sd, &control, &revision) && (control & SE_DACL_PROTECTED) != 0) {
                ACL_SIZE_INFORMATION acl_info;
                if (GetAclInformation(dacl, &acl_info, sizeof(acl_info), AclSizeInformation)) {
                    bool has_owner_allow = false;
                    bool all_owner_only = true;
                    for (DWORD i = 0; i < acl_info.AceCount; i++) {
                        LPVOID ace_ptr = NULL;
                        if (!GetAce(dacl, i, &ace_ptr)) {
                            all_owner_only = false;
                            break;
                        }
                        PACE_HEADER header = (PACE_HEADER)ace_ptr;
                        if (header->AceType != ACCESS_ALLOWED_ACE_TYPE) {
                            all_owner_only = false;
                            break;
                        }
                        ACCESS_ALLOWED_ACE *allow = (ACCESS_ALLOWED_ACE *)ace_ptr;
                        PSID sid = (PSID)&allow->SidStart;
                        if (!EqualSid(sid, self_user->User.Sid)) {
                            all_owner_only = false;
                            break;
                        }
                        has_owner_allow = true;
                    }
                    is_private = has_owner_allow && all_owner_only;
                }
            }
        }
        LocalFree(sd);
    }
    free(self_user);
    if (out_owned) *out_owned = owned;
    if (out_private) *out_private = is_private;
    return true;
}

static bool handle_is_unix_socket(HANDLE handle) {
    FILE_ATTRIBUTE_TAG_INFO tag_info;
    ZeroMemory(&tag_info, sizeof(tag_info));
    if (!GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &tag_info, sizeof(tag_info))) {
        return false;
    }
    return (tag_info.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0
        && tag_info.ReparseTag == IO_REPARSE_TAG_AF_UNIX;
}

static void filetime_to_unix(const FILETIME *ft, int64_t *seconds, int64_t *nanoseconds) {
    uint64_t ticks = ((uint64_t)ft->dwHighDateTime << 32) | (uint64_t)ft->dwLowDateTime;
    const uint64_t unix_epoch_ticks = 116444736000000000ULL;
    if (ticks >= unix_epoch_ticks) {
        uint64_t rel = ticks - unix_epoch_ticks;
        *seconds = (int64_t)(rel / 10000000ULL);
        *nanoseconds = (int64_t)((rel % 10000000ULL) * 100ULL);
    } else {
        *seconds = 0;
        *nanoseconds = 0;
    }
}

static bool describe_handle(HANDLE handle, LoomFileInfo *out) {
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(handle, &info)) return false;
    LoomFileInfo result;
    ZeroMemory(&result, sizeof(result));
    if ((info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
        result.kind = handle_is_unix_socket(handle) ? LoomFileSocket : LoomFileOther;
    } else if ((info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        result.kind = LoomFileFolder;
    } else {
        result.kind = LoomFileRegular;
    }
    result.device = (int64_t)(uint64_t)info.dwVolumeSerialNumber;
    result.inode = ((uint64_t)info.nFileIndexHigh << 32) | (uint64_t)info.nFileIndexLow;
    result.size = (int64_t)(((uint64_t)info.nFileSizeHigh << 32) | (uint64_t)info.nFileSizeLow);
    filetime_to_unix(&info.ftLastWriteTime, &result.modified_seconds, &result.modified_nanoseconds);
    result.single_link = info.nNumberOfLinks == 1;
    bool owned = false;
    bool is_private = false;
    check_handle_owner_and_private_dacl(handle, &owned, &is_private);
    result.owned = owned;
    if (result.kind == LoomFileFolder) {
        result.permissions = is_private ? 0700U : 0755U;
    } else {
        result.permissions = is_private ? 0600U : 0644U;
    }
    *out = result;
    return true;
}

static HANDLE open_dir_walk_no_reparse(const char *path, DWORD access, bool allow_reparse,
                                       BY_HANDLE_FILE_INFORMATION *out_info, char **out_ext) {
    if (!path) return INVALID_HANDLE_VALUE;
    size_t raw_len = strlen(path);
    if (raw_len == 0 || raw_len > 32000) return INVALID_HANDLE_VALUE;
    char *norm = (char *)malloc(raw_len + 8);
    if (!norm) return INVALID_HANDLE_VALUE;
    if (!normalize_utf8_win_path(path, norm, raw_len + 8)) {
        free(norm);
        return INVALID_HANDLE_VALUE;
    }
    size_t norm_len = strlen(norm);
    char *cur = (char *)malloc(norm_len + 8);
    if (!cur) {
        free(norm);
        return INVALID_HANDLE_VALUE;
    }
    memcpy(cur, "\\\\?\\", 4);
    cur[4] = norm[0];
    cur[5] = ':';
    cur[6] = '\\';
    cur[7] = '\0';
    size_t cur_len = 7;

    wchar_t *root_w = utf8_to_wide(cur);
    if (!root_w) {
        free(cur);
        free(norm);
        return INVALID_HANDLE_VALUE;
    }
    DWORD root_attrs = GetFileAttributesW(root_w);
    free(root_w);
    if (root_attrs == INVALID_FILE_ATTRIBUTES || (root_attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
        free(cur);
        free(norm);
        return INVALID_HANDLE_VALUE;
    }

    const char *scan = norm + 3;
    HANDLE final_handle = INVALID_HANDLE_VALUE;
    BY_HANDLE_FILE_INFORMATION final_info;
    ZeroMemory(&final_info, sizeof(final_info));

    if (*scan == '\0') {
        wchar_t *w = utf8_to_wide(cur);
        if (w) {
            final_handle = CreateFileW(w, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                       NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
            free(w);
        }
        if (final_handle != INVALID_HANDLE_VALUE) {
            if (!GetFileInformationByHandle(final_handle, &final_info)
                || (final_info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
                CloseHandle(final_handle);
                final_handle = INVALID_HANDLE_VALUE;
            }
        }
    } else {
        while (*scan != '\0') {
            const char *sep = strchr(scan, '\\');
            size_t comp_len = sep ? (size_t)(sep - scan) : strlen(scan);
            if (!valid_component_utf8(scan, comp_len)) {
                free(cur);
                free(norm);
                return INVALID_HANDLE_VALUE;
            }
            if (cur_len > 7) cur[cur_len++] = '\\';
            memcpy(cur + cur_len, scan, comp_len);
            cur_len += comp_len;
            cur[cur_len] = '\0';
            bool is_last = (sep == NULL || sep[1] == '\0');
            wchar_t *w = utf8_to_wide(cur);
            if (!w) {
                free(cur);
                free(norm);
                return INVALID_HANDLE_VALUE;
            }
            DWORD flags = FILE_FLAG_BACKUP_SEMANTICS | (allow_reparse ? 0 : FILE_FLAG_OPEN_REPARSE_POINT);
            HANDLE h = CreateFileW(w, is_last ? access : FILE_READ_ATTRIBUTES,
                                   FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                   NULL, OPEN_EXISTING, flags, NULL);
            free(w);
            if (h == INVALID_HANDLE_VALUE) {
                free(cur);
                free(norm);
                return INVALID_HANDLE_VALUE;
            }
            BY_HANDLE_FILE_INFORMATION info;
            bool ok = GetFileInformationByHandle(h, &info) != 0
                && (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0
                && (allow_reparse || (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0);
            if (!ok) {
                CloseHandle(h);
                free(cur);
                free(norm);
                return INVALID_HANDLE_VALUE;
            }
            if (is_last) {
                final_info = info;
                final_handle = h;
                break;
            }
            CloseHandle(h);
            scan = sep + 1;
        }
    }

    free(norm);
    if (final_handle == INVALID_HANDLE_VALUE) {
        free(cur);
        return INVALID_HANDLE_VALUE;
    }
    if (out_info) *out_info = final_info;
    if (out_ext) *out_ext = cur;
    else free(cur);
    return final_handle;
}

static bool verify_folder_descriptor(int folder, DWORD access, HANDLE *out_handle, char **out_ext,
                                     BY_HANDLE_FILE_INFORMATION *out_info) {
    WinEntry entry;
    char *ext = NULL;
    if (!copy_entry_snapshot(folder, &entry, &ext)) return false;
    if (entry.kind != WIN_ENTRY_FOLDER || !ext) {
        free(ext);
        return false;
    }
    const char *plain = strncmp(ext, "\\\\?\\", 4) == 0 ? ext + 4 : ext;
    BY_HANDLE_FILE_INFORMATION info;
    HANDLE h = open_dir_walk_no_reparse(plain, access, false, &info, NULL);
    if (h == INVALID_HANDLE_VALUE) {
        free(ext);
        return false;
    }
    uint64_t vol = (uint64_t)info.dwVolumeSerialNumber;
    uint64_t idx = ((uint64_t)info.nFileIndexHigh << 32) | (uint64_t)info.nFileIndexLow;
    if (vol != entry.volume || idx != entry.file_index) {
        CloseHandle(h);
        free(ext);
        return false;
    }
    if (out_info) *out_info = info;
    if (out_handle) *out_handle = h;
    else CloseHandle(h);
    if (out_ext) *out_ext = ext;
    else free(ext);
    return true;
}

static char *resolve_folder_child_ext(int folder, const char *name) {
    if (!name || !valid_component_utf8(name, strlen(name))) return NULL;
    char *folder_ext = NULL;
    if (!verify_folder_descriptor(folder, FILE_READ_ATTRIBUTES, NULL, &folder_ext, NULL)) return NULL;
    char *child = join_ext_path(folder_ext, name);
    free(folder_ext);
    return child;
}

static bool connect_socket(SOCKET s, const struct sockaddr *address, int length) {
    u_long non_blocking = 1;
    if (ioctlsocket(s, FIONBIO, &non_blocking) != 0) return false;
    if (connect(s, address, length) == 0) return true;
    int err = WSAGetLastError();
    if (err != WSAEWOULDBLOCK && err != WSAEINPROGRESS) return false;
    double deadline = monotonic_seconds() + 5.0;
    WSAPOLLFD item;
    item.fd = s;
    item.events = POLLWRNORM;
    item.revents = 0;
    for (;;) {
        double remaining = deadline - monotonic_seconds();
        if (remaining <= 0.0) break;
        int wait_ms = (int)ceil(remaining * 1000.0);
        int status = WSAPoll(&item, 1, wait_ms > 0 ? wait_ms : 1);
        if (status < 0) {
            if (WSAGetLastError() == WSAEINTR) continue;
            return false;
        }
        if (status == 0) break;
        int sock_err = 0;
        int sock_err_len = sizeof(sock_err);
        if (getsockopt(s, SOL_SOCKET, SO_ERROR, (char *)&sock_err, &sock_err_len) != 0) return false;
        if (sock_err == 0 && (item.revents & POLLERR) == 0) return true;
        return false;
    }
    return false;
}

int loom_developer_socket_open(const char *path, bool listening) {
    if (!ensure_winsock()) return -1;
    SOCKADDR_UN address;
    ZeroMemory(&address, sizeof(address));
    char norm[UNIX_PATH_MAX];
    if (!normalize_utf8_win_path(path, norm, sizeof(norm))) return -1;
    size_t length = strlen(norm);
    if (length == 0 || length >= sizeof(address.sun_path)) return -1;
    address.sun_family = AF_UNIX;
    memcpy(address.sun_path, norm, length + 1);
    int address_length = (int)(offsetof(SOCKADDR_UN, sun_path) + length + 1);

    SOCKET s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s == INVALID_SOCKET) return -1;
    SetHandleInformation((HANDLE)s, HANDLE_FLAG_INHERIT, 0);

    bool ok = listening
        ? bind(s, (const struct sockaddr *)&address, address_length) == 0
        : connect_socket(s, (const struct sockaddr *)&address, address_length);
    if (!ok) {
        closesocket(s);
        return -1;
    }
    WinEntry entry;
    ZeroMemory(&entry, sizeof(entry));
    entry.kind = WIN_ENTRY_SOCKET;
    entry.sock = s;
    entry.handle = INVALID_HANDLE_VALUE;
    int slot = alloc_entry(&entry);
    if (slot < 0) closesocket(s);
    return slot;
}

static SOCKET lookup_socket(int descriptor) {
    WinEntry entry;
    if (!copy_entry_snapshot(descriptor, &entry, NULL) || entry.kind != WIN_ENTRY_SOCKET) return INVALID_SOCKET;
    return entry.sock;
}

bool loom_developer_socket_listen(int descriptor) {
    SOCKET s = lookup_socket(descriptor);
    return s != INVALID_SOCKET && listen(s, 8) == 0;
}

bool loom_developer_socket_configure(int descriptor) {
    SOCKET s = lookup_socket(descriptor);
    if (s == INVALID_SOCKET) return false;
    u_long non_blocking = 1;
    if (ioctlsocket(s, FIONBIO, &non_blocking) != 0) return false;
    SetHandleInformation((HANDLE)s, HANDLE_FLAG_INHERIT, 0);
    return true;
}

bool loom_developer_socket_same_user(int descriptor) {
    SOCKET s = lookup_socket(descriptor);
    if (s == INVALID_SOCKET) return false;
    ULONG peer_pid = 0;
    DWORD returned = 0;
    if (WSAIoctl(s, SIO_AF_UNIX_GETPEERPID, NULL, 0, &peer_pid, sizeof(peer_pid), &returned, NULL, NULL) != 0
        || peer_pid == 0) {
        return false;
    }
    HANDLE peer_proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, peer_pid);
    if (!peer_proc) return false;
    HANDLE peer_token = NULL;
    bool ok = false;
    if (OpenProcessToken(peer_proc, TOKEN_QUERY, &peer_token)) {
        TOKEN_USER *peer_user = NULL;
        TOKEN_USER *self_user = NULL;
        if (get_token_user_sid(peer_token, &peer_user) && get_current_user_sid(&self_user)) {
            ok = EqualSid(peer_user->User.Sid, self_user->User.Sid) != 0;
        }
        free(peer_user);
        free(self_user);
        CloseHandle(peer_token);
    }
    CloseHandle(peer_proc);
    return ok;
}

int loom_developer_socket_accept(int descriptor) {
    SOCKET s = lookup_socket(descriptor);
    if (s == INVALID_SOCKET) return -1;
    SOCKET peer = accept(s, NULL, NULL);
    if (peer == INVALID_SOCKET) return -1;
    WSAEventSelect(peer, NULL, 0);
    SetHandleInformation((HANDLE)peer, HANDLE_FLAG_INHERIT, 0);
    WinEntry entry;
    ZeroMemory(&entry, sizeof(entry));
    entry.kind = WIN_ENTRY_SOCKET;
    entry.sock = peer;
    entry.handle = INVALID_HANDLE_VALUE;
    int slot = alloc_entry(&entry);
    if (slot < 0) closesocket(peer);
    return slot;
}

void loom_developer_socket_shutdown(int descriptor) {
    SOCKET s = lookup_socket(descriptor);
    if (s != INVALID_SOCKET) shutdown(s, SD_BOTH);
}

void loom_developer_socket_close_after_send(int descriptor) {
    WinEntry entry;
    if (!take_entry(descriptor, &entry)) return;
    if (entry.kind != WIN_ENTRY_SOCKET || entry.sock == INVALID_SOCKET) {
        free(entry.path_ext);
        return;
    }
    SOCKET s = entry.sock;
    shutdown(s, SD_SEND);
    double deadline = monotonic_seconds() + 0.1;
    char drain[512];
    for (;;) {
        double remaining = deadline - monotonic_seconds();
        if (remaining <= 0.0) break;
        WSAPOLLFD item;
        item.fd = s;
        item.events = POLLRDNORM;
        item.revents = 0;
        int wait_ms = (int)ceil(remaining * 1000.0);
        int status = WSAPoll(&item, 1, wait_ms > 0 ? wait_ms : 1);
        if (status <= 0) break;
        int n = recv(s, drain, sizeof(drain), 0);
        if (n <= 0) break;
    }
    closesocket(s);
}

int64_t loom_developer_event_create(void) {
    HANDLE ev = CreateEventW(NULL, TRUE, FALSE, NULL);
    return ev ? (int64_t)(intptr_t)ev : 0;
}

void loom_developer_event_signal(int64_t event_handle) {
    if (event_handle != 0) SetEvent((HANDLE)(intptr_t)event_handle);
}

void loom_developer_event_close(int64_t event_handle) {
    if (event_handle != 0) CloseHandle((HANDLE)(intptr_t)event_handle);
}

int loom_developer_socket_accept_wait(int descriptor, int64_t stop_event) {
    SOCKET s = lookup_socket(descriptor);
    if (s == INVALID_SOCKET || stop_event == 0) return -1;
    WSAEVENT sock_event = WSACreateEvent();
    if (sock_event == WSA_INVALID_EVENT) return -1;
    if (WSAEventSelect(s, sock_event, FD_ACCEPT | FD_CLOSE) != 0) {
        WSACloseEvent(sock_event);
        return -1;
    }
    HANDLE handles[2] = { sock_event, (HANDLE)(intptr_t)stop_event };
    int result = -1;
    for (;;) {
        SOCKET peer = accept(s, NULL, NULL);
        if (peer != INVALID_SOCKET) {
            WSAEventSelect(peer, NULL, 0);
            u_long non_blocking = 1;
            ioctlsocket(peer, FIONBIO, &non_blocking);
            SetHandleInformation((HANDLE)peer, HANDLE_FLAG_INHERIT, 0);
            WinEntry entry;
            ZeroMemory(&entry, sizeof(entry));
            entry.kind = WIN_ENTRY_SOCKET;
            entry.sock = peer;
            entry.handle = INVALID_HANDLE_VALUE;
            result = alloc_entry(&entry);
            if (result < 0) closesocket(peer);
            break;
        }
        int err = WSAGetLastError();
        if (err == WSAECONNRESET || err == WSAECONNABORTED || err == WSAEINTR) continue;
        if (err != WSAEWOULDBLOCK) break;
        DWORD wait = WSAWaitForMultipleEvents(2, handles, FALSE, WSA_INFINITE, FALSE);
        if (wait == WSA_WAIT_EVENT_0) {
            WSANETWORKEVENTS net_events;
            if (WSAEnumNetworkEvents(s, sock_event, &net_events) != 0 || (net_events.lNetworkEvents & FD_CLOSE) != 0) {
                break;
            }
            continue;
        }
        break;
    }
    WSAEventSelect(s, NULL, 0);
    WSACloseEvent(sock_event);
    return result;
}

static bool poll_socket(SOCKET s, bool for_write, double deadline) {
    WSAPOLLFD item;
    item.fd = s;
    item.events = for_write ? POLLWRNORM : POLLRDNORM;
    item.revents = 0;
    for (;;) {
        int wait_ms;
        if (isinf(deadline)) {
            wait_ms = -1;
        } else {
            double remaining = deadline - monotonic_seconds();
            if (remaining <= 0.0) return false;
            double ms = ceil(remaining * 1000.0);
            wait_ms = ms > (double)INT_MAX ? INT_MAX : (int)ms;
            if (wait_ms <= 0) wait_ms = 1;
        }
        int status = WSAPoll(&item, 1, wait_ms);
        if (status > 0) return true;
        if (status == 0) return false;
        if (WSAGetLastError() != WSAEINTR) return false;
    }
}

LoomTransfer loom_developer_read(int descriptor, uint8_t *bytes, size_t capacity, size_t *count, double seconds) {
    if (!count || (!bytes && capacity > 0)) return LoomTransferClosed;
    *count = 0;
    SOCKET s = lookup_socket(descriptor);
    if (s == INVALID_SOCKET) return LoomTransferClosed;
    double deadline = isinf(seconds) ? seconds : (monotonic_seconds() + seconds);
    for (;;) {
        if (!poll_socket(s, false, deadline)) return LoomTransferTimedOut;
        int chunk = capacity > (size_t)INT_MAX ? INT_MAX : (int)capacity;
        int received = recv(s, (char *)bytes, chunk, 0);
        if (received > 0) {
            *count = (size_t)received;
            return LoomTransferDone;
        }
        if (received == 0) return LoomTransferClosed;
        int err = WSAGetLastError();
        if (err == WSAEWOULDBLOCK || err == WSAEINTR) continue;
        return LoomTransferClosed;
    }
}

LoomTransfer loom_developer_write(int descriptor, const uint8_t *bytes, size_t count, bool is_socket, double seconds) {
    if (count == 0) return LoomTransferDone;
    if (!bytes) return LoomTransferClosed;
    WinEntry entry;
    if (!copy_entry_snapshot(descriptor, &entry, NULL)) return LoomTransferClosed;
    if (entry.kind == WIN_ENTRY_FILE && !is_socket) {
        if (entry.handle == INVALID_HANDLE_VALUE) return LoomTransferClosed;
        size_t done = 0;
        while (done < count) {
            DWORD chunk = (count - done) > 65536 ? 65536 : (DWORD)(count - done);
            DWORD written = 0;
            if (!WriteFile(entry.handle, bytes + done, chunk, &written, NULL) || written == 0) {
                return LoomTransferClosed;
            }
            done += (size_t)written;
        }
        return LoomTransferDone;
    }
    if (entry.kind != WIN_ENTRY_SOCKET || entry.sock == INVALID_SOCKET) return LoomTransferClosed;
    double deadline = isinf(seconds) ? seconds : (monotonic_seconds() + seconds);
    size_t done = 0;
    while (done < count) {
        if (is_socket && !poll_socket(entry.sock, true, deadline)) return LoomTransferTimedOut;
        int chunk = (count - done) > (size_t)INT_MAX ? INT_MAX : (int)(count - done);
        int sent = send(entry.sock, (const char *)(bytes + done), chunk, 0);
        if (sent > 0) {
            done += (size_t)sent;
        } else if (sent == 0) {
            return LoomTransferClosed;
        } else {
            int err = WSAGetLastError();
            if (err == WSAEWOULDBLOCK || err == WSAEINTR) continue;
            return LoomTransferClosed;
        }
    }
    return LoomTransferDone;
}

bool loom_developer_random_bytes(uint8_t *bytes, size_t count) {
    if (count == 0) return true;
    if (!bytes) return false;
    size_t done = 0;
    while (done < count) {
        ULONG chunk = (count - done) > (size_t)ULONG_MAX ? ULONG_MAX : (ULONG)(count - done);
        if (BCryptGenRandom(NULL, bytes + done, chunk, BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) {
            return false;
        }
        done += (size_t)chunk;
    }
    return true;
}

bool loom_file_info(int descriptor, LoomFileInfo *out) {
    if (!out) return false;
    WinEntry entry;
    if (!copy_entry_snapshot(descriptor, &entry, NULL)) return false;
    if (entry.kind == WIN_ENTRY_FOLDER) {
        HANDLE h = INVALID_HANDLE_VALUE;
        if (!verify_folder_descriptor(descriptor, FILE_READ_ATTRIBUTES | READ_CONTROL, &h, NULL, NULL)) {
            return false;
        }
        bool ok = describe_handle(h, out);
        CloseHandle(h);
        return ok;
    }
    if (entry.kind == WIN_ENTRY_FILE && entry.handle != INVALID_HANDLE_VALUE) {
        return describe_handle(entry.handle, out);
    }
    return false;
}

bool loom_file_info_at(int folder, const char *name, LoomFileInfo *out) {
    if (!name || !out) return false;
    wchar_t *wide = NULL;
    if (folder < 0) {
        wide = make_extended_win_path(name);
    } else {
        char *child = resolve_folder_child_ext(folder, name);
        if (!child) return false;
        wide = utf8_to_wide(child);
        free(child);
    }
    if (!wide) return false;
    HANDLE h = CreateFileW(wide, FILE_READ_ATTRIBUTES | READ_CONTROL,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING,
                           FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    DWORD err = h == INVALID_HANDLE_VALUE ? GetLastError() : 0;
    free(wide);
    if (h == INVALID_HANDLE_VALUE) {
        ZeroMemory(out, sizeof(*out));
        out->kind = LoomFileMissing;
        return err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND;
    }
    bool ok = describe_handle(h, out);
    CloseHandle(h);
    return ok;
}

bool loom_folder_created(int descriptor, int64_t *seconds, int64_t *nanoseconds) {
    if (!seconds || !nanoseconds) return false;
    BY_HANDLE_FILE_INFORMATION info;
    if (!verify_folder_descriptor(descriptor, FILE_READ_ATTRIBUTES, NULL, NULL, &info)) return false;
    filetime_to_unix(&info.ftCreationTime, seconds, nanoseconds);
    return true;
}

int loom_folder_open(int folder, const char *name, bool follow_links) {
    if (!name) return -1;
    BY_HANDLE_FILE_INFORMATION info;
    char *ext = NULL;
    HANDLE h = INVALID_HANDLE_VALUE;
    if (folder < 0) {
        h = open_dir_walk_no_reparse(name, FILE_READ_ATTRIBUTES, follow_links, &info, &ext);
    } else {
        if (!valid_component_utf8(name, strlen(name))) return -1;
        char *parent_ext = NULL;
        if (!verify_folder_descriptor(folder, FILE_READ_ATTRIBUTES, NULL, &parent_ext, NULL)) return -1;
        ext = join_ext_path(parent_ext, name);
        free(parent_ext);
        if (!ext) return -1;
        wchar_t *wide = utf8_to_wide(ext);
        if (!wide) {
            free(ext);
            return -1;
        }
        DWORD flags = FILE_FLAG_BACKUP_SEMANTICS | (follow_links ? 0 : FILE_FLAG_OPEN_REPARSE_POINT);
        h = CreateFileW(wide, FILE_READ_ATTRIBUTES,
                        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                        NULL, OPEN_EXISTING, flags, NULL);
        free(wide);
        if (h != INVALID_HANDLE_VALUE) {
            bool ok = GetFileInformationByHandle(h, &info) != 0
                && (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0
                && (follow_links || (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0);
            if (!ok) {
                CloseHandle(h);
                h = INVALID_HANDLE_VALUE;
            }
        }
    }
    if (h == INVALID_HANDLE_VALUE) {
        free(ext);
        return -1;
    }
    CloseHandle(h);
    WinEntry entry;
    ZeroMemory(&entry, sizeof(entry));
    entry.kind = WIN_ENTRY_FOLDER;
    entry.sock = INVALID_SOCKET;
    entry.handle = INVALID_HANDLE_VALUE;
    entry.path_ext = ext;
    entry.volume = (uint64_t)info.dwVolumeSerialNumber;
    entry.file_index = ((uint64_t)info.nFileIndexHigh << 32) | (uint64_t)info.nFileIndexLow;
    entry.created_ticks = ((uint64_t)info.ftCreationTime.dwHighDateTime << 32) | (uint64_t)info.ftCreationTime.dwLowDateTime;
    int slot = alloc_entry(&entry);
    if (slot < 0) free(ext);
    return slot;
}

bool loom_folder_create(int folder, const char *name) {
    char *child = resolve_folder_child_ext(folder, name);
    if (!child) return false;
    wchar_t *wide = utf8_to_wide(child);
    free(child);
    if (!wide) return false;
    bool created = CreateDirectoryW(wide, NULL) != 0;
    DWORD err = created ? 0 : GetLastError();
    if (!created && err != ERROR_ALREADY_EXISTS) {
        free(wide);
        return false;
    }
    if (created) {
        HANDLE h = CreateFileW(wide, FILE_READ_ATTRIBUTES | READ_CONTROL | WRITE_DAC,
                               FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                               NULL, OPEN_EXISTING,
                               FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
        if (h != INVALID_HANDLE_VALUE) {
            set_handle_private_acl(h, true);
            CloseHandle(h);
        }
    }
    free(wide);
    return true;
}

int loom_file_open(int folder, const char *name) {
    char *child = resolve_folder_child_ext(folder, name);
    if (!child) return -1;
    wchar_t *wide = utf8_to_wide(child);
    if (!wide) {
        free(child);
        return -1;
    }
    HANDLE h = CreateFileW(wide, GENERIC_READ | READ_CONTROL,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    free(wide);
    if (h == INVALID_HANDLE_VALUE) {
        free(child);
        return -1;
    }
    if (GetFileType(h) != FILE_TYPE_DISK) {
        CloseHandle(h);
        free(child);
        return -1;
    }
    WinEntry entry;
    ZeroMemory(&entry, sizeof(entry));
    entry.kind = WIN_ENTRY_FILE;
    entry.sock = INVALID_SOCKET;
    entry.handle = h;
    entry.path_ext = child;
    int slot = alloc_entry(&entry);
    if (slot < 0) {
        CloseHandle(h);
        free(child);
    }
    return slot;
}

bool loom_file_read(int descriptor, uint8_t *bytes, size_t capacity, size_t *count) {
    if (!count || (!bytes && capacity > 0)) return false;
    *count = 0;
    WinEntry entry;
    if (!copy_entry_snapshot(descriptor, &entry, NULL)
        || entry.kind != WIN_ENTRY_FILE
        || entry.handle == INVALID_HANDLE_VALUE) {
        return false;
    }
    DWORD chunk = capacity > (size_t)INT_MAX ? (DWORD)INT_MAX : (DWORD)capacity;
    DWORD got = 0;
    if (!ReadFile(entry.handle, bytes, chunk, &got, NULL)) return false;
    *count = (size_t)got;
    return true;
}

int loom_file_create(int folder, const char *name) {
    char *child = resolve_folder_child_ext(folder, name);
    if (!child) return -1;
    wchar_t *wide = utf8_to_wide(child);
    if (!wide) {
        free(child);
        return -1;
    }
    HANDLE h = CreateFileW(wide, GENERIC_WRITE | READ_CONTROL | WRITE_DAC,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, CREATE_NEW, FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (h == INVALID_HANDLE_VALUE) {
        free(wide);
        free(child);
        return -1;
    }
    if (!set_handle_private_acl(h, false)) {
        CloseHandle(h);
        DeleteFileW(wide);
        free(wide);
        free(child);
        return -1;
    }
    free(wide);
    WinEntry entry;
    ZeroMemory(&entry, sizeof(entry));
    entry.kind = WIN_ENTRY_FILE;
    entry.sock = INVALID_SOCKET;
    entry.handle = h;
    entry.path_ext = child;
    int slot = alloc_entry(&entry);
    if (slot < 0) {
        CloseHandle(h);
        free(child);
    }
    return slot;
}

int loom_file_lock(int folder, const char *name, bool wait) {
    char *child = resolve_folder_child_ext(folder, name);
    if (!child) return -1;
    wchar_t *wide = utf8_to_wide(child);
    free(child);
    if (!wide) return -1;
    HANDLE h = CreateFileW(wide, GENERIC_READ | GENERIC_WRITE | READ_CONTROL | WRITE_DAC,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_ALWAYS, FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    DWORD create_err = h == INVALID_HANDLE_VALUE ? 0 : GetLastError();
    free(wide);
    if (h == INVALID_HANDLE_VALUE) return -1;
    BY_HANDLE_FILE_INFORMATION info;
    if (!GetFileInformationByHandle(h, &info)
        || (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0
        || (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
        CloseHandle(h);
        return -1;
    }
    if (create_err != ERROR_ALREADY_EXISTS) {
        set_handle_private_acl(h, false);
    }
    OVERLAPPED ov;
    ZeroMemory(&ov, sizeof(ov));
    DWORD flags = LOCKFILE_EXCLUSIVE_LOCK | (wait ? 0 : LOCKFILE_FAIL_IMMEDIATELY);
    if (!LockFileEx(h, flags, 0, 1, 0, &ov)) {
        CloseHandle(h);
        return -1;
    }
    WinEntry entry;
    ZeroMemory(&entry, sizeof(entry));
    entry.kind = WIN_ENTRY_LOCK;
    entry.sock = INVALID_SOCKET;
    entry.handle = h;
    int slot = alloc_entry(&entry);
    if (slot < 0) {
        UnlockFileEx(h, 0, 1, 0, &ov);
        CloseHandle(h);
    }
    return slot;
}

int loom_file_duplicate(int descriptor) {
    (void)descriptor;
    return -1;
}

static bool apply_permissions_to_handle(HANDLE handle, uint32_t permissions, bool is_directory) {
    if ((permissions & 0077U) == 0) {
        return set_handle_private_acl(handle, is_directory);
    }
    return set_handle_inherited_acl(handle);
}

bool loom_file_set_permissions(int descriptor, uint32_t permissions) {
    WinEntry entry;
    if (!copy_entry_snapshot(descriptor, &entry, NULL)) return false;
    if (entry.kind == WIN_ENTRY_FOLDER) {
        HANDLE h = INVALID_HANDLE_VALUE;
        if (!verify_folder_descriptor(descriptor, FILE_READ_ATTRIBUTES | READ_CONTROL | WRITE_DAC, &h, NULL, NULL)) {
            return false;
        }
        bool ok = apply_permissions_to_handle(h, permissions, true);
        CloseHandle(h);
        return ok;
    }
    if (entry.kind == WIN_ENTRY_FILE && entry.handle != INVALID_HANDLE_VALUE) {
        return apply_permissions_to_handle(entry.handle, permissions, false);
    }
    return false;
}

bool loom_file_set_permissions_at(const char *path, uint32_t permissions) {
    wchar_t *wide = make_extended_win_path(path);
    if (!wide) return false;
    HANDLE h = CreateFileW(wide, FILE_READ_ATTRIBUTES | READ_CONTROL | WRITE_DAC,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING,
                           FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    free(wide);
    if (h == INVALID_HANDLE_VALUE) return false;
    BY_HANDLE_FILE_INFORMATION info;
    bool is_dir = GetFileInformationByHandle(h, &info) != 0
        && (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0
        && (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0;
    bool ok = apply_permissions_to_handle(h, permissions, is_dir);
    CloseHandle(h);
    return ok;
}

bool loom_file_replace(int folder, const char *from, const char *to) {
    char *from_ext = resolve_folder_child_ext(folder, from);
    if (!from_ext) return false;
    char *to_ext = resolve_folder_child_ext(folder, to);
    if (!to_ext) {
        free(from_ext);
        return false;
    }
    close_open_file_for_path(from_ext);
    wchar_t *from_w = utf8_to_wide(from_ext);
    wchar_t *to_w = utf8_to_wide(to_ext);
    free(from_ext);
    free(to_ext);
    if (!from_w || !to_w) {
        free(from_w);
        free(to_w);
        return false;
    }
    HANDLE existing = CreateFileW(to_w, FILE_READ_ATTRIBUTES,
                                  FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                  NULL, OPEN_EXISTING,
                                  FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (existing != INVALID_HANDLE_VALUE) {
        BY_HANDLE_FILE_INFORMATION info;
        bool valid = GetFileInformationByHandle(existing, &info) != 0
            && (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0
            && (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0
            && info.nNumberOfLinks == 1;
        CloseHandle(existing);
        if (!valid) {
            free(from_w);
            free(to_w);
            return false;
        }
    }
    bool ok = MoveFileExW(from_w, to_w, MOVEFILE_REPLACE_EXISTING) != 0;
    free(from_w);
    free(to_w);
    return ok;
}

bool loom_file_remove(int folder, const char *name) {
    if (!name) return false;
    wchar_t *wide = NULL;
    if (folder < 0) {
        wide = make_extended_win_path(name);
    } else {
        char *child = resolve_folder_child_ext(folder, name);
        if (!child) return false;
        close_open_file_for_path(child);
        wide = utf8_to_wide(child);
        free(child);
    }
    if (!wide) return false;
    HANDLE h = CreateFileW(wide, FILE_READ_ATTRIBUTES | DELETE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING,
                           FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    free(wide);
    if (h == INVALID_HANDLE_VALUE) return false;
    BY_HANDLE_FILE_INFORMATION info;
    bool ok = false;
    if (GetFileInformationByHandle(h, &info) != 0 && (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
        FILE_DISPOSITION_INFO disp;
        disp.DeleteFile = TRUE;
        ok = SetFileInformationByHandle(h, FileDispositionInfo, &disp, sizeof(disp)) != 0;
    }
    CloseHandle(h);
    return ok;
}

void loom_file_close(int descriptor) {
    WinEntry entry;
    if (!take_entry(descriptor, &entry)) return;
    switch (entry.kind) {
    case WIN_ENTRY_SOCKET:
        if (entry.sock != INVALID_SOCKET) closesocket(entry.sock);
        break;
    case WIN_ENTRY_FILE:
        if (entry.handle != INVALID_HANDLE_VALUE) CloseHandle(entry.handle);
        break;
    case WIN_ENTRY_LOCK:
        if (entry.handle != INVALID_HANDLE_VALUE) {
            OVERLAPPED ov;
            ZeroMemory(&ov, sizeof(ov));
            UnlockFileEx(entry.handle, 0, 1, 0, &ov);
            CloseHandle(entry.handle);
        }
        break;
    case WIN_ENTRY_FOLDER:
    case WIN_ENTRY_FREE:
        break;
    }
    free(entry.path_ext);
}

bool loom_directory_list_names(int descriptor, size_t limit, LoomDirectoryEntryList *out) {
    if (!out) return false;
    out->items = NULL;
    out->count = 0;
    char *folder_ext = NULL;
    if (!verify_folder_descriptor(descriptor, FILE_READ_ATTRIBUTES, NULL, &folder_ext, NULL)) return false;
    char *pattern = join_ext_path(folder_ext, "*");
    free(folder_ext);
    if (!pattern) return false;
    wchar_t *pattern_w = utf8_to_wide(pattern);
    free(pattern);
    if (!pattern_w) return false;

    WIN32_FIND_DATAW data;
    HANDLE find = FindFirstFileExW(pattern_w, FindExInfoBasic, &data, FindExSearchNameMatch, NULL, 0);
    free(pattern_w);
    if (find == INVALID_HANDLE_VALUE) {
        return GetLastError() == ERROR_FILE_NOT_FOUND;
    }
    size_t capacity = 0;
    bool ok = true;
    do {
        if (wcscmp(data.cFileName, L".") == 0 || wcscmp(data.cFileName, L"..") == 0) continue;
        if (out->count >= limit) {
            ok = false;
            break;
        }
        if (out->count == capacity) {
            size_t next = capacity == 0 ? 16 : capacity * 2;
            char **grown = (char **)realloc(out->items, next * sizeof(char *));
            if (!grown) {
                ok = false;
                break;
            }
            out->items = grown;
            capacity = next;
        }
        char *name = wide_to_utf8(data.cFileName);
        if (!name) {
            ok = false;
            break;
        }
        out->items[out->count++] = name;
    } while (FindNextFileW(find, &data));

    DWORD end_err = GetLastError();
    FindClose(find);
    if (!ok || end_err != ERROR_NO_MORE_FILES) {
        loom_directory_free_names(out);
        return false;
    }
    return true;
}

const char *loom_directory_entry_at(const LoomDirectoryEntryList *list, size_t index) {
    if (!list || index >= list->count) return NULL;
    return list->items[index];
}

void loom_directory_free_names(LoomDirectoryEntryList *list) {
    if (!list) return;
    for (size_t i = 0; i < list->count; i++) {
        free(list->items[i]);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
}
#endif

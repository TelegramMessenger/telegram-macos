#ifndef LOOM_DEVELOPER_SOCKET_H
#define LOOM_DEVELOPER_SOCKET_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

int loom_developer_socket_open(const char *path, bool listening);
bool loom_developer_socket_listen(int descriptor);
bool loom_developer_socket_configure(int descriptor);
bool loom_developer_socket_same_user(int descriptor);
int loom_developer_socket_accept(int descriptor);
void loom_developer_socket_shutdown(int descriptor);

typedef enum {
    LoomTransferDone,
    LoomTransferClosed,
    LoomTransferTimedOut
} LoomTransfer;

LoomTransfer loom_developer_read(int descriptor, uint8_t *bytes, size_t capacity, size_t *count, double seconds);
LoomTransfer loom_developer_write(int descriptor, const uint8_t *bytes, size_t count, bool is_socket, double seconds);
bool loom_developer_random_bytes(uint8_t *bytes, size_t count);

typedef struct {
    char **items;
    size_t count;
} LoomDirectoryEntryList;

typedef enum {
    LoomFileMissing,
    LoomFileRegular,
    LoomFileFolder,
    LoomFileSocket,
    LoomFileOther
} LoomFileKind;

typedef struct {
    LoomFileKind kind;
    int64_t device;
    uint64_t inode;
    int64_t size;
    int64_t modified_seconds;
    int64_t modified_nanoseconds;
    uint32_t permissions;
    bool single_link;
    bool owned;
} LoomFileInfo;

bool loom_file_info(int descriptor, LoomFileInfo *out);
bool loom_file_info_at(int folder, const char *name, LoomFileInfo *out);
bool loom_folder_created(int descriptor, int64_t *seconds, int64_t *nanoseconds);
int loom_folder_open(int folder, const char *name, bool follow_links);
bool loom_folder_create(int folder, const char *name);
int loom_file_open(int folder, const char *name);
bool loom_file_read(int descriptor, uint8_t *bytes, size_t capacity, size_t *count);
int loom_file_create(int folder, const char *name);
int loom_file_lock(int folder, const char *name, bool wait);
int loom_file_duplicate(int descriptor);
bool loom_file_set_permissions(int descriptor, uint32_t permissions);
bool loom_file_set_permissions_at(const char *path, uint32_t permissions);
bool loom_file_replace(int folder, const char *from, const char *to);
bool loom_file_remove(int folder, const char *name);
void loom_file_close(int descriptor);

bool loom_directory_list_names(int descriptor, size_t limit, LoomDirectoryEntryList *out);
const char *loom_directory_entry_at(const LoomDirectoryEntryList *list, size_t index);
void loom_directory_free_names(LoomDirectoryEntryList *list);

#ifdef _WIN32
void loom_developer_socket_close_after_send(int descriptor);
int64_t loom_developer_event_create(void);
void loom_developer_event_signal(int64_t event_handle);
void loom_developer_event_close(int64_t event_handle);
int loom_developer_socket_accept_wait(int descriptor, int64_t stop_event);
#endif

#endif

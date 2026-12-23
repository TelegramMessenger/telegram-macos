#ifndef LOOM_DEVELOPER_SOCKET_H
#define LOOM_DEVELOPER_SOCKET_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <time.h>

int loom_developer_socket_open(const char *path, bool listening);
bool loom_developer_socket_listen(int descriptor);
bool loom_developer_socket_configure(int descriptor);
bool loom_developer_socket_same_user(int descriptor);
intptr_t loom_developer_socket_write(int descriptor, const uint8_t *bytes, size_t count, bool is_socket);
bool loom_developer_random_bytes(uint8_t *bytes, size_t count);

typedef struct {
    char **items;
    size_t count;
} LoomDirectoryEntryList;

#ifndef __APPLE__
struct timespec loom_directory_creation_time(int descriptor);
#endif

bool loom_directory_list_names(int descriptor, size_t limit, LoomDirectoryEntryList *out);
const char *loom_directory_entry_at(const LoomDirectoryEntryList *list, size_t index);
void loom_directory_free_names(LoomDirectoryEntryList *list);

#endif

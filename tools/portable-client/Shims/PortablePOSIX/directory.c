#include "PortablePOSIX.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

enum { path_limit = 4096 };

static int32_t walk_dir(char *path, size_t length, int64_t *size, uint64_t *count) {
    struct posix_DIR *directory = posix_opendir(path);
    if (directory == NULL) {
        return -1;
    }
    bool has_slash = length > 0 && path[length - 1] == '/';
    struct posix_dirent *entry;
    while ((entry = posix_readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
            continue;
        }
        size_t name_length = strlen(entry->d_name);
        size_t sep = has_slash ? 0 : 1;
        if (length + sep + name_length >= path_limit) {
            continue;
        }
        if (sep != 0) {
            path[length] = '/';
        }
        memcpy(path + length + sep, entry->d_name, name_length + 1);
        struct posix_stat info;
        if (posix_lstat(path, &info) == 0) {
            *count += 1;
            *size += info.st_blocks * 512;
            if ((info.st_mode & POSIX_S_IFMT) == POSIX_S_IFDIR) {
                walk_dir(path, length + sep + name_length, size, count);
            }
        }
        path[length] = '\0';
    }
    posix_closedir(directory);
    return 0;
}

int32_t posix_dirstat(const char *path, int64_t *size, uint64_t *count) {
    size_t length = strlen(path);
    if (length >= path_limit) {
        errno = ENAMETOOLONG;
        return -1;
    }
    char *buffer = malloc(path_limit);
    if (buffer == NULL) {
        errno = ENOMEM;
        return -1;
    }
    memcpy(buffer, path, length + 1);
    int32_t result = walk_dir(buffer, length, size, count);
    free(buffer);
    return result;
}

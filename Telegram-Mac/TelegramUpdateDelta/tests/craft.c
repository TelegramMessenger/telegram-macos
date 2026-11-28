#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#include <xar/xar.h>

#define MAX_ENTRIES 256

typedef struct {
    char *path;
    xar_file_t file;
} Entry;

static Entry entries[MAX_ENTRIES];
static int entryCount = 0;

static xar_file_t lookup(const char *path)
{
    for (int index = 0; index < entryCount; index++) {
        if (strcmp(entries[index].path, path) == 0) {
            return entries[index].file;
        }
    }
    return NULL;
}

static void remember(const char *path, xar_file_t file)
{
    if (entryCount < MAX_ENTRIES) {
        entries[entryCount].path = strdup(path);
        entries[entryCount].file = file;
        entryCount++;
    }
}

static int setProperties(xar_file_t file, const char *list)
{
    char *copy = strdup(list);
    char *cursor = copy;
    char *pair;
    while ((pair = strsep(&cursor, ",")) != NULL) {
        if (pair[0] == '\0') {
            continue;
        }
        char *value = strchr(pair, '=');
        if (value == NULL) {
            free(copy);
            return -1;
        }
        *value++ = '\0';
        if (xar_prop_set(file, pair, value) != 0) {
            free(copy);
            return -1;
        }
    }
    free(copy);
    return 0;
}

static xar_file_t add(xar_t archive, const char *name, const char *source, int reuse)
{
    char prefix[4096] = "";
    xar_file_t parent = NULL;
    char *copy = strdup(name);
    char *cursor = copy;
    char *component;
    xar_file_t file = NULL;
    while ((component = strsep(&cursor, "/")) != NULL) {
        if (prefix[0] != '\0') {
            strlcat(prefix, "/", sizeof(prefix));
        }
        strlcat(prefix, component, sizeof(prefix));
        if (cursor == NULL) {
            file = xar_add_frompath(archive, parent, component, source);
            if (file != NULL && reuse) {
                remember(prefix, file);
            }
            break;
        }
        xar_file_t existing = reuse ? lookup(prefix) : NULL;
        if (existing == NULL) {
            existing = xar_add_frombuffer(archive, parent, component, "", 1);
            if (existing == NULL) {
                break;
            }
            if (reuse) {
                remember(prefix, existing);
            }
        }
        parent = existing;
    }
    free(copy);
    return file;
}

int main(int argc, char *argv[])
{
    if (argc < 2) {
        fprintf(stderr, "usage: craft out.delta [-a key value]... [-e|-E name path properties]...\n");
        return 2;
    }
    xar_t archive = xar_open(argv[1], WRITE);
    if (archive == NULL) {
        fprintf(stderr, "can't create %s\n", argv[1]);
        return 1;
    }
    xar_opt_set(archive, XAR_OPT_COMPRESSION, "bzip2");
    xar_subdoc_t attributes = xar_subdoc_new(archive, "binary-delta-attributes");
    for (int index = 2; index < argc;) {
        if (strcmp(argv[index], "-a") == 0 && index + 2 < argc) {
            xar_subdoc_prop_set(attributes, argv[index + 1], argv[index + 2]);
            index += 3;
        } else if ((strcmp(argv[index], "-e") == 0 || strcmp(argv[index], "-E") == 0) && index + 3 < argc) {
            xar_file_t file = add(archive, argv[index + 1], argv[index + 2], strcmp(argv[index], "-e") == 0);
            if (file == NULL || setProperties(file, argv[index + 3]) != 0) {
                fprintf(stderr, "can't add %s\n", argv[index + 1]);
                return 1;
            }
            index += 4;
        } else {
            fprintf(stderr, "bad argument %s\n", argv[index]);
            return 2;
        }
    }
    return xar_close(archive) == 0 ? 0 : 1;
}

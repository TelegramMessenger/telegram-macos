#include <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>
#include <bzlib.h>
#include <ctype.h>
#include <copyfile.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <libxml/parser.h>
#include <libxml/tree.h>
#include <limits.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/clonefile.h>
#include <sys/param.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#include <sandbox.h>
#pragma clang diagnostic pop

#define DELTA_ATTRIBUTES_NAME "binary-delta-attributes"
#define PERMISSION_FLAGS (S_IRWXU | S_IRWXG | S_IRWXO | S_ISUID | S_ISGID | S_ISVTX)
#define SUPPORTED_MAJOR_VERSION 2
#define HEADER_SIZE 28
#define MAX_DIGEST CC_SHA512_DIGEST_LENGTH

#ifndef TELEGRAM_UPDATE_DELTA_CPU_SECONDS
#define TELEGRAM_UPDATE_DELTA_CPU_SECONDS 300
#endif

#ifndef TELEGRAM_UPDATE_DELTA_MEMORY_BYTES
#define TELEGRAM_UPDATE_DELTA_MEMORY_BYTES (1536ULL << 20)
#endif

#ifndef TELEGRAM_UPDATE_DELTA_DISK_BYTES
#define TELEGRAM_UPDATE_DELTA_DISK_BYTES (2ULL << 30)
#endif

#ifndef TELEGRAM_UPDATE_DELTA_FILE_BYTES
#define TELEGRAM_UPDATE_DELTA_FILE_BYTES (1ULL << 30)
#endif

#ifndef TELEGRAM_UPDATE_DELTA_AFTER_READ
#define TELEGRAM_UPDATE_DELTA_AFTER_READ()
#endif

#ifndef TELEGRAM_UPDATE_DELTA_BEFORE_WRITE
#define TELEGRAM_UPDATE_DELTA_BEFORE_WRITE(destination, relative)
#endif

enum {
    DeltaDescriptor = 3,
    SourceDescriptor = 4,
    OutputDescriptor = 5
};

typedef enum {
    EntryFile,
    EntryDirectory,
    EntrySymlink
} EntryKind;

typedef enum {
    EncodingNone,
    EncodingBzip2,
    EncodingZlib
} Encoding;

typedef enum {
    DigestNone,
    DigestSHA1,
    DigestSHA256,
    DigestSHA512
} DigestStyle;

typedef struct {
    DigestStyle style;
    unsigned char bytes[MAX_DIGEST];
} Digest;

typedef struct {
    char *path;
    EntryKind kind;
    bool hasMode;
    mode_t mode;
    char *link;
    bool hasData;
    uint64_t dataOffset;
    uint64_t dataLength;
    uint64_t dataSize;
    Encoding encoding;
    Digest extracted;
    Digest archived;
    bool remove;
    bool extract;
    bool patch;
    bool hasPermissions;
    mode_t permissions;
} Entry;

typedef struct {
    Entry *items;
    size_t count;
    size_t capacity;
} Entries;

static const char *const ApplyArgument = "--apply";
static const rlim_t CPULimit = TELEGRAM_UPDATE_DELTA_CPU_SECONDS;
static const rlim_t FileSizeLimit = TELEGRAM_UPDATE_DELTA_FILE_BYTES;
static const rlim_t DescriptorLimit = 256;
static const size_t EntryLimit = 100000;
static const size_t DeltaLimit = 256ULL << 20;
static const size_t TableLimit = 64ULL << 20;
static const uint64_t MemoryLimit = TELEGRAM_UPDATE_DELTA_MEMORY_BYTES;
static const uint64_t DiskLimit = TELEGRAM_UPDATE_DELTA_DISK_BYTES;
static uint64_t sourceBytes = 0;
static uint64_t sourceEntries = 0;
static char outputRoot[MAXPATHLEN];
static uint8_t *deltaBytes = NULL;
static size_t deltaSize = 0;
static size_t heapStart = 0;

static void fail(const char *format, ...) __attribute__((noreturn, format(printf, 1, 2)));

static void fail(const char *format, ...)
{
    va_list arguments;
    va_start(arguments, format);
    fputs("TelegramUpdateDelta: ", stderr);
    vfprintf(stderr, format, arguments);
    fputc('\n', stderr);
    va_end(arguments);
    exit(1);
}

static void limitResources(void)
{
    struct rlimit cpu = { CPULimit, CPULimit };
    struct rlimit fileSize = { FileSizeLimit, FileSizeLimit };
    struct rlimit core = { 0, 0 };
    struct rlimit descriptors = { DescriptorLimit, DescriptorLimit };
    if (setrlimit(RLIMIT_CPU, &cpu) != 0 || setrlimit(RLIMIT_FSIZE, &fileSize) != 0 || setrlimit(RLIMIT_CORE, &core) != 0 || setrlimit(RLIMIT_NOFILE, &descriptors) != 0) {
        fail("can't set resource limits: %s", strerror(errno));
    }
    signal(SIGXFSZ, SIG_IGN);
    signal(SIGPIPE, SIG_IGN);
}

static bool treeBytes(const char *root, bool strict, uint64_t *bytes, uint64_t *entries)
{
    char path[MAXPATHLEN];
    if (strlcpy(path, root, sizeof(path)) >= sizeof(path)) {
        return false;
    }
    char *const paths[] = { path, NULL };
    FTS *walk = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, NULL);
    if (walk == NULL) {
        return false;
    }
    uint64_t total = 0;
    uint64_t count = 0;
    bool success = true;
    while (true) {
        errno = 0;
        FTSENT *entry = fts_read(walk);
        if (entry == NULL) {
            success = errno == 0 || (!strict && errno == ENOENT);
            break;
        }
        if (entry->fts_info == FTS_DNR || entry->fts_info == FTS_ERR || entry->fts_info == FTS_NS) {
            if (strict || entry->fts_errno != ENOENT) {
                success = false;
                break;
            }
            continue;
        }
        if (entry->fts_info == FTS_F) {
            total += (uint64_t)entry->fts_statp->st_size;
        }
        if (entry->fts_info != FTS_DP) {
            count++;
        }
    }
    fts_close(walk);
    *bytes = total;
    *entries = count;
    return success;
}

static bool outputWithinLimits(bool strict)
{
    uint64_t bytes = 0;
    uint64_t entries = 0;
    if (!treeBytes(outputRoot, strict, &bytes, &entries)) {
        return false;
    }
    return bytes <= sourceBytes + DiskLimit && entries <= sourceEntries + EntryLimit;
}

static void *watchdog(void *context)
{
    (void)context;
    for (unsigned tick = 1;; tick++) {
        usleep(50000);
        task_vm_info_data_t information;
        mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
        if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&information, &count) == KERN_SUCCESS && information.phys_footprint > MemoryLimit) {
            static const char message[] = "TelegramUpdateDelta: the memory limit was exceeded\n";
            write(STDERR_FILENO, message, sizeof(message) - 1);
            _exit(3);
        }
        if (tick % 5 == 0 && !outputWithinLimits(false)) {
            static const char message[] = "TelegramUpdateDelta: the disk limit was exceeded or the output can't be measured\n";
            write(STDERR_FILENO, message, sizeof(message) - 1);
            _exit(4);
        }
    }
    return NULL;
}

static void startWatchdog(const char *source)
{
    if (!treeBytes(source, true, &sourceBytes, &sourceEntries)) {
        fail("can't measure the source app");
    }
    pthread_t thread;
    if (pthread_create(&thread, NULL, watchdog, NULL) != 0) {
        fail("can't start the watchdog");
    }
    pthread_detach(thread);
}

static void checkDescriptor(int descriptor, bool folder, char *path)
{
    struct stat status;
    if (fstat(descriptor, &status) != 0) {
        fail("descriptor %d is missing", descriptor);
    }
    mode_t type = status.st_mode & S_IFMT;
    if (folder ? type != S_IFDIR : (type != S_IFREG && type != S_IFIFO)) {
        fail("descriptor %d is of the wrong type", descriptor);
    }
    if (folder && fcntl(descriptor, F_GETPATH, path) != 0) {
        fail("can't resolve descriptor %d", descriptor);
    }
}

static bool safeComponent(const char *component, size_t length)
{
    if (length == 0 || length > NAME_MAX || (length == 1 && component[0] == '.') || (length == 2 && component[0] == '.' && component[1] == '.')) {
        return false;
    }
    for (size_t index = 0; index < length; index++) {
        unsigned char character = (unsigned char)component[index];
        if (character < 0x20 || character == 0x7F || character == '/') {
            return false;
        }
    }
    return true;
}

static bool safeName(const char *name)
{
    size_t length = strlen(name);
    if (!safeComponent(name, length)) {
        return false;
    }
    for (size_t index = 0; index < length; index++) {
        if (name[index] == '"' || name[index] == '\\') {
            return false;
        }
    }
    return true;
}

static bool safePathForProfile(const char *path)
{
    for (const char *cursor = path; *cursor; cursor++) {
        unsigned char character = (unsigned char)*cursor;
        if (character < 0x20 || character == 0x7F || character == '"' || character == '\\') {
            return false;
        }
    }
    return path[0] == '/';
}

static void enterSandbox(const char *sourceRoot)
{
    if (!safePathForProfile(sourceRoot) || !safePathForProfile(outputRoot)) {
        fail("the folders can't be described to the sandbox");
    }
    char *profile = NULL;
    int length = asprintf(&profile,
        "(version 1)\n"
        "(deny default)\n"
        "(allow signal (target self))\n"
        "(allow file-read* (subpath \"%s\") (subpath \"%s\"))\n"
        "(allow file-write* (subpath \"%s\"))\n",
        sourceRoot, outputRoot, outputRoot);
    if (length < 0 || profile == NULL) {
        fail("can't build the sandbox profile");
    }
    char *error = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    int status = sandbox_init(profile, 0, &error);
    if (status != 0) {
        fprintf(stderr, "TelegramUpdateDelta: can't enter the sandbox: %s\n", error ? error : "unknown error");
        sandbox_free_error(error);
        exit(1);
    }
#pragma clang diagnostic pop
    free(profile);
}

static void hex(const unsigned char *bytes, size_t length, char *output)
{
    static const char digits[] = "0123456789abcdef";
    for (size_t index = 0; index < length; index++) {
        output[index * 2] = digits[bytes[index] >> 4];
        output[index * 2 + 1] = digits[bytes[index] & 0x0f];
    }
    output[length * 2] = '\0';
}

static void readDelta(const char *expected)
{
    if (strlen(expected) != CC_SHA256_DIGEST_LENGTH * 2) {
        fail("the expected digest is malformed");
    }
    size_t capacity = 1 << 20;
    deltaBytes = malloc(capacity);
    if (deltaBytes == NULL) {
        fail("can't allocate the delta");
    }
    while (true) {
        if (deltaSize == capacity) {
            if (capacity > DeltaLimit) {
                fail("the delta is too large");
            }
            capacity = capacity * 2 > DeltaLimit + 1 ? DeltaLimit + 1 : capacity * 2;
            uint8_t *grown = realloc(deltaBytes, capacity);
            if (grown == NULL) {
                fail("can't allocate the delta");
            }
            deltaBytes = grown;
        }
        ssize_t count = read(DeltaDescriptor, deltaBytes + deltaSize, capacity - deltaSize);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count < 0) {
            fail("can't read the delta: %s", strerror(errno));
        }
        if (count == 0) {
            break;
        }
        deltaSize += (size_t)count;
    }
    close(DeltaDescriptor);
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(deltaBytes, (CC_LONG)deltaSize, digest);
    char actual[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    hex(digest, sizeof(digest), actual);
    if (strcmp(actual, expected) != 0) {
        fail("the delta isn't the one that was verified");
    }
}

static size_t digestLength(DigestStyle style)
{
    switch (style) {
    case DigestSHA1:
        return CC_SHA1_DIGEST_LENGTH;
    case DigestSHA256:
        return CC_SHA256_DIGEST_LENGTH;
    case DigestSHA512:
        return CC_SHA512_DIGEST_LENGTH;
    default:
        return 0;
    }
}

static bool digestMatches(const Digest *digest, const uint8_t *bytes, size_t length)
{
    unsigned char actual[MAX_DIGEST];
    if (length > UINT32_MAX) {
        return false;
    }
    switch (digest->style) {
    case DigestSHA1:
        CC_SHA1(bytes, (CC_LONG)length, actual);
        break;
    case DigestSHA256:
        CC_SHA256(bytes, (CC_LONG)length, actual);
        break;
    case DigestSHA512:
        CC_SHA512(bytes, (CC_LONG)length, actual);
        break;
    default:
        return false;
    }
    return memcmp(actual, digest->bytes, digestLength(digest->style)) == 0;
}

static uint64_t bigEndian(const uint8_t *bytes, size_t length)
{
    uint64_t value = 0;
    for (size_t index = 0; index < length; index++) {
        value = (value << 8) | bytes[index];
    }
    return value;
}

static bool named(xmlNodePtr node, const char *name)
{
    return node != NULL && node->type == XML_ELEMENT_NODE && xmlStrcmp(node->name, (const xmlChar *)name) == 0;
}

static char *trimmedText(xmlNodePtr node)
{
    xmlChar *value = xmlNodeGetContent(node);
    if (value == NULL) {
        return NULL;
    }
    const char *start = (const char *)value;
    while (*start == ' ' || *start == '\n' || *start == '\t' || *start == '\r') {
        start++;
    }
    size_t length = strlen(start);
    while (length > 0 && (start[length - 1] == ' ' || start[length - 1] == '\n' || start[length - 1] == '\t' || start[length - 1] == '\r')) {
        length--;
    }
    char *copy = strndup(start, length);
    xmlFree(value);
    return copy;
}

static char *rawText(xmlNodePtr node)
{
    xmlChar *value = xmlNodeGetContent(node);
    if (value == NULL) {
        return NULL;
    }
    char *copy = strdup((const char *)value);
    xmlFree(value);
    return copy;
}

static int base64Value(char character)
{
    if (character >= 'A' && character <= 'Z') {
        return character - 'A';
    }
    if (character >= 'a' && character <= 'z') {
        return character - 'a' + 26;
    }
    if (character >= '0' && character <= '9') {
        return character - '0' + 52;
    }
    if (character == '+') {
        return 62;
    }
    if (character == '/') {
        return 63;
    }
    return -1;
}

static char *decodeBase64(const char *text)
{
    size_t length = strlen(text);
    char *output = malloc(length / 4 * 3 + 4);
    if (output == NULL) {
        return NULL;
    }
    size_t produced = 0;
    uint32_t accumulator = 0;
    int bits = 0;
    bool padding = false;
    for (size_t index = 0; index < length; index++) {
        char character = text[index];
        if (character == ' ' || character == '\n' || character == '\r' || character == '\t') {
            continue;
        }
        if (character == '=') {
            padding = true;
            continue;
        }
        int value = base64Value(character);
        if (value < 0 || padding) {
            free(output);
            return NULL;
        }
        accumulator = (accumulator << 6) | (uint32_t)value;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            output[produced++] = (char)((accumulator >> bits) & 0xFF);
        }
    }
    output[produced] = '\0';
    if (strlen(output) != produced) {
        free(output);
        return NULL;
    }
    return output;
}

static char *attributeText(xmlNodePtr node, const char *name)
{
    xmlChar *value = xmlGetProp(node, (const xmlChar *)name);
    if (value == NULL) {
        return NULL;
    }
    char *copy = strdup((const char *)value);
    xmlFree(value);
    return copy;
}

static bool parseUnsigned(const char *text, int base, uint64_t *value)
{
    if (text == NULL || text[0] == '\0' || text[0] == '-' || text[0] == '+') {
        return false;
    }
    char *end = NULL;
    errno = 0;
    unsigned long long parsed = strtoull(text, &end, base);
    if (errno != 0 || end == text || *end != '\0') {
        return false;
    }
    *value = parsed;
    return true;
}

static bool parseDigest(xmlNodePtr node, Digest *digest)
{
    char *style = attributeText(node, "style");
    char *text = trimmedText(node);
    bool success = false;
    if (style != NULL && text != NULL) {
        if (strcmp(style, "sha1") == 0) {
            digest->style = DigestSHA1;
        } else if (strcmp(style, "sha256") == 0) {
            digest->style = DigestSHA256;
        } else if (strcmp(style, "sha512") == 0) {
            digest->style = DigestSHA512;
        } else {
            digest->style = DigestNone;
        }
        size_t length = digestLength(digest->style);
        if (length > 0 && strlen(text) == length * 2) {
            success = true;
            for (size_t index = 0; index < length && success; index++) {
                unsigned int byte = 0;
                success = sscanf(text + index * 2, "%2x", &byte) == 1 && isxdigit((unsigned char)text[index * 2]) && isxdigit((unsigned char)text[index * 2 + 1]);
                digest->bytes[index] = (unsigned char)byte;
            }
        }
    }
    free(style);
    free(text);
    return success;
}

static void parseData(xmlNodePtr data, Entry *entry)
{
    bool hasLength = false;
    bool hasOffset = false;
    bool hasSize = false;
    entry->encoding = EncodingNone;
    for (xmlNodePtr child = data->children; child != NULL; child = child->next) {
        if (child->type != XML_ELEMENT_NODE) {
            continue;
        }
        char *text = NULL;
        if (named(child, "length")) {
            text = trimmedText(child);
            hasLength = parseUnsigned(text, 10, &entry->dataLength);
        } else if (named(child, "offset")) {
            text = trimmedText(child);
            hasOffset = parseUnsigned(text, 10, &entry->dataOffset);
        } else if (named(child, "size")) {
            text = trimmedText(child);
            hasSize = parseUnsigned(text, 10, &entry->dataSize);
        } else if (named(child, "encoding")) {
            text = attributeText(child, "style");
            if (text != NULL && strcmp(text, "application/x-bzip2") == 0) {
                entry->encoding = EncodingBzip2;
            } else if (text != NULL && strcmp(text, "application/x-gzip") == 0) {
                entry->encoding = EncodingZlib;
            } else if (text == NULL || strcmp(text, "application/octet-stream") != 0) {
                fail("the delta has an unsupported encoding");
            }
        } else if (named(child, "extracted-checksum")) {
            if (!parseDigest(child, &entry->extracted)) {
                fail("the delta has an unsupported checksum");
            }
        } else if (named(child, "archived-checksum")) {
            if (!parseDigest(child, &entry->archived)) {
                fail("the delta has an unsupported checksum");
            }
        }
        free(text);
    }
    if (!hasLength || !hasOffset || !hasSize || entry->extracted.style == DigestNone) {
        fail("the delta has incomplete data");
    }
    if (entry->dataOffset > deltaSize - heapStart || entry->dataLength > deltaSize - heapStart - entry->dataOffset) {
        fail("the delta's data is out of bounds");
    }
    if (entry->dataSize > FileSizeLimit) {
        fail("the delta has an entry that is too large");
    }
    entry->hasData = true;
}

static void appendEntry(Entries *entries, Entry entry)
{
    if (entries->count >= EntryLimit) {
        fail("the delta has too many entries");
    }
    if (entries->count == entries->capacity) {
        size_t capacity = entries->capacity == 0 ? 64 : entries->capacity * 2;
        Entry *grown = realloc(entries->items, capacity * sizeof(Entry));
        if (grown == NULL) {
            fail("can't allocate the delta's entries");
        }
        entries->items = grown;
        entries->capacity = capacity;
    }
    entries->items[entries->count++] = entry;
}

static void parseFile(xmlNodePtr node, const char *prefix, Entries *entries, size_t depth, bool underLink)
{
    if (depth > MAXPATHLEN / 2) {
        fail("the delta is nested too deeply");
    }
    Entry entry;
    memset(&entry, 0, sizeof(entry));
    char *name = NULL;
    char *type = NULL;
    for (xmlNodePtr child = node->children; child != NULL; child = child->next) {
        if (child->type != XML_ELEMENT_NODE) {
            continue;
        }
        if (named(child, "name")) {
            if (name != NULL) {
                fail("the delta has an unsupported entry name");
            }
            char *encoding = attributeText(child, "enctype");
            char *text = rawText(child);
            if (encoding == NULL) {
                name = text;
            } else if (strcmp(encoding, "base64") == 0 && text != NULL) {
                name = decodeBase64(text);
                free(text);
                if (name == NULL) {
                    fail("the delta has an unsupported entry name");
                }
            } else {
                fail("the delta has an unsupported entry name");
            }
            free(encoding);
        } else if (named(child, "type")) {
            free(type);
            type = trimmedText(child);
        } else if (named(child, "mode")) {
            char *text = trimmedText(child);
            uint64_t mode = 0;
            if (!parseUnsigned(text, 8, &mode) || mode > 07777) {
                fail("the delta has an unsupported mode");
            }
            entry.hasMode = true;
            entry.mode = (mode_t)mode;
            free(text);
        } else if (named(child, "link")) {
            free(entry.link);
            entry.link = rawText(child);
        } else if (named(child, "data")) {
            parseData(child, &entry);
        } else if (named(child, "delete")) {
            entry.remove = true;
        } else if (named(child, "extract")) {
            entry.extract = true;
        } else if (named(child, "binary-delta")) {
            entry.patch = true;
        } else if (named(child, "mod-permissions")) {
            char *text = trimmedText(child);
            uint64_t permissions = 0;
            if (!parseUnsigned(text, 10, &permissions) || (permissions != 0755 && permissions != 0644)) {
                fail("the delta has unsupported permissions");
            }
            entry.hasPermissions = true;
            entry.permissions = (mode_t)permissions;
            free(text);
        } else if (named(child, "ea") || named(child, "acl") || named(child, "flags") || named(child, "ext2") || named(child, "FinderInfo")) {
            fail("the delta has an unsupported entry");
        }
    }
    if (name == NULL || !safeComponent(name, strlen(name))) {
        fail("the delta has an unsafe entry path");
    }
    if (type != NULL && strcmp(type, "file") == 0) {
        entry.kind = EntryFile;
    } else if (type != NULL && strcmp(type, "directory") == 0) {
        entry.kind = EntryDirectory;
    } else if (type != NULL && strcmp(type, "symlink") == 0) {
        entry.kind = EntrySymlink;
    } else {
        fail("the delta has an unsupported entry");
    }
    free(type);
    if (prefix == NULL) {
        entry.path = name;
    } else {
        if (asprintf(&entry.path, "%s/%s", prefix, name) < 0) {
            fail("can't allocate an entry path");
        }
        free(name);
    }
    if (strlen(entry.path) >= MAXPATHLEN / 2) {
        fail("the delta has an unsafe entry path");
    }
    bool deleteOnly = entry.remove && !entry.extract && !entry.patch && !entry.hasPermissions;
    if (underLink && !deleteOnly) {
        fail("the delta has an entry under a link");
    }
    if (entry.extract) {
        if (entry.kind == EntrySymlink && (entry.link == NULL || entry.link[0] == '\0' || strlen(entry.link) >= MAXPATHLEN)) {
            fail("the delta has a link without a target");
        }
        if (entry.kind != EntrySymlink && entry.hasMode && (entry.mode & 07777) != 0755 && (entry.kind == EntryDirectory || (entry.mode & 07777) != 0644)) {
            fail("the delta has an unsupported mode");
        }
    }
    if (entry.patch && !entry.hasData) {
        fail("the delta has a patch without data");
    }
    appendEntry(entries, entry);
    const char *path = entries->items[entries->count - 1].path;
    for (xmlNodePtr child = node->children; child != NULL; child = child->next) {
        if (named(child, "file")) {
            parseFile(child, path, entries, depth + 1, underLink || entry.kind == EntrySymlink);
        }
    }
}

static int comparePaths(const void *first, const void *second)
{
    return strcmp(*(char *const *)first, *(char *const *)second);
}

static void checkUniquePaths(const Entries *entries)
{
    if (entries->count < 2) {
        return;
    }
    char **paths = malloc(entries->count * sizeof(char *));
    if (paths == NULL) {
        fail("can't allocate the delta's paths");
    }
    for (size_t index = 0; index < entries->count; index++) {
        paths[index] = entries->items[index].path;
    }
    qsort(paths, entries->count, sizeof(char *), comparePaths);
    for (size_t index = 1; index < entries->count; index++) {
        if (strcmp(paths[index - 1], paths[index]) == 0) {
            fail("the delta lists %s twice", paths[index]);
        }
    }
    free(paths);
}

static void readAttributes(xmlNodePtr root, char *before, char *after)
{
    bool hasMajor = false;
    before[0] = '\0';
    after[0] = '\0';
    for (xmlNodePtr node = root->children; node != NULL; node = node->next) {
        if (!named(node, "subdoc")) {
            continue;
        }
        char *documentName = attributeText(node, "subdoc_name");
        bool attributes = documentName != NULL && strcmp(documentName, DELTA_ATTRIBUTES_NAME) == 0;
        free(documentName);
        if (!attributes) {
            continue;
        }
        for (xmlNodePtr child = node->children; child != NULL; child = child->next) {
            if (child->type != XML_ELEMENT_NODE) {
                continue;
            }
            char *text = trimmedText(child);
            if (text == NULL) {
                continue;
            }
            if (named(child, "major-version")) {
                uint64_t major = 0;
                hasMajor = parseUnsigned(text, 10, &major) && major == SUPPORTED_MAJOR_VERSION;
                if (!hasMajor) {
                    fail("unsupported delta version");
                }
            } else if (named(child, "before-tree-sha1") && strlen(text) == CC_SHA1_DIGEST_LENGTH * 2) {
                strlcpy(before, text, CC_SHA1_DIGEST_LENGTH * 2 + 1);
            } else if (named(child, "after-tree-sha1") && strlen(text) == CC_SHA1_DIGEST_LENGTH * 2) {
                strlcpy(after, text, CC_SHA1_DIGEST_LENGTH * 2 + 1);
            }
            free(text);
        }
    }
    if (!hasMajor) {
        fail("unsupported delta version");
    }
    if (before[0] == '\0' || after[0] == '\0') {
        fail("the delta has no tree hashes");
    }
}

static void parseDelta(Entries *entries, char *before, char *after)
{
    if (deltaSize < HEADER_SIZE || memcmp(deltaBytes, "xar!", 4) != 0) {
        fail("the delta is not a xar archive");
    }
    size_t headerSize = (size_t)bigEndian(deltaBytes + 4, 2);
    uint64_t version = bigEndian(deltaBytes + 6, 2);
    uint64_t compressedLength = bigEndian(deltaBytes + 8, 8);
    uint64_t tableLength = bigEndian(deltaBytes + 16, 8);
    if (headerSize < HEADER_SIZE || headerSize > deltaSize || version != 1 || compressedLength > deltaSize - headerSize || tableLength == 0 || tableLength > TableLimit) {
        fail("the delta has a malformed header");
    }
    heapStart = headerSize + (size_t)compressedLength;
    uint8_t *table = malloc((size_t)tableLength + 1);
    if (table == NULL) {
        fail("can't allocate the delta's table of contents");
    }
    uLongf inflated = (uLongf)tableLength;
    if (uncompress(table, &inflated, deltaBytes + headerSize, (uLong)compressedLength) != Z_OK || inflated != tableLength) {
        fail("the delta's table of contents is malformed");
    }
    table[tableLength] = '\0';
    xmlDocPtr document = xmlReadMemory((const char *)table, (int)tableLength, NULL, NULL, XML_PARSE_NONET | XML_PARSE_NOBLANKS | XML_PARSE_NOERROR | XML_PARSE_NOWARNING);
    free(table);
    if (document == NULL || document->intSubset != NULL || document->extSubset != NULL) {
        fail("the delta's table of contents is malformed");
    }
    xmlNodePtr root = xmlDocGetRootElement(document);
    if (!named(root, "xar")) {
        fail("the delta's table of contents is malformed");
    }
    readAttributes(root, before, after);
    bool hasTable = false;
    for (xmlNodePtr node = root->children; node != NULL; node = node->next) {
        if (!named(node, "toc")) {
            continue;
        }
        if (hasTable) {
            fail("the delta's table of contents is malformed");
        }
        hasTable = true;
        for (xmlNodePtr child = node->children; child != NULL; child = child->next) {
            if (named(child, "file")) {
                parseFile(child, NULL, entries, 0, false);
            }
        }
    }
    xmlFreeDoc(document);
    if (!hasTable) {
        fail("the delta's table of contents is malformed");
    }
    checkUniquePaths(entries);
}

static uint8_t *entryData(const Entry *entry)
{
    const uint8_t *archived = deltaBytes + heapStart + entry->dataOffset;
    if (entry->archived.style != DigestNone && !digestMatches(&entry->archived, archived, (size_t)entry->dataLength)) {
        fail("%s doesn't match its archived checksum", entry->path);
    }
    uint8_t *output = malloc((size_t)entry->dataSize + 1);
    if (output == NULL) {
        fail("can't allocate %s", entry->path);
    }
    bool success = false;
    switch (entry->encoding) {
    case EncodingNone:
        success = entry->dataLength == entry->dataSize;
        if (success) {
            memcpy(output, archived, (size_t)entry->dataSize);
        }
        break;
    case EncodingBzip2:
        if (entry->dataLength <= UINT_MAX && entry->dataSize <= UINT_MAX) {
            unsigned int produced = (unsigned int)entry->dataSize;
            success = BZ2_bzBuffToBuffDecompress((char *)output, &produced, (char *)archived, (unsigned int)entry->dataLength, 0, 0) == BZ_OK && produced == entry->dataSize;
        }
        break;
    case EncodingZlib: {
        uLongf produced = (uLongf)entry->dataSize;
        success = uncompress(output, &produced, archived, (uLong)entry->dataLength) == Z_OK && produced == entry->dataSize;
        break;
    }
    }
    if (!success) {
        fail("can't decompress %s", entry->path);
    }
    if (!digestMatches(&entry->extracted, output, (size_t)entry->dataSize)) {
        fail("%s doesn't match its checksum", entry->path);
    }
    return output;
}

typedef struct {
    const uint8_t *data;
    size_t size;
    size_t offset;
    bool compressed;
    bool open;
    bool ended;
    bz_stream stream;
} PatchStream;

static bool patchStreamOpen(PatchStream *stream, const uint8_t *data, size_t size, bool compressed)
{
    memset(stream, 0, sizeof(*stream));
    stream->data = data;
    stream->size = size;
    stream->compressed = compressed;
    if (!compressed) {
        return true;
    }
    if (size > UINT_MAX || BZ2_bzDecompressInit(&stream->stream, 0, 0) != BZ_OK) {
        return false;
    }
    stream->open = true;
    stream->stream.next_in = (char *)data;
    stream->stream.avail_in = (unsigned int)size;
    return true;
}

static void patchStreamClose(PatchStream *stream)
{
    if (stream->open) {
        BZ2_bzDecompressEnd(&stream->stream);
        stream->open = false;
    }
}

static bool patchStreamRead(PatchStream *stream, uint8_t *output, size_t length)
{
    if (!stream->compressed) {
        if (length > stream->size - stream->offset) {
            return false;
        }
        memcpy(output, stream->data + stream->offset, length);
        stream->offset += length;
        return true;
    }
    size_t done = 0;
    while (done < length) {
        if (stream->ended) {
            return false;
        }
        size_t chunk = length - done > UINT_MAX ? UINT_MAX : length - done;
        stream->stream.next_out = (char *)(output + done);
        stream->stream.avail_out = (unsigned int)chunk;
        int status = BZ2_bzDecompress(&stream->stream);
        size_t produced = chunk - stream->stream.avail_out;
        done += produced;
        if (status == BZ_STREAM_END) {
            stream->ended = true;
        } else if (status != BZ_OK || (produced == 0 && stream->stream.avail_in == 0)) {
            return false;
        }
    }
    return true;
}

static int64_t patchOffset(const uint8_t *bytes)
{
    int64_t value = bytes[7] & 0x7F;
    for (int index = 6; index >= 0; index--) {
        value = value * 256 + bytes[index];
    }
    return (bytes[7] & 0x80) ? -value : value;
}

static uint8_t *applyPatch(const uint8_t *old, size_t oldSize, const uint8_t *patch, size_t patchSize, size_t *resultSize)
{
    if (patchSize < 32) {
        return NULL;
    }
    bool compressed;
    if (memcmp(patch, "BSDIFF40", 8) == 0) {
        compressed = true;
    } else if (memcmp(patch, "BSDIFN40", 8) == 0) {
        compressed = false;
    } else {
        return NULL;
    }
    int64_t controlLength = patchOffset(patch + 8);
    int64_t diffLength = patchOffset(patch + 16);
    int64_t newSize = patchOffset(patch + 24);
    if (controlLength < 0 || diffLength < 0 || newSize < 0 || (uint64_t)controlLength > patchSize - 32 || (uint64_t)diffLength > patchSize - 32 - (uint64_t)controlLength || (uint64_t)newSize > FileSizeLimit) {
        return NULL;
    }
    size_t diffStart = 32 + (size_t)controlLength;
    size_t extraStart = diffStart + (size_t)diffLength;
    PatchStream control;
    PatchStream diff;
    PatchStream extra;
    bool opened = patchStreamOpen(&control, patch + 32, (size_t)controlLength, compressed);
    opened = patchStreamOpen(&diff, patch + diffStart, (size_t)diffLength, compressed) && opened;
    opened = patchStreamOpen(&extra, patch + extraStart, patchSize - extraStart, compressed) && opened;
    uint8_t *result = opened ? malloc((size_t)newSize + 1) : NULL;
    bool success = result != NULL;
    int64_t oldPosition = 0;
    int64_t newPosition = 0;
    while (success && newPosition < newSize) {
        uint8_t buffer[24];
        if (!patchStreamRead(&control, buffer, sizeof(buffer))) {
            success = false;
            break;
        }
        int64_t add = patchOffset(buffer);
        int64_t copy = patchOffset(buffer + 8);
        int64_t seek = patchOffset(buffer + 16);
        if (add < 0 || copy < 0 || add > newSize - newPosition || oldPosition > INT64_MAX - add) {
            success = false;
            break;
        }
        if (!patchStreamRead(&diff, result + newPosition, (size_t)add)) {
            success = false;
            break;
        }
        for (int64_t index = 0; index < add; index++) {
            int64_t position = oldPosition + index;
            if (position >= 0 && (uint64_t)position < oldSize) {
                result[newPosition + index] += old[position];
            }
        }
        newPosition += add;
        oldPosition += add;
        if (copy > newSize - newPosition || (seek > 0 && oldPosition > INT64_MAX - seek) || (seek < 0 && oldPosition < INT64_MIN - seek)) {
            success = false;
            break;
        }
        if (!patchStreamRead(&extra, result + newPosition, (size_t)copy)) {
            success = false;
            break;
        }
        newPosition += copy;
        oldPosition += seek;
    }
    patchStreamClose(&control);
    patchStreamClose(&diff);
    patchStreamClose(&extra);
    if (!success) {
        free(result);
        return NULL;
    }
    *resultSize = (size_t)newSize;
    return result;
}

static int compareTreeEntries(const FTSENT **first, const FTSENT **second)
{
    return strcoll((*first)->fts_name, (*second)->fts_name);
}

static int openRegular(const char *path)
{
    int descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (descriptor < 0) {
        return -1;
    }
    struct stat status;
    int flags = fcntl(descriptor, F_GETFL);
    if (fstat(descriptor, &status) != 0 || !S_ISREG(status.st_mode) || flags < 0 || fcntl(descriptor, F_SETFL, flags & ~O_NONBLOCK) != 0) {
        close(descriptor);
        return -1;
    }
    return descriptor;
}

static bool hashEntry(unsigned char *hash, const FTSENT *entry)
{
    if (entry->fts_info == FTS_SL) {
        char destination[MAXPATHLEN + 1];
        ssize_t length = readlink(entry->fts_path, destination, MAXPATHLEN);
        if (length < 0) {
            return false;
        }
        CC_SHA1(destination, (CC_LONG)length, hash);
        return true;
    }
    if (entry->fts_info == FTS_D) {
        memset(hash, 0xdd, CC_SHA1_DIGEST_LENGTH);
        return true;
    }
    if (entry->fts_info != FTS_F) {
        return false;
    }
    int descriptor = openRegular(entry->fts_path);
    if (descriptor < 0) {
        return false;
    }
    CC_SHA1_CTX context;
    CC_SHA1_Init(&context);
    static unsigned char buffer[1 << 20];
    bool success = true;
    while (true) {
        ssize_t count = read(descriptor, buffer, sizeof(buffer));
        if (count < 0) {
            success = false;
            break;
        }
        if (count == 0) {
            break;
        }
        CC_SHA1_Update(&context, buffer, (CC_LONG)count);
    }
    close(descriptor);
    CC_SHA1_Final(hash, &context);
    return success;
}

static bool appendFileSystemRepresentation(CC_SHA1_CTX *context, const char *relative)
{
    CFStringRef string = CFStringCreateWithBytes(kCFAllocatorDefault, (const UInt8 *)relative, (CFIndex)strlen(relative), kCFStringEncodingUTF8, false);
    if (string == NULL) {
        return false;
    }
    char representation[MAXPATHLEN * 4];
    Boolean converted = CFStringGetFileSystemRepresentation(string, representation, sizeof(representation));
    CFRelease(string);
    if (!converted) {
        return false;
    }
    CC_SHA1_Update(context, representation, (CC_LONG)strlen(representation));
    return true;
}

static bool hashOfTree(const char *root, char *output)
{
    char rootPath[MAXPATHLEN];
    if (strlcpy(rootPath, root, sizeof(rootPath)) >= sizeof(rootPath)) {
        return false;
    }
    char *const paths[] = { rootPath, NULL };
    FTS *walk = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR, compareTreeEntries);
    if (walk == NULL) {
        return false;
    }
    size_t rootLength = strlen(rootPath);
    CC_SHA1_CTX context;
    CC_SHA1_Init(&context);
    bool success = true;
    while (true) {
        errno = 0;
        FTSENT *entry = fts_read(walk);
        if (entry == NULL) {
            success = errno == 0;
            break;
        }
        if (entry->fts_info != FTS_F && entry->fts_info != FTS_SL && entry->fts_info != FTS_D) {
            if (entry->fts_info == FTS_DNR || entry->fts_info == FTS_ERR || entry->fts_info == FTS_NS) {
                success = false;
                break;
            }
            continue;
        }
        if (strncmp(entry->fts_path, rootPath, rootLength) != 0) {
            success = false;
            break;
        }
        const char *relative = entry->fts_path + rootLength;
        if (relative[0] == '\0' || strcmp(relative, "/Icon\r") == 0) {
            continue;
        }
        unsigned char fileHash[CC_SHA1_DIGEST_LENGTH];
        if (!hashEntry(fileHash, entry)) {
            success = false;
            break;
        }
        CC_SHA1_Update(&context, fileHash, sizeof(fileHash));
        if (!appendFileSystemRepresentation(&context, relative)) {
            success = false;
            break;
        }
        uint16_t mode = entry->fts_statp->st_mode;
        if (entry->fts_info == FTS_SL) {
            mode = 0755;
        }
        uint16_t type = entry->fts_info;
        uint16_t permissions = mode & PERMISSION_FLAGS;
        CC_SHA1_Update(&context, &type, sizeof(type));
        CC_SHA1_Update(&context, &permissions, sizeof(permissions));
    }
    fts_close(walk);
    if (!success) {
        return false;
    }
    unsigned char hash[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1_Final(hash, &context);
    hex(hash, sizeof(hash), output);
    return true;
}

static bool safeEntryPath(const char *path)
{
    size_t length = strlen(path);
    if (length == 0 || length >= MAXPATHLEN / 2 || path[0] == '/') {
        return false;
    }
    const char *component = path;
    while (true) {
        const char *end = strchr(component, '/');
        size_t componentLength = end ? (size_t)(end - component) : strlen(component);
        if (!safeComponent(component, componentLength)) {
            return false;
        }
        if (end == NULL) {
            return true;
        }
        component = end + 1;
    }
}

static int parentFolder(int root, const char *relative, const char **leaf, bool *missing)
{
    *missing = false;
    int current = dup(root);
    if (current < 0) {
        return -1;
    }
    const char *component = relative;
    while (true) {
        const char *end = strchr(component, '/');
        if (end == NULL) {
            *leaf = component;
            return current;
        }
        size_t length = (size_t)(end - component);
        char name[NAME_MAX + 1];
        if (length == 0 || length > NAME_MAX) {
            close(current);
            return -1;
        }
        memcpy(name, component, length);
        name[length] = '\0';
        int next = openat(current, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        int error = errno;
        close(current);
        if (next < 0) {
            *missing = error == ENOENT;
            return -1;
        }
        current = next;
        component = end + 1;
    }
}

static bool folderIsEmpty(const char *path)
{
    DIR *folder = opendir(path);
    if (folder == NULL) {
        return false;
    }
    bool empty = true;
    struct dirent *item;
    while ((item = readdir(folder)) != NULL) {
        if (strcmp(item->d_name, ".") != 0 && strcmp(item->d_name, "..") != 0) {
            empty = false;
            break;
        }
    }
    closedir(folder);
    return empty;
}

static int openFolderAt(int folder, const char *name)
{
    return openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

static int openRegularAt(int folder, const char *name, int flags)
{
    int descriptor = openat(folder, name, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (descriptor < 0) {
        return -1;
    }
    struct stat status;
    int current = fcntl(descriptor, F_GETFL);
    if (fstat(descriptor, &status) != 0 || !S_ISREG(status.st_mode) || current < 0 || fcntl(descriptor, F_SETFL, current & ~O_NONBLOCK) != 0) {
        close(descriptor);
        return -1;
    }
    return descriptor;
}

static bool removeAt(int folder, const char *name, unsigned depth);

static bool removeTreeAt(int folder, const char *name, unsigned depth)
{
    if (depth > MAXPATHLEN / 2) {
        return false;
    }
    int descriptor = openFolderAt(folder, name);
    if (descriptor < 0) {
        return false;
    }
    DIR *listing = fdopendir(descriptor);
    if (listing == NULL) {
        close(descriptor);
        return false;
    }
    bool success = true;
    for (unsigned pass = 0; success; pass++) {
        if (pass > 1000) {
            success = false;
            break;
        }
        rewinddir(listing);
        bool found = false;
        struct dirent *item;
        while (success && (item = readdir(listing)) != NULL) {
            if (strcmp(item->d_name, ".") == 0 || strcmp(item->d_name, "..") == 0) {
                continue;
            }
            found = true;
            success = removeAt(dirfd(listing), item->d_name, depth + 1);
        }
        if (!found) {
            break;
        }
    }
    closedir(listing);
    return success && unlinkat(folder, name, AT_REMOVEDIR) == 0;
}

static bool removeAt(int folder, const char *name, unsigned depth)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
        return errno == ENOENT;
    }
    if (S_ISDIR(status.st_mode)) {
        return removeTreeAt(folder, name, depth);
    }
    return unlinkat(folder, name, 0) == 0;
}

static bool copyTreeAt(int sourceFolder, int destinationFolder, const char *name, unsigned depth)
{
    struct stat status;
    if (depth > MAXPATHLEN / 2 || fstatat(sourceFolder, name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
        return false;
    }
    mode_t mode = status.st_mode & 07777;
    if (S_ISLNK(status.st_mode)) {
        char target[MAXPATHLEN + 1];
        ssize_t length = readlinkat(sourceFolder, name, target, MAXPATHLEN);
        if (length < 0) {
            return false;
        }
        target[length] = '\0';
        return symlinkat(target, destinationFolder, name) == 0;
    }
    if (S_ISREG(status.st_mode)) {
        int input = openRegularAt(sourceFolder, name, O_RDONLY);
        if (input < 0) {
            return false;
        }
        int output = openat(destinationFolder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        bool success = output >= 0 && fcopyfile(input, output, NULL, COPYFILE_DATA) == 0 && fchmod(output, mode) == 0;
        close(input);
        if (output >= 0 && close(output) != 0) {
            success = false;
        }
        return success;
    }
    if (!S_ISDIR(status.st_mode) || mkdirat(destinationFolder, name, 0700) != 0) {
        return false;
    }
    int source = openFolderAt(sourceFolder, name);
    int destination = openFolderAt(destinationFolder, name);
    int listingDescriptor = source >= 0 ? dup(source) : -1;
    DIR *listing = listingDescriptor >= 0 ? fdopendir(listingDescriptor) : NULL;
    bool success = source >= 0 && destination >= 0 && listing != NULL;
    if (listing == NULL && listingDescriptor >= 0) {
        close(listingDescriptor);
    }
    struct dirent *item;
    while (success && (item = readdir(listing)) != NULL) {
        if (strcmp(item->d_name, ".") != 0 && strcmp(item->d_name, "..") != 0) {
            success = copyTreeAt(source, destination, item->d_name, depth + 1);
        }
    }
    if (listing != NULL) {
        closedir(listing);
    }
    if (success && fchmod(destination, mode) != 0) {
        success = false;
    }
    if (source >= 0) {
        close(source);
    }
    if (destination >= 0) {
        close(destination);
    }
    return success;
}

static bool copyTree(const char *name)
{
    if (clonefileat(SourceDescriptor, name, OutputDescriptor, name, CLONE_NOFOLLOW) == 0) {
        return true;
    }
    removeAt(OutputDescriptor, name, 0);
    return copyTreeAt(SourceDescriptor, OutputDescriptor, name, 0);
}

static bool modifyPermissionsAt(int folder, const char *name, mode_t requested)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) != 0 || (S_ISDIR(status.st_mode) && requested != 0755)) {
        return false;
    }
    mode_t mode = (status.st_mode & ~PERMISSION_FLAGS & 07777) | requested;
    if (S_ISLNK(status.st_mode)) {
        return fchmodat(folder, name, mode, AT_SYMLINK_NOFOLLOW) == 0;
    }
    int descriptor = S_ISDIR(status.st_mode) ? openFolderAt(folder, name) : openRegularAt(folder, name, O_RDONLY);
    if (descriptor < 0) {
        return false;
    }
    struct stat opened;
    bool success = fstat(descriptor, &opened) == 0 && (opened.st_mode & S_IFMT) == (status.st_mode & S_IFMT) && (S_ISDIR(opened.st_mode) || opened.st_nlink == 1) && fchmod(descriptor, mode) == 0;
    close(descriptor);
    return success;
}

static uint8_t *readDescriptor(int descriptor, size_t *size)
{
    struct stat status;
    if (fstat(descriptor, &status) != 0 || !S_ISREG(status.st_mode) || status.st_size < 0 || (uint64_t)status.st_size > FileSizeLimit) {
        return NULL;
    }
    size_t length = (size_t)status.st_size;
    uint8_t *bytes = malloc(length + 1);
    size_t done = 0;
    while (bytes != NULL && done < length) {
        ssize_t count = read(descriptor, bytes + done, length - done);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            free(bytes);
            bytes = NULL;
            break;
        }
        done += (size_t)count;
    }
    *size = length;
    return bytes;
}

static bool writeAll(int descriptor, const uint8_t *bytes, size_t length)
{
    size_t done = 0;
    while (done < length) {
        ssize_t count = write(descriptor, bytes + done, length - done);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            return false;
        }
        done += (size_t)count;
    }
    return true;
}

static bool writePatchedAt(int folder, const char *name, const uint8_t *bytes, size_t length, mode_t sourceMode)
{
    struct stat status;
    mode_t mode;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) == 0) {
        if (!S_ISREG(status.st_mode)) {
            return false;
        }
        mode = sourceMode & 0777;
    } else if (errno == ENOENT) {
        mode_t mask = umask(0);
        umask(mask);
        mode = 0666 & ~mask;
    } else {
        return false;
    }
    char temporary[64];
    int descriptor = -1;
    for (int attempt = 0; attempt < 16 && descriptor < 0; attempt++) {
        snprintf(temporary, sizeof(temporary), ".telegram-update-delta-%08x%08x", arc4random(), arc4random());
        descriptor = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (descriptor < 0 && errno != EEXIST) {
            return false;
        }
    }
    if (descriptor < 0) {
        return false;
    }
    bool success = writeAll(descriptor, bytes, length) && fchmod(descriptor, mode) == 0;
    if (close(descriptor) != 0) {
        success = false;
    }
    if (!success || renameat(folder, temporary, folder, name) != 0) {
        unlinkat(folder, temporary, 0);
        return false;
    }
    return true;
}

static bool writeNewFileAt(int folder, const char *name, const uint8_t *bytes, size_t length, mode_t mode)
{
    int descriptor = openat(folder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (descriptor < 0) {
        return false;
    }
    bool success = writeAll(descriptor, bytes, length) && fchmod(descriptor, mode) == 0;
    return close(descriptor) == 0 && success;
}

static bool replaceableAt(int folder, const char *name)
{
    struct stat status;
    if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) != 0) {
        return errno == ENOENT;
    }
    return !S_ISDIR(status.st_mode) && unlinkat(folder, name, 0) == 0;
}

static void extractEntry(const Entry *entry, int folder, const char *name)
{
    switch (entry->kind) {
    case EntryFile: {
        uint8_t *bytes = entry->hasData ? entryData(entry) : calloc(1, 1);
        size_t length = entry->hasData ? (size_t)entry->dataSize : 0;
        if (bytes == NULL || !replaceableAt(folder, name) || !writeNewFileAt(folder, name, bytes, length, entry->hasMode ? (entry->mode & 0777) : 0644)) {
            fail("can't extract %s", entry->path);
        }
        free(bytes);
        break;
    }
    case EntryDirectory: {
        struct stat status;
        if (fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) == 0) {
            if (!S_ISDIR(status.st_mode) && (!removeAt(folder, name, 0) || mkdirat(folder, name, 0700) != 0)) {
                fail("can't extract %s", entry->path);
            }
        } else if (errno != ENOENT || mkdirat(folder, name, 0700) != 0) {
            fail("can't extract %s", entry->path);
        }
        int descriptor = openFolderAt(folder, name);
        bool changed = descriptor >= 0 && fchmod(descriptor, 0755) == 0;
        if (descriptor >= 0) {
            close(descriptor);
        }
        if (!changed) {
            fail("can't extract %s", entry->path);
        }
        break;
    }
    case EntrySymlink:
        if (!replaceableAt(folder, name) || symlinkat(entry->link, folder, name) != 0) {
            fail("can't extract %s", entry->path);
        }
        break;
    }
}

static void patchEntry(const Entry *entry, int sourceApp, int folder, const char *name)
{
    const char *sourceName = NULL;
    bool missing = false;
    int sourceFolder = parentFolder(sourceApp, entry->path, &sourceName, &missing);
    int input = sourceFolder >= 0 ? openRegularAt(sourceFolder, sourceName, O_RDONLY) : -1;
    if (sourceFolder >= 0) {
        close(sourceFolder);
    }
    size_t oldSize = 0;
    struct stat sourceStatus;
    uint8_t *old = input >= 0 && fstat(input, &sourceStatus) == 0 ? readDescriptor(input, &oldSize) : NULL;
    if (input >= 0) {
        close(input);
    }
    if (old == NULL) {
        fail("can't patch %s", entry->path);
    }
    uint8_t *patch = entryData(entry);
    size_t newSize = 0;
    uint8_t *result = applyPatch(old, oldSize, patch, (size_t)entry->dataSize, &newSize);
    free(old);
    free(patch);
    if (result == NULL || !writePatchedAt(folder, name, result, newSize, sourceStatus.st_mode)) {
        fail("can't patch %s", entry->path);
    }
    free(result);
}

static void apply(const char *source, const char *name)
{
    Entries entries;
    memset(&entries, 0, sizeof(entries));
    char expectedBefore[CC_SHA1_DIGEST_LENGTH * 2 + 1];
    char expectedAfter[CC_SHA1_DIGEST_LENGTH * 2 + 1];
    parseDelta(&entries, expectedBefore, expectedAfter);
    for (size_t index = 0; index < entries.count; index++) {
        if (!safeEntryPath(entries.items[index].path)) {
            fail("the delta has an unsafe entry path");
        }
    }
    char destination[MAXPATHLEN];
    if (snprintf(destination, sizeof(destination), "%s/%s", outputRoot, name) >= (int)sizeof(destination)) {
        fail("the paths are too long");
    }
    char hash[CC_SHA1_DIGEST_LENGTH * 2 + 1];
    if (!hashOfTree(source, hash)) {
        fail("can't hash the source app");
    }
    if (strcmp(hash, expectedBefore) != 0) {
        fail("source doesn't have the expected hash");
    }
    if (!copyTree(name)) {
        fail("can't copy the source app");
    }
    int sourceApp = openFolderAt(SourceDescriptor, name);
    int destinationApp = openFolderAt(OutputDescriptor, name);
    if (sourceApp < 0 || destinationApp < 0) {
        fail("can't open the apps");
    }
    for (size_t index = 0; index < entries.count; index++) {
        const Entry *entry = &entries.items[index];
        bool deleteOnly = entry->remove && !entry->extract && !entry->patch && !entry->hasPermissions;
        const char *leaf = NULL;
        bool missing = false;
        int folder = parentFolder(destinationApp, entry->path, &leaf, &missing);
        if (folder < 0) {
            if (deleteOnly) {
                continue;
            }
            fail("%s is under something that is not a folder", entry->path);
        }
        TELEGRAM_UPDATE_DELTA_BEFORE_WRITE(destination, entry->path);
        if (entry->remove && !removeAt(folder, leaf, 0)) {
            fail("can't remove %s", entry->path);
        }
        if (entry->patch) {
            patchEntry(entry, sourceApp, folder, leaf);
        } else if (entry->extract) {
            extractEntry(entry, folder, leaf);
        }
        if (entry->hasPermissions && !modifyPermissionsAt(folder, leaf, entry->permissions)) {
            fail("can't change the permissions of %s", entry->path);
        }
        close(folder);
    }
    close(sourceApp);
    close(destinationApp);
    if (!outputWithinLimits(true)) {
        removeAt(OutputDescriptor, name, 0);
        fail("the disk limit was exceeded or the output can't be measured");
    }
    if (!hashOfTree(destination, hash)) {
        fail("can't hash the patched app");
    }
    if (strcmp(hash, expectedAfter) != 0) {
        removeAt(OutputDescriptor, name, 0);
        fail("destination doesn't have the expected hash");
    }
}

int main(int argc, const char *argv[])
{
    if (argc != 4 || strcmp(argv[1], ApplyArgument) != 0) {
        fail("usage: TelegramUpdateDelta --apply <delta sha256> <app name>, with the delta on descriptor 3, the source folder on 4 and an empty output folder on 5");
    }
    if (!safeName(argv[3])) {
        fail("the app name is not a single safe name");
    }
    char sourceRoot[MAXPATHLEN];
    checkDescriptor(DeltaDescriptor, false, NULL);
    checkDescriptor(SourceDescriptor, true, sourceRoot);
    checkDescriptor(OutputDescriptor, true, outputRoot);
    if (fchdir(OutputDescriptor) != 0) {
        fail("can't enter the output folder");
    }
    limitResources();
    xmlInitParser();
    enterSandbox(sourceRoot);
    char source[MAXPATHLEN];
    struct stat status;
    if (snprintf(source, sizeof(source), "%s/%s", sourceRoot, argv[3]) >= (int)sizeof(source) || lstat(source, &status) != 0 || !S_ISDIR(status.st_mode)) {
        fail("the source app is missing");
    }
    if (!folderIsEmpty(outputRoot)) {
        fail("the output folder is not empty");
    }
    startWatchdog(source);
    readDelta(argv[2]);
    TELEGRAM_UPDATE_DELTA_AFTER_READ();
    apply(source, argv[3]);
    return 0;
}

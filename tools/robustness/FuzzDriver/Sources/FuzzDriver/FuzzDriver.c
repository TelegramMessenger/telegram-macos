#include "FuzzDriver.h"
#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

typedef struct { uint8_t *data; size_t size; } Entry;

static Entry *corpus;
static size_t corpusCount;
static size_t corpusCapacity;
static uint8_t *current;
static volatile size_t currentSize;
static size_t currentCapacity;
static char outputDirectory[1024] = "./findings";
static char prefix[64] = "crash";
static uint64_t state[2];
static uint64_t executions;
static size_t maximumLength = 1 << 20;
static int timeoutSeconds = 30;

static uint64_t next(void) {
    uint64_t s1 = state[0], s0 = state[1];
    state[0] = s0;
    s1 ^= s1 << 23;
    state[1] = s1 ^ s0 ^ (s1 >> 18) ^ (s0 >> 5);
    return state[1] + s0;
}

static size_t below(size_t n) { return n == 0 ? 0 : (size_t)(next() % n); }

static void dump(const char *reason) {
    char path[1400];
    unsigned long long hash = 1469598103934665603ULL;
    for (size_t i = 0; i < currentSize; i++) { hash ^= current[i]; hash *= 1099511628211ULL; }
    snprintf(path, sizeof path, "%s/%s-%s-%016llx.bin", outputDirectory, prefix, reason, hash);
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd >= 0) {
        size_t written = 0;
        while (written < currentSize) {
            ssize_t n = write(fd, current + written, currentSize - written);
            if (n <= 0) break;
            written += (size_t)n;
        }
        close(fd);
    }
    char message[1500];
    int length = snprintf(message, sizeof message, "\nFUZZ-FINDING %s after %llu executions: %s\n", reason, (unsigned long long)executions, path);
    write(2, message, (size_t)length);
}

static void onSignal(int number) {
    const char *reason = number == SIGALRM ? "timeout" : number == SIGSEGV ? "segv" : number == SIGBUS ? "bus" : number == SIGILL ? "ill" : number == SIGTRAP ? "trap" : number == SIGFPE ? "fpe" : "abort";
    dump(reason);
    _exit(77);
}

void __sanitizer_set_death_callback(void (*callback)(void)) __attribute__((weak));
static void onDeath(void) { dump("sanitizer"); }

static void install(int number) {
    struct sigaction current;
    if (sigaction(number, NULL, &current) == 0 && current.sa_handler == SIG_DFL) signal(number, onSignal);
}

static void installAll(void) {
    install(SIGSEGV); install(SIGBUS); install(SIGILL); install(SIGTRAP); install(SIGFPE); install(SIGABRT); signal(SIGALRM, onSignal);
}

static void add(const uint8_t *data, size_t size) {
    if (corpusCount == corpusCapacity) {
        corpusCapacity = corpusCapacity ? corpusCapacity * 2 : 64;
        corpus = realloc(corpus, corpusCapacity * sizeof(Entry));
    }
    uint8_t *copy = malloc(size ? size : 1);
    memcpy(copy, data, size);
    corpus[corpusCount].data = copy;
    corpus[corpusCount].size = size;
    corpusCount++;
}

static void load(const char *path) {
    struct stat info;
    if (stat(path, &info) != 0) return;
    if (S_ISDIR(info.st_mode)) {
        DIR *directory = opendir(path);
        if (!directory) return;
        struct dirent *entry;
        while ((entry = readdir(directory))) {
            if (entry->d_name[0] == '.') continue;
            char child[2048];
            snprintf(child, sizeof child, "%s/%s", path, entry->d_name);
            load(child);
        }
        closedir(directory);
        return;
    }
    if (info.st_size > (off_t)maximumLength) return;
    FILE *file = fopen(path, "rb");
    if (!file) return;
    uint8_t *buffer = malloc((size_t)info.st_size + 1);
    size_t count = fread(buffer, 1, (size_t)info.st_size, file);
    fclose(file);
    add(buffer, count);
    free(buffer);
}

static const uint64_t interesting[] = {0, 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, 63, 64, 127, 128, 255, 256, 511, 512, 1023, 1024, 4095, 4096, 8191, 8192, 16383, 16384, 32767, 32768, 65535, 65536, 0x7fffff, 0x1000000, 0x7fffffff, 0x80000000ULL, 0xffffffffULL, 0x100000000ULL, 0x7fffffffffffffffULL, 0x8000000000000000ULL, 0xffffffffffffffffULL, 0x7ff0000000000000ULL, 0x7ff8000000000000ULL, 0xfff0000000000000ULL, 0x3ff0000000000000ULL, 0x4090000000000000ULL, 0x41dfffffffc00000ULL, 0x43e0000000000000ULL};

static size_t mutateOnce(uint8_t *buffer, size_t size, size_t capacity) {
    size_t kind = below(11);
    switch (kind) {
    case 0:
        if (size) buffer[below(size)] ^= (uint8_t)(1u << below(8));
        break;
    case 1:
        if (size) buffer[below(size)] = (uint8_t)next();
        break;
    case 2:
        if (size > 1) size = 1 + below(size - 1);
        break;
    case 3:
        if (size && size < capacity) {
            size_t position = below(size + 1), count = 1 + below(16);
            if (size + count > capacity) count = capacity - size;
            memmove(buffer + position + count, buffer + position, size - position);
            for (size_t i = 0; i < count; i++) buffer[position + i] = (uint8_t)next();
            size += count;
        }
        break;
    case 4:
        if (size > 1) {
            size_t position = below(size), count = 1 + below(size - position < 16 ? size - position : 16);
            memmove(buffer + position, buffer + position + count, size - position - count);
            size -= count;
        }
        break;
    case 5:
    case 6:
    case 7: {
        size_t width = (size_t)1 << below(4);
        if (size >= width) {
            size_t position = below(size - width + 1);
            uint64_t value = interesting[below(sizeof interesting / sizeof *interesting)];
            if (below(2)) value += (uint64_t)((int64_t)below(5) - 2);
            if (below(2)) { for (size_t i = 0; i < width; i++) buffer[position + i] = (uint8_t)(value >> (8 * i)); }
            else { for (size_t i = 0; i < width; i++) buffer[position + width - 1 - i] = (uint8_t)(value >> (8 * i)); }
        }
        break;
    }
    case 8:
        if (size > 2) {
            size_t source = below(size), count = 1 + below(size - source < 64 ? size - source : 64), destination = below(size);
            if (destination + count > size) count = size - destination;
            memmove(buffer + destination, buffer + source, count);
        }
        break;
    case 9:
        if (corpusCount > 1 && size) {
            Entry *other = &corpus[below(corpusCount)];
            if (other->size) {
                size_t count = 1 + below(other->size < 256 ? other->size : 256), from = below(other->size - count + 1), to = below(size);
                if (to + count > capacity) count = capacity - to;
                memcpy(buffer + to, other->data + from, count);
                if (to + count > size) size = to + count;
            }
        }
        break;
    default:
        if (size < capacity) {
            size_t count = 1 + below(size < 1024 ? 1024 : size);
            if (size + count > capacity) count = capacity - size;
            for (size_t i = 0; i < count; i++) buffer[size + i] = (uint8_t)(below(2) ? 0xff : 0);
            size += count;
        }
        break;
    }
    return size;
}

int FuzzMain(int argc, char **argv, FuzzTarget target) {
    double seconds = 60;
    uint64_t seed = (uint64_t)time(NULL) ^ ((uint64_t)getpid() << 32);
    char directories[16][1024];
    int directoryCount = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--seconds") && i + 1 < argc) seconds = atof(argv[++i]);
        else if (!strcmp(argv[i], "--seed") && i + 1 < argc) seed = strtoull(argv[++i], NULL, 10);
        else if (!strcmp(argv[i], "--out") && i + 1 < argc) snprintf(outputDirectory, sizeof outputDirectory, "%s", argv[++i]);
        else if (!strcmp(argv[i], "--prefix") && i + 1 < argc) snprintf(prefix, sizeof prefix, "%s", argv[++i]);
        else if (!strcmp(argv[i], "--max-len") && i + 1 < argc) maximumLength = (size_t)atol(argv[++i]);
        else if (!strcmp(argv[i], "--timeout") && i + 1 < argc) timeoutSeconds = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--replay") && i + 1 < argc) {
            const char *path = argv[++i];
            FILE *file = fopen(path, "rb");
            if (!file) return 2;
            fseek(file, 0, SEEK_END);
            long length = ftell(file);
            fseek(file, 0, SEEK_SET);
            uint8_t *buffer = malloc((size_t)length + 1);
            size_t count = fread(buffer, 1, (size_t)length, file);
            fclose(file);
            current = buffer;
            currentSize = count;
            snprintf(outputDirectory, sizeof outputDirectory, "/tmp");
            installAll();
            if (__sanitizer_set_death_callback) __sanitizer_set_death_callback(onDeath);
            target(buffer, count);
            fprintf(stderr, "replay ok\n");
            return 0;
        }
        else if (directoryCount < 16) snprintf(directories[directoryCount++], 1024, "%s", argv[i]);
    }
    mkdir(outputDirectory, 0755);
    state[0] = seed ^ 0x9e3779b97f4a7c15ULL;
    state[1] = (seed << 1) | 1;
    for (int i = 0; i < 20; i++) next();
    for (int i = 0; i < directoryCount; i++) load(directories[i]);
    if (corpusCount == 0) { uint8_t zero[16] = {0}; add(zero, sizeof zero); }
    currentCapacity = maximumLength + 4096;
    current = malloc(currentCapacity);
    installAll();
    if (__sanitizer_set_death_callback) __sanitizer_set_death_callback(onDeath);
    fprintf(stderr, "fuzz: %zu seeds, seed %llu, %.0fs\n", corpusCount, (unsigned long long)seed, seconds);
    struct timespec start, now;
    clock_gettime(CLOCK_MONOTONIC, &start);
    for (size_t i = 0; i < corpusCount; i++) {
        Entry *entry = &corpus[i];
        memcpy(current, entry->data, entry->size);
        currentSize = entry->size;
        struct itimerval timer = {{0, 0}, {timeoutSeconds, 0}};
        setitimer(ITIMER_REAL, &timer, NULL);
        target(current, currentSize);
        executions++;
    }
    size_t initial = corpusCount;
    for (;;) {
        if ((executions & 63) == 0) {
            clock_gettime(CLOCK_MONOTONIC, &now);
            double elapsed = (double)(now.tv_sec - start.tv_sec) + (double)(now.tv_nsec - start.tv_nsec) / 1e9;
            if (elapsed >= seconds) break;
            if ((executions & 4095) == 0) fprintf(stderr, "fuzz: %llu executions, %.0fs\n", (unsigned long long)executions, elapsed);
        }
        Entry *entry = &corpus[below(initial)];
        size_t size = entry->size;
        if (size > maximumLength) size = maximumLength;
        memcpy(current, entry->data, size);
        size_t rounds = 1 + below(below(4) == 0 ? 8 : 3);
        for (size_t r = 0; r < rounds; r++) size = mutateOnce(current, size, maximumLength);
        currentSize = size;
        struct itimerval timer = {{0, 0}, {timeoutSeconds, 0}};
        setitimer(ITIMER_REAL, &timer, NULL);
        target(current, size);
        executions++;
    }
    clock_gettime(CLOCK_MONOTONIC, &now);
    fprintf(stderr, "fuzz-done: %llu executions\n", (unsigned long long)executions);
    return 0;
}

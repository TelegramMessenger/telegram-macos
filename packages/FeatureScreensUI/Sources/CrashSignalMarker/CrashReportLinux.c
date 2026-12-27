#if defined(__linux__)
#define _GNU_SOURCE
#include "CrashSignalMarker.h"
#include "CrashReportLinux.h"
#include "CrashStackLinux.h"
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <sys/eventfd.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

typedef char CrashCharacter;
typedef CrashRegisters CrashContext;
typedef pid_t CrashThread;
typedef int CrashReportFile;
typedef struct {
    unsigned char symbols[32];
    unsigned symbolsLength;
    uint64_t unwindTable, code, codeSize;
} CrashImageDetails;

#include "CrashReportText.h"

enum { stopMilliseconds = 100, programHeaderCapacity = 64 };
enum { notStopping, stopRequested, stopping, stopped };

static char reportPath[PATH_MAX];
static int reportRequested = -1, reportFinished = -1;
static pid_t reportProcess;
static volatile pid_t reportThread, stoppingThread;
static int threadState;
static CrashRegisters threadRegisters;
static volatile sig_atomic_t isReportLate, crashSignal;
static const siginfo_t *crashInformation;
static const mcontext_t *crashRegisters;

static pid_t currentThread(void) { return (pid_t)syscall(SYS_gettid); }

static long long milliseconds(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec * 1000LL + now.tv_nsec / 1000000;
}

static void pauseMicroseconds(long count) { nanosleep(&(struct timespec){ 0, count * 1000 }, NULL); }

static uint64_t readHexadecimal(const char **text) {
    uint64_t value = 0;
    for (;; ++*text) {
        char character = **text;
        if (character >= '0' && character <= '9') {
            value = value << 4 | (uint64_t)(character - '0');
        } else if (character >= 'a' && character <= 'f') {
            value = value << 4 | (uint64_t)(character - 'a' + 10);
        } else {
            return value;
        }
    }
}

static void readSymbolsIdentifier(CrashImage *image, uint64_t address, uint64_t size, uint64_t alignment) {
    Elf64_Nhdr note;
    alignment = alignment == 8 ? 8 : 4;
    for (uint64_t offset = 0; offset + sizeof(note) <= size && readCrashMemory(&note, address + offset, sizeof(note));) {
        uint64_t text = offset + sizeof(note) + (((uint64_t)note.n_namesz + 3) & ~3ULL);
        text = (text + alignment - 1) & ~(alignment - 1);
        char owner[4];
        if (note.n_type == NT_GNU_BUILD_ID && note.n_namesz == sizeof(owner) && readCrashMemory(owner, address + offset + sizeof(note), sizeof(owner)) && memcmp(owner, ELF_NOTE_GNU, sizeof(owner)) == 0) {
            unsigned length = note.n_descsz < sizeof(image->details.symbols) ? note.n_descsz : sizeof(image->details.symbols);
            if (readCrashMemory(image->details.symbols, address + text, length)) {
                image->details.symbolsLength = length;
                memcpy(image->identifier, image->details.symbols, length < sizeof(image->identifier) ? length : sizeof(image->identifier));
            }
            return;
        }
        offset = (text + note.n_descsz + alignment - 1) & ~(alignment - 1);
    }
}

static uint64_t readImage(CrashImage *image, uint64_t start) {
    static Elf64_Phdr headers[programHeaderCapacity];
    Elf64_Ehdr header;
    if (!readCrashMemory(&header, start, sizeof(header)) || memcmp(header.e_ident, ELFMAG, SELFMAG) != 0 || header.e_ident[EI_CLASS] != ELFCLASS64
        || header.e_phnum > programHeaderCapacity || !readCrashMemory(headers, start + header.e_phoff, header.e_phnum * sizeof(headers[0]))) {
        return 0;
    }
    const Elf64_Phdr *end = headers + header.e_phnum, *first = headers;
    while (first < end && first->p_type != PT_LOAD) {
        first++;
    }
    if (first == end) {
        return 0;
    }
    uint64_t shift = start - (first->p_vaddr - first->p_offset);
    image->base = start;
    for (const Elf64_Phdr *part = headers; part < end; part++) {
        uint64_t address = shift + part->p_vaddr;
        if (part->p_type == PT_LOAD) {
            uint64_t size = address + part->p_memsz - start;
            image->size = size > image->size ? size : image->size;
            if (part->p_flags & PF_X) {
                image->details.code = image->details.code == 0 ? address : image->details.code;
                image->details.codeSize = address + part->p_memsz - image->details.code;
            }
        } else if (part->p_type == PT_GNU_EH_FRAME) {
            image->details.unwindTable = address;
        } else if (part->p_type == PT_NOTE && image->details.symbolsLength == 0) {
            readSymbolsIdentifier(image, address, part->p_filesz, part->p_align);
        }
    }
    return image->details.code;
}

static int holdsCode(const CrashImage *image, unsigned long long address) { return address - image->details.code < image->details.codeSize; }

static void readImageName(CrashImage *image, const char *path) {
    const char *slash = strrchr(path, '/'), *name = slash != NULL ? slash + 1 : path, *deleted = strstr(name, " (deleted)");
    size_t length = deleted != NULL ? (size_t)(deleted - name) : strlen(name), limit = sizeof(image->name) - 1;
    appendCrashText(image->name, 0, length < limit ? length : limit, name);
}

static int isPartOf(const CrashImage *image, uint64_t start, const CrashImage *part) {
    return start - image->base < image->size && strcmp(image->name, part->name) == 0;
}

static void addMapping(const char *line) {
    static uint64_t code;
    static CrashImage found;
    uint64_t start = readHexadecimal(&line);
    line++;
    uint64_t end = readHexadecimal(&line);
    int isReadable = line[1] == 'r', isExecutable = line[3] == 'x';
    line += 6;
    uint64_t offset = readHexadecimal(&line);
    const char *path = strpbrk(line, "/[");
    if (imageCount < imageCapacity && path != NULL && isReadable && offset == 0) {
        memset(&found, 0, sizeof(found));
        readImageName(&found, path);
        if (!(code != 0 && isPartOf(&images[imageCount], start, &found)) && !(imageCount > 0 && isPartOf(&images[imageCount - 1], start, &found))) {
            code = readImage(&found, start);
            images[imageCount] = found;
        }
    }
    if (code != 0 && isExecutable && code >= start && code < end) {
        code = 0;
        imageCount++;
    }
}

static void collectImages(void) {
    static char text[PATH_MAX * 3];
    int file = open("/proc/self/maps", O_RDONLY | O_CLOEXEC);
    size_t length = 0;
    ssize_t count;
    while (file >= 0 && (count = read(file, text + length, sizeof(text) - length)) > 0) {
        size_t start = 0;
        length += (size_t)count;
        for (char *end; (end = memchr(text + start, '\n', length - start)) != NULL; start = (size_t)(end - text) + 1) {
            *end = 0;
            addMapping(text + start);
        }
        length -= start;
        memmove(text, text + start, length);
    }
    close(file);
}

static void addImageDetails(const CrashImage *image) {
    addText(",\"buildID\":\"");
    for (unsigned byte = 0; byte < image->details.symbolsLength; byte++) {
        addHexadecimal(image->details.symbols[byte], 2);
    }
    addText("\"");
}

static unsigned long long programCounter(const CrashRegisters *registers) {
    uint64_t address = registers->values[programCounterRegister];
    return findImage(address) < imageCount ? address : 0;
}

static int unwindFrame(CrashRegisters *registers, int isFirst) {
    size_t image = findImage(registers->values[programCounterRegister] - (registers->isExact ? 0 : 1));
    return unwindCrashFrame(registers, image < imageCount ? images[image].details.unwindTable : 0) && programCounter(registers) != 0;
}

static const char *readThreadFile(pid_t thread, const char *name) {
    static char text[8 << 10];
    char path[64];
    size_t length = appendCrashNumber(path, appendCrashText(path, 0, sizeof(path), "/proc/self/task/"), thread);
    path[appendCrashText(path, length, sizeof(path) - 1, name)] = 0;
    int file = open(path, O_RDONLY | O_CLOEXEC);
    ssize_t count = file < 0 ? 0 : read(file, text, sizeof(text) - 1);
    close(file);
    text[count > 0 ? count : 0] = 0;
    return text;
}

static size_t readThreadName(pid_t thread, const char **name) {
    static char text[32];
    size_t length = appendCrashText(text, 0, sizeof(text), readThreadFile(thread, "/comm"));
    *name = text;
    return length > 0 ? length - 1 : 0;
}

static void addCurrentTime(void) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    long days = now.tv_sec / 86400 + 719468, seconds = now.tv_sec % 86400;
    long era = days / 146097, dayOfEra = days % 146097, yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146096) / 365;
    long dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100), month = (5 * dayOfYear + 2) / 153;
    int day = (int)(dayOfYear - (153 * month + 2) / 5 + 1), calendarMonth = (int)(month < 10 ? month + 3 : month - 9);
    addTime((int)(yearOfEra + era * 400 + (calendarMonth <= 2)), calendarMonth, day, (int)(seconds / 3600), (int)(seconds / 60 % 60), (int)(seconds % 60), (int)(now.tv_nsec / 1000000));
}

static int writeReportText(int file) {
    size_t position = 0;
    ssize_t count = 0;
    lseek(file, 0, SEEK_SET);
    while (position < reportLength && ((count = write(file, reportText + position, reportLength - position)) > 0 || (count < 0 && errno == EINTR))) {
        position += count > 0 ? (size_t)count : 0;
    }
    return ftruncate(file, (off_t)position) == 0 && position == reportLength;
}

static void stopThisThread(int signalNumber, siginfo_t *info, void *context) {
    int savedErrno = errno, expected = stopRequested;
    pid_t thread = currentThread();
    if (stoppingThread == thread && __atomic_compare_exchange_n(&threadState, &expected, stopping, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {
        readCrashRegisters(&threadRegisters, &((const ucontext_t *)context)->uc_mcontext);
        __atomic_store_n(&threadState, stopped, __ATOMIC_SEQ_CST);
        for (int waits = 0; waits < otherThreadsMilliseconds && stoppingThread == thread && __atomic_load_n(&threadState, __ATOMIC_SEQ_CST) == stopped; waits++) {
            pauseMicroseconds(1000);
        }
    }
    errno = savedErrno;
}

static int isStoppable(pid_t thread) {
    const char *blocked = strstr(readThreadFile(thread, "/status"), "\nSigBlk:\t");
    if (blocked == NULL) {
        return 0;
    }
    blocked += 9;
    return (readHexadecimal(&blocked) >> (SIGPROF - 1) & 1) == 0;
}

static int stopThread(pid_t thread) {
    for (int tries = 0; !isStoppable(thread); tries++) {
        if (tries == 5) {
            return 0;
        }
        pauseMicroseconds(1000);
    }
    stoppingThread = thread;
    __atomic_store_n(&threadState, stopRequested, __ATOMIC_SEQ_CST);
    if (syscall(SYS_tgkill, reportProcess, thread, SIGPROF) == 0) {
        for (long long end = milliseconds() + stopMilliseconds; milliseconds() < end;) {
            if (__atomic_load_n(&threadState, __ATOMIC_SEQ_CST) == stopped) {
                return 1;
            }
            pauseMicroseconds(20);
        }
    }
    int expected = stopRequested;
    if (__atomic_compare_exchange_n(&threadState, &expected, notStopping, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {
        return 0;
    }
    while (__atomic_load_n(&threadState, __ATOMIC_SEQ_CST) != stopped) {
        pauseMicroseconds(20);
    }
    return 1;
}

static void addOtherThreads(void) {
    static char entries[32 << 10] __attribute__((aligned(8)));
    struct sigaction action = { .sa_sigaction = stopThisThread, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESTART };
    sigfillset(&action.sa_mask);
    sigaction(SIGPROF, &action, NULL);
    int folder = open("/proc/self/task", O_RDONLY | O_DIRECTORY | O_CLOEXEC), threads = 0;
    long long end = milliseconds() + otherThreadsMilliseconds;
    long length;
    while (folder >= 0 && (length = syscall(SYS_getdents64, folder, entries, sizeof(entries))) > 0) {
        const struct dirent64 { uint64_t node; int64_t next; unsigned short size; unsigned char type; char name[]; } *entry;
        for (long offset = 0; offset < length; offset += entry->size) {
            entry = (const void *)(entries + offset);
            pid_t thread = 0;
            for (const char *digit = entry->name; *digit >= '0' && *digit <= '9'; digit++) {
                thread = thread * 10 + (*digit - '0');
            }
            if (thread == 0 || (unsigned long)thread == request.thread || thread == reportThread) {
                continue;
            }
            if (isReportLate || milliseconds() > end || ++threads > threadCapacity || sizeof(reportText) - reportLength < threadTextLimit) {
                close(folder);
                return;
            }
            addText(",");
            addThread((unsigned long)thread, thread, &threadRegisters, stopThread(thread) ? otherThreadFrames : 0);
            __atomic_store_n(&threadState, notStopping, __ATOMIC_SEQ_CST);
        }
    }
    close(folder);
}

static void finishReport(void) { (void)!write(reportFinished, &(uint64_t){ 1 }, sizeof(uint64_t)); }

static void bindFunctions(void) {
    ucontext_t here;
    struct sigaction action;
    char name[16];
#if defined(__ANDROID__)
    memset(&here, 0, sizeof(here));
#else
    getcontext(&here);
#endif
    readCrashRegisters(&request.context, &here.uc_mcontext);
    collectImages();
    addCurrentTime();
    addThread(0, currentThread(), &request.context, 4);
    isStoppable(currentThread());
    writeReportText(-1);
    sigfillset(&action.sa_mask);
    sigaction(SIGPROF, NULL, &action);
    sigemptyset(&action.sa_mask);
    sigaddset(&action.sa_mask, SIGPROF);
    pthread_sigmask(SIG_BLOCK, &action.sa_mask, NULL);
    pthread_getname_np(pthread_self(), name, sizeof(name));
    poll(NULL, 0, 0);
    pauseMicroseconds(1);
    raise(0);
    signal(0, SIG_DFL);
    memset(images, 0, sizeof(images));
    memset(&request, 0, sizeof(request));
    imageCount = reportLength = 0;
}

static void *reportMain(void *argument) {
    uint64_t requests;
    bindFunctions();
    reportThread = currentThread();
    pthread_setname_np(pthread_self(), "crash-report");
    finishReport();
    while (read(reportRequested, &requests, sizeof(requests)) != sizeof(requests)) {
    }
    int file = open(reportPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (file >= 0) {
        writeReport(file, (pid_t)request.thread);
        close(file);
    }
    finishReport();
    return NULL;
}

static int waitForReportThread(void) {
    struct pollfd finished = { reportFinished, POLLIN, 0 };
    for (long long end = milliseconds() + reportMilliseconds, left; (left = end - milliseconds()) > 0;) {
        if (poll(&finished, 1, (int)left) > 0) {
            return 1;
        }
    }
    return 0;
}

static const char *signalName(int signalNumber) {
    switch (signalNumber) {
    case SIGABRT:
        return "SIGABRT";
    case SIGBUS:
        return "SIGBUS";
    case SIGFPE:
        return "SIGFPE";
    case SIGILL:
        return "SIGILL";
    case SIGSEGV:
        return "SIGSEGV";
    case SIGSYS:
        return "SIGSYS";
    default:
        return "SIGTRAP";
    }
}

static unsigned long long kindOfAccess(const mcontext_t *context) {
#if defined(__aarch64__)
    const struct _aarch64_ctx *part = (const void *)context->__reserved;
    while (part->magic != ESR_MAGIC && part->size != 0) {
        part = (const void *)((const char *)part + part->size);
    }
    uint64_t reason = part->magic == ESR_MAGIC ? ((const struct esr_context *)part)->esr : 0;
    return reason >> 27 == 0x10 ? 8 : reason >> 6 & 1;
#else
    return context->gregs[REG_ERR] & 1 << 4 ? 8 : (unsigned long long)context->gregs[REG_ERR] >> 1 & 1;
#endif
}

void beginCrashReport(int signalNumber, const siginfo_t *info, const void *context) {
    crashSignal = signalNumber;
    crashInformation = info;
    crashRegisters = &((const ucontext_t *)context)->uc_mcontext;
}

int writeCrashReport(const char *queue) {
    pid_t thread = currentThread();
    if (reportThread == 0 || reportThread == thread || reportProcess != getpid()) {
        return crashSignal;
    }
    int code = crashInformation->si_code;
    request.thread = (unsigned long)thread;
    request.code = (unsigned)code;
    request.informationCount = 0;
    if ((crashSignal == SIGSEGV || crashSignal == SIGBUS) && code > 0 && code < SI_KERNEL) {
        request.information[request.informationCount++] = kindOfAccess(crashRegisters);
        request.information[request.informationCount++] = (unsigned long long)crashInformation->si_addr;
    }
    readCrashRegisters(&request.context, crashRegisters);
    strcpy(request.signalName, signalName(crashSignal));
    request.queue[appendCrashText(request.queue, 0, sizeof(request.queue) - 1, queue)] = 0;
    (void)!write(reportRequested, &(uint64_t){ 1 }, sizeof(uint64_t));
    if (!waitForReportThread()) {
        isReportLate = 1;
    }
    return crashSignal;
}

void endFailedCrashReport(void) {
    if (crashSignal == 0 || reportThread != currentThread() || reportProcess != getpid()) {
        return;
    }
    __atomic_store_n(&threadState, notStopping, __ATOMIC_SEQ_CST);
    finishReport();
    while (1) {
        poll(NULL, 0, -1);
    }
}

int armCrashReport(const char * _Nonnull path, const char * _Nonnull beginning) {
    if (reportThread != 0) {
        return 1;
    }
    if (strlen(beginning) >= sizeof(reportBeginning) || strlen(path) >= sizeof(reportPath)) {
        return 0;
    }
    strcpy(reportBeginning, beginning);
    strcpy(reportPath, path);
    reportProcess = getpid();
    reportRequested = eventfd(0, EFD_CLOEXEC);
    reportFinished = eventfd(0, EFD_CLOEXEC);
    sigset_t blocked, previous;
    sigfillset(&blocked);
    for (const int *fault = (const int[]){ SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP, 0 }; *fault != 0; fault++) {
        sigdelset(&blocked, *fault);
    }
    pthread_t thread;
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, 256 << 10);
    pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    pthread_sigmask(SIG_SETMASK, &blocked, &previous);
    int isStarted = reportRequested >= 0 && reportFinished >= 0 && prepareCrashMemory() && pthread_create(&thread, &attributes, reportMain, NULL) == 0;
    pthread_sigmask(SIG_SETMASK, &previous, NULL);
    pthread_attr_destroy(&attributes);
    uint64_t starts;
    if (!isStarted) {
        close(reportRequested);
        close(reportFinished);
        return 0;
    }
    while (read(reportFinished, &starts, sizeof(starts)) != sizeof(starts)) {
    }
    return 1;
}
#endif

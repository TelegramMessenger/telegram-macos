#include <assert.h>
#include <fcntl.h>
#include <signal.h>
#include <pthread.h>
#include <dispatch/dispatch.h>
#include <stdlib.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include "MediaDecodeFFmpeg.h"
#include "MediaDecodeTransport.h"

static int read_input(void *context, int64_t offset, uint8_t *buffer, int count) {
    return (int)pread(*(int *)context, buffer, (size_t)count, offset);
}

static void *decode_fault(void *context) {
    void **arguments = context;
    uint32_t *marker = arguments[0];
    MDDecoder *decoder = arguments[1];
    sigset_t blocked;
    sigemptyset(&blocked);
    sigaddset(&blocked, SIGSEGV);
    assert(pthread_sigmask(SIG_BLOCK, &blocked, NULL) == 0);
    MDAtomicStore32(marker, 1);
    MDCrashEnter(marker);
    for (int index = 0; index < (getenv("MEDIA_FAULT_FIRST_FRAME") ? 1 : 4); index++) {
        MDDecodedFrame frame;
        assert(MDDecoderRead(decoder, &frame) == MDDecodeFrame);
        MDDecodedFrameRelease(&frame);
    }
    return NULL;
}

static void decode_dispatch_fault(void *context) {
    decode_fault(context);
    _exit(0);
}

int main(int argc, char **argv) {
    assert(argc == 3);
    uint32_t *board = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);
    assert(board != MAP_FAILED);
    pid_t pid = fork();
    assert(pid >= 0);
    if (pid == 0) {
        assert(MDCrashInstall());
        int healthy = open(argv[1], O_RDONLY);
        int poison = open(argv[2], O_RDONLY);
        assert(healthy >= 0 && poison >= 0);
        MDDecoder *peers[2] = { MDDecoderOpen(healthy, false, false), MDDecoderOpen(healthy, false, false) };
        assert(peers[0] && peers[1]);
        for (int index = 0; index < 2; index++) {
            MDAtomicStore32(&board[index], 1);
            void *previous = MDCrashEnter(&board[index]);
            MDDecodedFrame frame;
            assert(MDDecoderRead(peers[index], &frame) == MDDecodeFrame);
            MDDecodedFrameRelease(&frame);
            MDCrashLeave(previous);
        }
        struct stat info;
        assert(fstat(poison, &info) == 0);
        MDDecoder *bad = getenv("MEDIA_FAULT_THUMBNAIL") ? MDDecoderOpenThumbnailInput(&poison, info.st_size, read_input) : getenv("MEDIA_FAULT_CALLBACK") ? MDDecoderOpenInput(&poison, info.st_size, read_input, false, false) : MDDecoderOpen(poison, false, false);
        assert(bad);
        void *arguments[] = { &board[2], bad };
        if (getenv("MEDIA_FAULT_DISPATCH")) {
            dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), arguments, decode_dispatch_fault);
            dispatch_main();
        }
        pthread_t worker;
        assert(pthread_create(&worker, NULL, decode_fault, arguments) == 0);
        assert(pthread_join(worker, NULL) == 0);
        _exit(0);
    }
    int status = 0;
    assert(waitpid(pid, &status, 0) == pid);
    fprintf(stderr, "fault dispatch=%d status=%d exit=%d markers=%u,%u,%u\n", getenv("MEDIA_FAULT_DISPATCH") != NULL, status, WIFEXITED(status) ? WEXITSTATUS(status) : -1, MDAtomicLoad32(&board[0]), MDAtomicLoad32(&board[1]), MDAtomicLoad32(&board[2]));
    assert(WIFEXITED(status));
#if defined(MEDIA_DECODE_LAB_FAULTS)
    assert(WEXITSTATUS(status) == 128 + SIGSEGV);
    assert(MDAtomicLoad32(&board[2]) == 2);
#else
    assert(WEXITSTATUS(status) == 0);
    assert(MDAtomicLoad32(&board[2]) == 1);
#endif
    assert(MDAtomicLoad32(&board[0]) == 1 && MDAtomicLoad32(&board[1]) == 1);
    assert(munmap(board, 4096) == 0);
    puts("native decoder fault attribution and production exclusion passed");
    return 0;
}

#ifndef _WIN32
#include "SpeechNative.h"

#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <zlib.h>

bool telegram_speech_unpack(const char *source, const char *destination, size_t maximum_size) {
    int input_fd = open(source, O_RDONLY | O_CLOEXEC);
    if (input_fd < 0) {
        return false;
    }
    gzFile input = gzdopen(input_fd, "rb");
    if (input == NULL) {
        close(input_fd);
        return false;
    }
    int output_fd = open(destination, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
    if (output_fd < 0) {
        gzclose(input);
        return false;
    }
    FILE *output = fdopen(output_fd, "wb");
    if (output == NULL) {
        close(output_fd);
        gzclose(input);
        remove(destination);
        return false;
    }

    unsigned char buffer[65536];
    size_t total = 0;
    bool valid = true;
    int count;
    while ((count = gzread(input, buffer, sizeof(buffer))) > 0) {
        if ((size_t)count > maximum_size - total ||
            fwrite(buffer, 1, (size_t)count, output) != (size_t)count) {
            valid = false;
            break;
        }
        total += (size_t)count;
    }
    int read_status = gzclose(input);
    int write_status = fclose(output);
    valid = valid && count == 0 && read_status == Z_OK && write_status == 0 && total > 0;
    if (!valid) {
        remove(destination);
    }
    return valid;
}
#endif

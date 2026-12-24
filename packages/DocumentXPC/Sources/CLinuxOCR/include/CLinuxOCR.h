#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct LinuxOCR LinuxOCR;
typedef struct LinuxOCRJob LinuxOCRJob;
enum { LinuxOCRMaximumSide = 4096 };

typedef struct {
    int left, top, right, bottom;
    float confidence;
    const char *text;
} LinuxOCRLine;

LinuxOCR *linux_ocr_open(const char *directory, const char *languages);
void linux_ocr_close(LinuxOCR *reader);
LinuxOCRJob *linux_ocr_job(void);
void linux_ocr_cancel(LinuxOCRJob *job);
void linux_ocr_release(LinuxOCRJob *job);
bool linux_ocr_read(LinuxOCR *reader, LinuxOCRJob *job, const uint8_t *gray, size_t count, int width, int height);
bool linux_ocr_next(LinuxOCR *reader, LinuxOCRLine *line);
void linux_ocr_clear(LinuxOCR *reader);

#include "CLinuxOCR.h"
#include <dlfcn.h>
#include <stdatomic.h>
#include <stdlib.h>

typedef struct TessBaseAPI TessBaseAPI;
typedef struct TessResultIterator TessResultIterator;
typedef struct TessPageIterator TessPageIterator;
typedef struct ETEXT_DESC ETEXT_DESC;
typedef enum TessPageIteratorLevel { RIL_TEXTLINE = 2 } TessPageIteratorLevel;
typedef enum TessOcrEngineMode { OEM_LSTM_ONLY = 1 } TessOcrEngineMode;

struct LinuxOCR {
    void *library;
    TessBaseAPI *api;
    TessResultIterator *iterator;
    char *text;
    TessBaseAPI *(*TessBaseAPICreate)(void);
    int (*TessBaseAPIInit2)(TessBaseAPI *, const char *, const char *, TessOcrEngineMode);
    void (*TessBaseAPIDelete)(TessBaseAPI *);
    void (*TessBaseAPIClear)(TessBaseAPI *);
    void (*TessBaseAPISetImage)(TessBaseAPI *, const uint8_t *, int, int, int, int);
    void (*TessBaseAPISetSourceResolution)(TessBaseAPI *, int);
    int (*TessBaseAPIRecognize)(TessBaseAPI *, ETEXT_DESC *);
    TessResultIterator *(*TessBaseAPIGetIterator)(TessBaseAPI *);
    TessPageIterator *(*TessResultIteratorGetPageIterator)(TessResultIterator *);
    int (*TessPageIteratorBoundingBox)(const TessPageIterator *, TessPageIteratorLevel, int *, int *, int *, int *);
    float (*TessResultIteratorConfidence)(const TessResultIterator *, TessPageIteratorLevel);
    char *(*TessResultIteratorGetUTF8Text)(const TessResultIterator *, TessPageIteratorLevel);
    int (*TessResultIteratorNext)(TessResultIterator *, TessPageIteratorLevel);
    void (*TessResultIteratorDelete)(TessResultIterator *);
    void (*TessDeleteText)(const char *);
    ETEXT_DESC *(*TessMonitorCreate)(void);
    void (*TessMonitorDelete)(ETEXT_DESC *);
    void (*TessMonitorSetCancelThis)(ETEXT_DESC *, void *);
    void (*TessMonitorSetCancelFunc)(ETEXT_DESC *, bool (*)(void *, int));
};

struct LinuxOCRJob {
    atomic_bool cancelled;
};

LinuxOCR *linux_ocr_open(const char *directory, const char *languages) {
    if (setenv("OMP_THREAD_LIMIT", "1", 1) != 0) return NULL;
    LinuxOCR *reader = calloc(1, sizeof(*reader));
    if (!reader) return NULL;
    reader->library = dlopen("libtesseract.so.5", RTLD_NOW | RTLD_LOCAL);
    if (!reader->library) goto failed;
#define LOAD(name) if (!(reader->name = dlsym(reader->library, #name))) goto failed
    LOAD(TessBaseAPICreate);
    LOAD(TessBaseAPIInit2);
    LOAD(TessBaseAPIDelete);
    LOAD(TessBaseAPIClear);
    LOAD(TessBaseAPISetImage);
    LOAD(TessBaseAPISetSourceResolution);
    LOAD(TessBaseAPIRecognize);
    LOAD(TessBaseAPIGetIterator);
    LOAD(TessResultIteratorGetPageIterator);
    LOAD(TessPageIteratorBoundingBox);
    LOAD(TessResultIteratorConfidence);
    LOAD(TessResultIteratorGetUTF8Text);
    LOAD(TessResultIteratorNext);
    LOAD(TessResultIteratorDelete);
    LOAD(TessDeleteText);
    LOAD(TessMonitorCreate);
    LOAD(TessMonitorDelete);
    LOAD(TessMonitorSetCancelThis);
    LOAD(TessMonitorSetCancelFunc);
#undef LOAD
    reader->api = reader->TessBaseAPICreate();
    if (reader->api && reader->TessBaseAPIInit2(reader->api, directory, languages, OEM_LSTM_ONLY) == 0) return reader;
failed:
    linux_ocr_close(reader);
    return NULL;
}

void linux_ocr_close(LinuxOCR *reader) {
    if (reader->iterator || reader->text) linux_ocr_clear(reader);
    if (reader->api) reader->TessBaseAPIDelete(reader->api);
    if (reader->library) dlclose(reader->library);
    free(reader);
}

LinuxOCRJob *linux_ocr_job(void) {
    LinuxOCRJob *job = malloc(sizeof(*job));
    if (job) atomic_init(&job->cancelled, false);
    return job;
}

void linux_ocr_cancel(LinuxOCRJob *job) {
    atomic_store(&job->cancelled, true);
}

void linux_ocr_release(LinuxOCRJob *job) {
    free(job);
}

static bool cancelled(void *context, int words) {
    (void)words;
    return atomic_load(&((LinuxOCRJob *)context)->cancelled);
}

bool linux_ocr_read(LinuxOCR *reader, LinuxOCRJob *job, const uint8_t *gray, size_t count, int width, int height) {
    if (!gray || width <= 0 || height <= 0 || width > LinuxOCRMaximumSide || height > LinuxOCRMaximumSide ||
        count != (size_t)width * height || atomic_load(&job->cancelled)) return false;
    ETEXT_DESC *monitor = reader->TessMonitorCreate();
    if (!monitor) return false;
    reader->TessMonitorSetCancelThis(monitor, job);
    reader->TessMonitorSetCancelFunc(monitor, cancelled);
    reader->TessBaseAPISetImage(reader->api, gray, width, height, 1, width);
    reader->TessBaseAPISetSourceResolution(reader->api, 300);
    int result = reader->TessBaseAPIRecognize(reader->api, monitor);
    reader->TessMonitorDelete(monitor);
    if (result != 0 || atomic_load(&job->cancelled)) return false;
    reader->iterator = reader->TessBaseAPIGetIterator(reader->api);
    return true;
}

bool linux_ocr_next(LinuxOCR *reader, LinuxOCRLine *line) {
    if (!reader->iterator) return false;
    if (reader->text) reader->TessDeleteText(reader->text);
    reader->text = NULL;
    do {
        TessPageIterator *page = reader->TessResultIteratorGetPageIterator(reader->iterator);
        if (page && reader->TessPageIteratorBoundingBox(page, RIL_TEXTLINE, &line->left, &line->top, &line->right, &line->bottom)) {
            reader->text = reader->TessResultIteratorGetUTF8Text(reader->iterator, RIL_TEXTLINE);
            line->text = reader->text;
            line->confidence = reader->TessResultIteratorConfidence(reader->iterator, RIL_TEXTLINE);
        }
        if (!reader->TessResultIteratorNext(reader->iterator, RIL_TEXTLINE)) {
            reader->TessResultIteratorDelete(reader->iterator);
            reader->iterator = NULL;
        }
    } while (reader->iterator && !reader->text);
    return reader->text != NULL;
}

void linux_ocr_clear(LinuxOCR *reader) {
    if (reader->text) reader->TessDeleteText(reader->text);
    if (reader->iterator) reader->TessResultIteratorDelete(reader->iterator);
    reader->text = NULL;
    reader->iterator = NULL;
    reader->TessBaseAPIClear(reader->api);
}

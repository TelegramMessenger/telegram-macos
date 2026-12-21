#include "SpeechNative.h"

#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    const uint8_t *bytes;
    size_t count;
    void *mapping;
    int valid;
} telegram_speech_file;

static const uint8_t telegram_speech_empty_file[1] = {0};

static telegram_speech_file telegram_speech_file_open(const char *path) {
    telegram_speech_file file = {NULL, 0, NULL, 0};
    int descriptor = open(path, O_RDONLY | O_CLOEXEC);
    if (descriptor < 0) {
        return file;
    }
    struct stat status;
    if (fstat(descriptor, &status) != 0 || !S_ISREG(status.st_mode) || status.st_size < 0) {
        close(descriptor);
        return file;
    }
    size_t count = (size_t)status.st_size;
    file.bytes = telegram_speech_empty_file;
    if (count > 0) {
        void *mapping = mmap(NULL, count, PROT_READ, MAP_PRIVATE, descriptor, 0);
        if (mapping == MAP_FAILED) {
            close(descriptor);
            return file;
        }
        file.mapping = mapping;
        file.bytes = mapping;
    }
    close(descriptor);
    file.count = count;
    file.valid = 1;
    return file;
}

static void telegram_speech_file_close(telegram_speech_file *file) {
    if (file->mapping != NULL) {
        munmap(file->mapping, file->count);
    }
    file->mapping = NULL;
    file->bytes = NULL;
    file->count = 0;
}

tinyasr_models *telegram_speech_load_recognizer(const char *model_path, const char *vad_path) {
    telegram_speech_file model = telegram_speech_file_open(model_path);
    if (!model.valid) {
        return NULL;
    }
    telegram_speech_file vad = telegram_speech_file_open(vad_path);
    if (!vad.valid) {
        telegram_speech_file_close(&model);
        return NULL;
    }
    tinyasr_models *models = tinyasr_load(model.bytes, model.count, vad.bytes, vad.count, NULL, 0);
    telegram_speech_file_close(&vad);
    telegram_speech_file_close(&model);
    return models;
}

TinylidModel *telegram_speech_load_language_model(const char *path) {
    telegram_speech_file file = telegram_speech_file_open(path);
    if (!file.valid) {
        return NULL;
    }
    TinylidModel *model = tinylid_load(file.bytes, file.count);
    telegram_speech_file_close(&file);
    return model;
}

bool telegram_speech_validate_vad_file(const char *path) {
    telegram_speech_file file = telegram_speech_file_open(path);
    if (!file.valid) {
        return false;
    }
    bool valid = telegram_speech_validate_vad(file.bytes, file.count);
    telegram_speech_file_close(&file);
    return valid;
}

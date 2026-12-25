#include "SpeechNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <stdlib.h>
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

typedef struct {
    const uint8_t *bytes;
    size_t count;
    void *mapping;
    int valid;
} telegram_speech_file;

static const uint8_t telegram_speech_empty_file[1] = {0};

#ifdef _WIN32
static HANDLE telegram_speech_file_handle(const char *path) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    wchar_t *name = count > 0 ? calloc((size_t)count, sizeof(wchar_t)) : NULL;
    HANDLE handle = INVALID_HANDLE_VALUE;
    if (name != NULL && MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, name, count) == count) {
        handle = CreateFileW(name, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    }
    free(name);
    return handle;
}

static telegram_speech_file telegram_speech_file_open(const char *path) {
    telegram_speech_file file = {NULL, 0, NULL, 0};
    HANDLE handle = telegram_speech_file_handle(path);
    if (handle == INVALID_HANDLE_VALUE) {
        return file;
    }
    LARGE_INTEGER size;
    if (GetFileType(handle) != FILE_TYPE_DISK || !GetFileSizeEx(handle, &size) || size.QuadPart < 0 || (ULONGLONG)size.QuadPart > SIZE_MAX) {
        CloseHandle(handle);
        return file;
    }
    file.bytes = telegram_speech_empty_file;
    if (size.QuadPart > 0) {
        HANDLE section = CreateFileMappingW(handle, NULL, PAGE_READONLY, 0, 0, NULL);
        if (section != NULL) {
            file.mapping = MapViewOfFile(section, FILE_MAP_READ, 0, 0, (SIZE_T)size.QuadPart);
            CloseHandle(section);
        }
        if (file.mapping == NULL) {
            CloseHandle(handle);
            return file;
        }
        file.bytes = file.mapping;
    }
    CloseHandle(handle);
    file.count = (size_t)size.QuadPart;
    file.valid = 1;
    return file;
}
#else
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
#endif

static void telegram_speech_file_close(telegram_speech_file *file) {
    if (file->mapping != NULL) {
#ifdef _WIN32
        UnmapViewOfFile(file->mapping);
#else
        munmap(file->mapping, file->count);
#endif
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

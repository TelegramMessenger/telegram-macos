#ifndef TELEGRAM_SPEECH_NATIVE_H
#define TELEGRAM_SPEECH_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct tinyasr_models tinyasr_models;
typedef struct tinyasr_session tinyasr_session;
typedef struct tinyasr_file tinyasr_file;
typedef struct TinylidModel TinylidModel;

uint32_t tinyasr_version(void);
tinyasr_models *tinyasr_load(const uint8_t *, size_t, const uint8_t *, size_t, char *, size_t);
uint32_t tinyasr_lang_count(const tinyasr_models *);
const char *tinyasr_lang(const tinyasr_models *, uint32_t);
void tinyasr_free(tinyasr_models *);
void tinyasr_set_threads(tinyasr_models *, uint32_t);
tinyasr_session *tinyasr_session_new(const tinyasr_models *, const char *, const char *, double (*)(void), uint32_t);
const char *tinyasr_session_push(tinyasr_session *, const float *, size_t);
const char *tinyasr_session_finish(tinyasr_session *);
void tinyasr_session_free(tinyasr_session *);
tinyasr_file *tinyasr_file_new(const tinyasr_models *, const float *, size_t, const char *, uint32_t);
const char *tinyasr_file_next(tinyasr_file *);
float tinyasr_file_progress(const tinyasr_file *);
void tinyasr_file_free(tinyasr_file *);

TinylidModel *tinylid_load(const uint8_t *, size_t);
void tinylid_free(TinylidModel *);
uint32_t tinylid_num_languages(const TinylidModel *);
const char *tinylid_language(const TinylidModel *, uint32_t);
int32_t tinylid_predict(const TinylidModel *, const float *, size_t, uint32_t, int32_t, float *);

bool telegram_speech_validate_vad(const uint8_t *, size_t);
#ifndef _WIN32
bool telegram_speech_unpack(const char *source, const char *destination, size_t maximum_size);
#endif
tinyasr_models *telegram_speech_load_recognizer(const char *model_path, const char *vad_path);
TinylidModel *telegram_speech_load_language_model(const char *path);
bool telegram_speech_validate_vad_file(const char *path);

#endif

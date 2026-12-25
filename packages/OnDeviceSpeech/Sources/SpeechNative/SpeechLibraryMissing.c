#ifdef TELEGRAM_SPEECH_MISSING

#include "SpeechNative.h"

uint32_t tinyasr_version(void) { return 0; }
tinyasr_models *tinyasr_load(const uint8_t *model, size_t model_size, const uint8_t *vad, size_t vad_size, char *error, size_t error_size) { return NULL; }
uint32_t tinyasr_lang_count(const tinyasr_models *models) { return 0; }
const char *tinyasr_lang(const tinyasr_models *models, uint32_t index) { return NULL; }
void tinyasr_free(tinyasr_models *models) {}
void tinyasr_set_threads(tinyasr_models *models, uint32_t count) {}
tinyasr_session *tinyasr_session_new(const tinyasr_models *models, const char *languages, const char *start, double (*clock)(void), uint32_t beam) { return NULL; }
const char *tinyasr_session_push(tinyasr_session *session, const float *samples, size_t count) { return NULL; }
const char *tinyasr_session_finish(tinyasr_session *session) { return NULL; }
void tinyasr_session_free(tinyasr_session *session) {}
tinyasr_file *tinyasr_file_new(const tinyasr_models *models, const float *samples, size_t count, const char *languages, uint32_t beam) { return NULL; }
const char *tinyasr_file_next(tinyasr_file *file) { return NULL; }
float tinyasr_file_progress(const tinyasr_file *file) { return 0; }
void tinyasr_file_free(tinyasr_file *file) {}

TinylidModel *tinylid_load(const uint8_t *model, size_t size) { return NULL; }
void tinylid_free(TinylidModel *model) {}
uint32_t tinylid_num_languages(const TinylidModel *model) { return 0; }
const char *tinylid_language(const TinylidModel *model, uint32_t index) { return NULL; }
int32_t tinylid_predict(const TinylidModel *model, const float *samples, size_t count, uint32_t rate, int32_t limit, float *scores) { return -1; }

bool telegram_speech_validate_vad(const uint8_t *model, size_t size) { return false; }

#endif

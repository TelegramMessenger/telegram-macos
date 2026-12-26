#ifdef __ANDROID__
#include "call_engine.h"

void call_engine_set_wake(void (*_Nonnull wake)(CallEngineID)) {}
void call_engine_set_log(void (*_Nonnull log)(const char *_Nonnull)) {}
void call_engine_prepare_to_quit(void) {}
void call_engine_decode_here(void) {}
bool call_engine_next_decoder_message(CallEngineID decoder, CallEngineDecoderMessage *_Nonnull message) { return false; }
size_t call_engine_decoder_message_bytes(CallEngineID decoder, uint8_t *_Nonnull bytes, size_t capacity) { return 0; }
void call_engine_decoder_answer(CallEngineID decoder, const uint8_t *_Nonnull bytes, size_t count) {}
void call_engine_decoder_ended(CallEngineID decoder) {}
size_t call_engine_version_count(void) { return 0; }
const char *_Nonnull call_engine_version(size_t index) { return ""; }
CallEngineID call_engine_call(CallEngineOptions options) { return 0; }
void call_engine_set_text(CallEngineID call, CallEngineText text, const char *_Nonnull value) {}
bool call_engine_set_key(CallEngineID call, const uint8_t *_Nonnull bytes, size_t count) { return false; }
void call_engine_set_opus_weights(CallEngineID call, const uint8_t *_Nonnull bytes, size_t count) {}
void call_engine_add_server(CallEngineID call, CallEngineServer server, const char *_Nonnull host, const char *_Nonnull login, const char *_Nonnull password) {}
void call_engine_set_proxy(CallEngineID call, const char *_Nonnull host, uint16_t port, const char *_Nonnull login, const char *_Nonnull password) {}
bool call_engine_start(CallEngineID call, CallEngineID capturer) { return false; }
void call_engine_stop(CallEngineID call) {}
void call_engine_close(CallEngineID object) {}
bool call_engine_next_event(CallEngineID source, CallEngineEvent *_Nonnull event) { return false; }
size_t call_engine_event_bytes(CallEngineID call, uint8_t *_Nonnull bytes, size_t capacity) { return 0; }
size_t call_engine_event_voices(CallEngineID call, CallEngineVoice *_Nonnull voices, size_t capacity) { return 0; }
void call_engine_receive_signaling(CallEngineID call, const uint8_t *_Nonnull bytes, size_t count) {}
void call_engine_set_muted(CallEngineID call, bool isMuted) {}
void call_engine_set_capturer(CallEngineID call, CallEngineID capturer) {}
void call_engine_tap_audio(CallEngineID call, bool isEnabled) {}
CallEngineSamples call_engine_next_tapped(CallEngineID call, uint8_t *_Nonnull bytes, size_t capacity) { return (CallEngineSamples){0}; }
void call_engine_push_captured(CallEngineID call, const int16_t *_Nonnull samples, size_t count) {}
size_t call_engine_pull_played(CallEngineID call, int16_t *_Nonnull samples, size_t capacity) { return 0; }
int64_t call_engine_make_key(void) { return 0; }
size_t call_engine_public_key(int64_t key, uint8_t *_Nonnull bytes, size_t capacity) { return 0; }
CallEngineID call_engine_conference(int64_t key, int64_t user) { return 0; }
bool call_engine_conference_apply(CallEngineID conference, const uint8_t *_Nonnull block, size_t count, bool isBroadcast) { return false; }
size_t call_engine_conference_members(CallEngineID conference, CallEngineMember *_Nonnull members, size_t capacity) { return 0; }
size_t call_engine_conference_make(CallEngineID conference, CallEngineConferenceData kind, const uint8_t *_Nonnull block, size_t count) { return 0; }
size_t call_engine_conference_make_removal(CallEngineID conference, const int64_t *_Nonnull users, size_t count) { return 0; }
size_t call_engine_conference_encrypt(CallEngineID conference, int32_t channel, const uint8_t *_Nonnull message, size_t count, size_t plainPrefix) { return 0; }
size_t call_engine_conference_decrypt(CallEngineID conference, int64_t user, const uint8_t *_Nonnull message, size_t count) { return 0; }
size_t call_engine_copy_made(uint8_t *_Nonnull bytes, size_t capacity) { return 0; }
CallEngineID call_engine_group(CallEngineGroupOptions options) { return 0; }
void call_engine_group_set_connected(CallEngineID group, bool isConnected) {}
void call_engine_group_request_join(CallEngineID group) {}
void call_engine_group_join(CallEngineID group, const char *_Nonnull response) {}
void call_engine_group_identify(CallEngineID group, int64_t request, const CallEngineMember *_Nonnull members, size_t count) {}
void call_engine_group_remove(CallEngineID group, const uint32_t *_Nonnull sources, size_t count) {}
void call_engine_group_set_volume(CallEngineID group, uint32_t source, double volume) {}
void call_engine_group_set_noise_suppression(CallEngineID group, bool isEnabled) {}
void call_engine_group_add_channel(CallEngineID group, CallEngineChannel channel, const char *_Nonnull endpoint) {}
void call_engine_group_add_channel_sources(CallEngineID group, const char *_Nonnull semantics, const uint32_t *_Nonnull sources, size_t count) {}
void call_engine_group_request_channels(CallEngineID group) {}
double call_engine_broadcast_now(void) { return 0; }
void call_engine_broadcast_set_playing(CallEngineID group, bool isPlaying) {}
void call_engine_broadcast_add_voice(CallEngineID group, uint32_t source, size_t start, const uint8_t *_Nonnull samples, size_t byteCount) {}
void call_engine_broadcast_add_sound(CallEngineID group, int64_t timestamp) {}
void call_engine_broadcast_add_frame(CallEngineID group, int64_t microseconds, bool isKey, const uint8_t *_Nonnull bytes, size_t count) {}
void call_engine_broadcast_add_film(CallEngineID group, const char *_Nonnull endpoint, int64_t timestamp, CallEngineFilm film) {}
void call_engine_broadcast_play(CallEngineID group, int64_t timestamp, double time, int32_t offset) {}
CallEngineID call_engine_capturer(const char *_Nonnull device) { return 0; }
void call_engine_switch_camera(CallEngineID capturer, const char *_Nonnull device) {}
CallEngineID call_engine_video(CallEngineID source, const char *_Nonnull endpoint) { return 0; }
bool call_engine_next_frame(CallEngineID video, CallEngineFrameInfo *_Nonnull info) { return false; }
size_t call_engine_copy_plane(CallEngineID video, int32_t plane, uint8_t *_Nonnull bytes, size_t capacity) { return 0; }
#endif

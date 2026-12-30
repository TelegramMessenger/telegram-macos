#ifndef TELEGRAM_RUST_H
#define TELEGRAM_RUST_H

#ifdef __ANDROID__
#include <android/trace.h>
#endif
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define TELEGRAM_RUST_DONE 0u
#define TELEGRAM_RUST_REFUSED 1u

typedef struct { uint64_t id; size_t length; uint32_t state; } TelegramRustAnswer;

#define TELEGRAM_RUST_ANSWER(name) TelegramRustAnswer name(uint64_t id, const uint8_t *_Nonnull input, size_t count)
#define TELEGRAM_RUST_FILL(name) uint32_t name(uint64_t id, const uint8_t *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length)

bool loom_bridge_read(uint64_t id, uint8_t *_Nonnull buffer, size_t length);
bool loom_bridge_free(uint64_t id);

TELEGRAM_RUST_ANSWER(telegram_sound_queue_open);
TELEGRAM_RUST_FILL(telegram_sound_queue_step);

TELEGRAM_RUST_FILL(telegram_news_reader_plan);
uint32_t telegram_news_reader_evict(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_ANSWER(telegram_h264_configuration);
TELEGRAM_RUST_ANSWER(telegram_h264_sample);
TELEGRAM_RUST_FILL(telegram_file_suggested_name);
TELEGRAM_RUST_ANSWER(telegram_mime_load);
TELEGRAM_RUST_ANSWER(telegram_link_parts);
TELEGRAM_RUST_ANSWER(telegram_link_query);
TELEGRAM_RUST_ANSWER(telegram_mime_of_name);
TELEGRAM_RUST_ANSWER(telegram_mime_of_extension);
TELEGRAM_RUST_ANSWER(telegram_mime_icon_names);
TELEGRAM_RUST_ANSWER(telegram_mime_extension);
TELEGRAM_RUST_ANSWER(telegram_neural_cloud);
TELEGRAM_RUST_ANSWER(telegram_neural_frame);
TELEGRAM_RUST_ANSWER(telegram_neural_mask);
TELEGRAM_RUST_ANSWER(telegram_neural_homes);
TELEGRAM_RUST_ANSWER(telegram_neural_painter);
TELEGRAM_RUST_FILL(telegram_neural_change);
TELEGRAM_RUST_FILL(telegram_tiff_info);
TELEGRAM_RUST_ANSWER(telegram_tiff_open);
TELEGRAM_RUST_FILL(telegram_tiff_draw);
TELEGRAM_RUST_ANSWER(telegram_tiff_next);
TELEGRAM_RUST_FILL(telegram_tiff_reply);
TELEGRAM_RUST_ANSWER(telegram_tiff_pixels);
TELEGRAM_RUST_FILL(telegram_neural_sample);
TELEGRAM_RUST_FILL(telegram_neural_source);
TELEGRAM_RUST_FILL(telegram_neural_raster);
TELEGRAM_RUST_FILL(telegram_neural_mosaic);
TELEGRAM_RUST_FILL(telegram_neural_pixels);
TELEGRAM_RUST_ANSWER(telegram_movie_start);
TELEGRAM_RUST_ANSWER(telegram_movie_media);
TELEGRAM_RUST_ANSWER(telegram_movie_space);
TelegramRustAnswer telegram_movie_track(uint64_t id, const void *_Nonnull input, size_t count);
TelegramRustAnswer telegram_movie_header(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_movie_is_format(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);
uint32_t telegram_movie_add(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);

TELEGRAM_RUST_ANSWER(telegram_qr_open);
TELEGRAM_RUST_FILL(telegram_qr_add);
TELEGRAM_RUST_ANSWER(telegram_qr_codes);

TELEGRAM_RUST_ANSWER(telegram_update_feed_read);
TELEGRAM_RUST_ANSWER(telegram_encoding_page);
TELEGRAM_RUST_ANSWER(telegram_encoding_decode_page);
TELEGRAM_RUST_ANSWER(telegram_encoding_decode_charset);
TELEGRAM_RUST_FILL(telegram_encoding_charset_page);
TELEGRAM_RUST_FILL(telegram_plain_picture_header);
TELEGRAM_RUST_FILL(telegram_plain_picture_probe);
TELEGRAM_RUST_FILL(telegram_plain_picture_needed);
TELEGRAM_RUST_FILL(telegram_plain_picture_decode);

TELEGRAM_RUST_ANSWER(telegram_code_highlight_open);
TELEGRAM_RUST_ANSWER(telegram_code_highlight_tokenize);
TELEGRAM_RUST_ANSWER(telegram_code_highlight_languages);
TELEGRAM_RUST_FILL(telegram_code_highlight_request);
TELEGRAM_RUST_FILL(telegram_code_highlight_validate);
TELEGRAM_RUST_FILL(telegram_code_highlight_language);
TELEGRAM_RUST_ANSWER(telegram_sound_pages_open);
uint32_t telegram_sound_pages_add(uint64_t id, const uint8_t *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_ANSWER(telegram_sound_pages_next);
TELEGRAM_RUST_ANSWER(telegram_sound_packets);
uint32_t telegram_sound_stored_samples(uint64_t id, const uint8_t *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_ANSWER(telegram_sound_rate_open);
uint32_t telegram_sound_rate_room(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_sound_rate_convert(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_voice_pcm_samples(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_voice_pcm_bytes(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_sound_rate_finish(uint64_t id, const uint8_t *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_ANSWER(telegram_sound_levels_open);
uint32_t telegram_sound_levels_add(uint64_t id, const uint8_t *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_sound_levels_trim(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_story_waveform_add(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_ANSWER(telegram_sound_levels_peaks);
TELEGRAM_RUST_ANSWER(telegram_sound_levels_waveform);
TELEGRAM_RUST_ANSWER(telegram_sound_captions_open);
uint32_t telegram_sound_captions_convert(uint64_t id, const uint8_t *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

TELEGRAM_RUST_ANSWER(telegram_sound_speed_open);
TELEGRAM_RUST_FILL(telegram_sound_speed_reset);
uint32_t telegram_sound_speed_input_len(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_FILL(telegram_sound_speed_render);

TELEGRAM_RUST_ANSWER(telegram_images_file_header);
TELEGRAM_RUST_ANSWER(telegram_images_icns_elements);
TELEGRAM_RUST_FILL(telegram_images_icns_representation);
TELEGRAM_RUST_FILL(telegram_images_icns_pixels);
TELEGRAM_RUST_FILL(telegram_images_pdf_image_header);
TELEGRAM_RUST_ANSWER(telegram_images_pdf_stream_scan);
TELEGRAM_RUST_FILL(telegram_images_pdf_hides_filter);
TELEGRAM_RUST_ANSWER(telegram_images_pdf_budget_open);
TELEGRAM_RUST_FILL(telegram_images_pdf_budget_step);
TELEGRAM_RUST_FILL(telegram_images_heif_has_header);
TELEGRAM_RUST_ANSWER(telegram_images_heif_parse);
TELEGRAM_RUST_FILL(telegram_images_heif_bitstream);

TELEGRAM_RUST_ANSWER(telegram_models_read);
TELEGRAM_RUST_ANSWER(telegram_models_start);
TELEGRAM_RUST_ANSWER(telegram_models_step);

TELEGRAM_RUST_FILL(telegram_svg_preflight);
TELEGRAM_RUST_FILL(telegram_svg_playback_validate);
TELEGRAM_RUST_ANSWER(telegram_svg_prepare);
TELEGRAM_RUST_ANSWER(telegram_svg_monochrome_render);
TELEGRAM_RUST_ANSWER(telegram_svg_slots_layout);
TELEGRAM_RUST_ANSWER(telegram_svg_color_open);
TELEGRAM_RUST_FILL(telegram_svg_color_size);
TELEGRAM_RUST_ANSWER(telegram_svg_color_step);

TELEGRAM_RUST_ANSWER(telegram_webp_encode);
TELEGRAM_RUST_ANSWER(telegram_webp_alpha);
TELEGRAM_RUST_FILL(telegram_webp_levels);
#define TELEGRAM_RUST_RAW_ANSWER(name) TelegramRustAnswer name(uint64_t id, const void *_Nonnull input, size_t count)
#define TELEGRAM_RUST_RAW_FILL(name) uint32_t name(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length)
TELEGRAM_RUST_RAW_FILL(telegram_qr_mesh_background);

typedef struct { int64_t key; double x, y, scale, degrees; float opacity, light; uint32_t kind, set, index, group; } TelegramQrSprite;
typedef struct { double canvas_width, canvas_height, screen_width, screen_height, x, y, width, height; uint64_t pattern, files; } TelegramQrExport;
typedef struct { double x, y, width, height, scale, center_x, center_y; uint64_t count; } TelegramQrHead;
typedef union { TelegramQrHead head; TelegramQrSprite sprite; } TelegramQrEntry;

static const size_t TelegramQrEntrySize = sizeof(TelegramQrEntry);
static const size_t TelegramQrExportSize = sizeof(TelegramQrExport);

TELEGRAM_RUST_RAW_ANSWER(telegram_qr_page_open);
TELEGRAM_RUST_RAW_FILL(telegram_qr_page_frame);
uint32_t telegram_qr_page_pattern(uint64_t id, const uint64_t *_Nonnull input, size_t count, TelegramQrEntry *_Nonnull output, size_t length);
TELEGRAM_RUST_RAW_FILL(telegram_qr_card);
uint32_t telegram_qr_export(uint64_t id, const TelegramQrExport *_Nonnull input, size_t count, TelegramQrEntry *_Nonnull output, size_t length);
TELEGRAM_RUST_RAW_FILL(telegram_qr_color);
TELEGRAM_RUST_RAW_FILL(telegram_qr_palette);
TELEGRAM_RUST_RAW_FILL(telegram_qr_swatch);
TELEGRAM_RUST_RAW_FILL(telegram_story_histograms);
TELEGRAM_RUST_RAW_FILL(telegram_folder_badges);

TELEGRAM_RUST_ANSWER(telegram_picture_image);
TELEGRAM_RUST_ANSWER(telegram_picture_frame);
TELEGRAM_RUST_ANSWER(telegram_picture_cube);
TELEGRAM_RUST_RAW_ANSWER(telegram_picture_step);
TELEGRAM_RUST_ANSWER(telegram_picture_enhancer);

TELEGRAM_RUST_FILL(telegram_picture_averaged);
TELEGRAM_RUST_RAW_FILL(telegram_picture_extent);
TELEGRAM_RUST_RAW_FILL(telegram_picture_size);
TELEGRAM_RUST_RAW_FILL(telegram_picture_draw);
TELEGRAM_RUST_RAW_FILL(telegram_picture_standard_color);
TELEGRAM_RUST_FILL(telegram_picture_convert);
TELEGRAM_RUST_RAW_FILL(telegram_picture_color_sums);

TELEGRAM_RUST_RAW_ANSWER(telegram_image_blur_open);
TELEGRAM_RUST_RAW_FILL(telegram_image_blur_plan);
TELEGRAM_RUST_FILL(telegram_image_blur_apply);
TelegramRustAnswer telegram_chat_position_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_chat_position_apply(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_chat_position_handle(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_chat_position_take(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_chat_position_engine_query(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

TelegramRustAnswer telegram_chat_changes_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_chat_changes_classify(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_chat_changes_plan(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

TelegramRustAnswer telegram_photo_cut_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_photo_cut_info(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_photo_cut_equal(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_photo_cut_pixels(uint64_t id, const uint8_t *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);
uint32_t telegram_photo_cut_size(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_photo_cut_crop(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

TELEGRAM_RUST_ANSWER(telegram_document_text_rtf);
TELEGRAM_RUST_ANSWER(telegram_document_text_html);
TELEGRAM_RUST_ANSWER(telegram_document_text_inline);
TELEGRAM_RUST_FILL(telegram_document_text_inline_check);
TELEGRAM_RUST_ANSWER(telegram_document_text_markdown);
TELEGRAM_RUST_ANSWER(telegram_document_text_prepare);
TELEGRAM_RUST_ANSWER(telegram_document_text_html_blocks);
TELEGRAM_RUST_ANSWER(telegram_document_text_encode_link);
TELEGRAM_RUST_ANSWER(telegram_voice_transcription_open);
TELEGRAM_RUST_ANSWER(telegram_voice_transcription_mono);
TELEGRAM_RUST_ANSWER(telegram_voice_transcription_stereo);
TELEGRAM_RUST_ANSWER(telegram_voice_transcription_finish);
TELEGRAM_RUST_FILL(telegram_speech_waveform_from_bitstream);
TELEGRAM_RUST_FILL(telegram_speech_waveform_make_bitstream);
uint32_t telegram_speech_waveform_peaks(uint64_t id, const uint8_t *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_speech_sticker_layout(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_FILL(telegram_speech_sticker_outline);
uint32_t telegram_speech_vad_only(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_speech_is_speaking(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);

TELEGRAM_RUST_ANSWER(telegram_jpeg_encode);
TELEGRAM_RUST_FILL(telegram_jpeg_photo_fits);
TELEGRAM_RUST_ANSWER(telegram_jpeg_photo_start);
TELEGRAM_RUST_FILL(telegram_jpeg_photo_add);
TELEGRAM_RUST_ANSWER(telegram_jpeg_photo_finish);
TELEGRAM_RUST_ANSWER(telegram_jpeg_huffman);
TELEGRAM_RUST_ANSWER(telegram_jpeg_empty_scan);
TELEGRAM_RUST_ANSWER(telegram_jpeg_writer_open);
TELEGRAM_RUST_FILL(telegram_jpeg_writer_put);
TELEGRAM_RUST_ANSWER(telegram_jpeg_writer_take);

TELEGRAM_RUST_FILL(telegram_clipboard_bitmap_bytes);
TELEGRAM_RUST_ANSWER(telegram_clipboard_write_bitmap);
TELEGRAM_RUST_ANSWER(telegram_clipboard_read_unicode);
TELEGRAM_RUST_ANSWER(telegram_clipboard_read_ansi);
TELEGRAM_RUST_ANSWER(telegram_clipboard_write_html);
TELEGRAM_RUST_FILL(telegram_clipboard_html_range);
TELEGRAM_RUST_ANSWER(telegram_clipboard_write_files);
TELEGRAM_RUST_ANSWER(telegram_clipboard_read_files);
TELEGRAM_RUST_ANSWER(telegram_windows_capture_audio);
TELEGRAM_RUST_ANSWER(telegram_windows_capture_cameras);
TELEGRAM_RUST_ANSWER(telegram_windows_capture_sample_rate);
TELEGRAM_RUST_FILL(telegram_clipboard_probe_bitmap);
TELEGRAM_RUST_FILL(telegram_clipboard_decode_bitmap);
TelegramRustAnswer telegram_assistant_bubble_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_assistant_bubble_step(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_assistant_bubble_members(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_assistant_bubble_query(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

TELEGRAM_RUST_RAW_ANSWER(telegram_sticker_open);
TELEGRAM_RUST_ANSWER(telegram_sticker_prepare);

TELEGRAM_RUST_ANSWER(telegram_document_records_cards);
TELEGRAM_RUST_ANSWER(telegram_document_records_crop);
TELEGRAM_RUST_FILL(telegram_document_records_units);
TELEGRAM_RUST_FILL(telegram_document_records_safe_link);
TELEGRAM_RUST_FILL(telegram_document_records_plain_link);
TELEGRAM_RUST_ANSWER(telegram_markdown_article);
TelegramRustAnswer telegram_media_surface_budget_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_media_surface_budget_op(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_media_valid_planes(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);

TelegramRustAnswer telegram_media_mix_resample_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_media_mix_resample_write(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_media_mix_resample_finish(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_media_mix_resample_read(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TelegramRustAnswer telegram_media_mix_track_open(uint64_t id, const void *_Nonnull input, size_t count);
TelegramRustAnswer telegram_media_mix_buffer_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_media_mix_reset(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);
uint32_t telegram_media_mix_prepare(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);
uint32_t telegram_media_mix_add(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);
uint32_t telegram_media_mix_take(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TelegramRustAnswer telegram_media_mix_place_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_media_mix_place_run(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);

TELEGRAM_RUST_ANSWER(telegram_pdf_names_tables);
TELEGRAM_RUST_ANSWER(telegram_pdf_open);
TELEGRAM_RUST_ANSWER(telegram_pdf_step);

TELEGRAM_RUST_ANSWER(telegram_html_preview_plain_text);
TELEGRAM_RUST_FILL(telegram_html_preview_has_markup);
TelegramRustAnswer telegram_pixel_open(uint64_t id, const void *_Nonnull input, size_t count);
TELEGRAM_RUST_FILL(telegram_pixel_rows);
TELEGRAM_RUST_FILL(telegram_pixel_mirror);
TelegramRustAnswer telegram_particles_reaction_tracks(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_particles_reaction_sample(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TelegramRustAnswer telegram_particles_burst_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_particles_qr_pill(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_particles_burst_advance(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_particles_burst_read(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TelegramRustAnswer telegram_particles_confirm_open(uint64_t id, const void *_Nonnull input, size_t count);
uint32_t telegram_particles_confirm_advance(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_particles_confirm_sprites(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

TELEGRAM_RUST_ANSWER(telegram_rain_open);
uint32_t telegram_rain_draw(uint64_t id, const void *_Nonnull input, size_t count, uint8_t *_Nonnull output, size_t length);
TELEGRAM_RUST_FILL(telegram_lockdown_track);
TELEGRAM_RUST_RAW_ANSWER(telegram_lockdown_dust);
TELEGRAM_RUST_RAW_ANSWER(telegram_lockdown_grains);
uint32_t telegram_lockdown_grains_place(uint64_t id, const uint8_t *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_FILL(telegram_lockdown_grains_draw);


TELEGRAM_RUST_ANSWER(telegram_installed_fonts_open);
TELEGRAM_RUST_FILL(telegram_installed_fonts_named);
TELEGRAM_RUST_FILL(telegram_installed_fonts_emoji);
TELEGRAM_RUST_ANSWER(telegram_open_type_names);
TELEGRAM_RUST_ANSWER(telegram_open_type_font_create);
TELEGRAM_RUST_ANSWER(telegram_open_type_font_names);
TELEGRAM_RUST_ANSWER(telegram_open_type_font_coverage);
TELEGRAM_RUST_FILL(telegram_open_type_font_glyph);
TELEGRAM_RUST_FILL(telegram_open_type_font_advance);
TELEGRAM_RUST_FILL(telegram_open_type_font_shape);
TELEGRAM_RUST_ANSWER(telegram_open_type_formula_create);
TELEGRAM_RUST_FILL(telegram_open_type_formula_glyph_named);
TELEGRAM_RUST_ANSWER(telegram_open_type_formula_name);
TELEGRAM_RUST_FILL(telegram_open_type_formula_glyph_index);
TELEGRAM_RUST_FILL(telegram_open_type_formula_glyph_char);
TELEGRAM_RUST_FILL(telegram_open_type_formula_advance);
TELEGRAM_RUST_FILL(telegram_open_type_formula_metrics);
TELEGRAM_RUST_ANSWER(telegram_open_type_formula_outline);
TELEGRAM_RUST_ANSWER(telegram_open_type_outlines_create);
TELEGRAM_RUST_FILL(telegram_open_type_outlines_header);
TELEGRAM_RUST_FILL(telegram_open_type_outlines_glyph);
TELEGRAM_RUST_FILL(telegram_open_type_outlines_advance);
TELEGRAM_RUST_FILL(telegram_open_type_outlines_kerning);
TELEGRAM_RUST_ANSWER(telegram_open_type_outlines_outline);

TELEGRAM_RUST_ANSWER(telegram_rich_text_copy);
TelegramRustAnswer telegram_theme_filter_open(uint64_t id, const void *_Nonnull input, size_t count);
TELEGRAM_RUST_FILL(telegram_theme_filter_bgra);

TELEGRAM_RUST_ANSWER(telegram_qr_write_text);
TELEGRAM_RUST_ANSWER(telegram_qr_write_bytes);
TELEGRAM_RUST_FILL(telegram_zip_crc32);
TELEGRAM_RUST_ANSWER(telegram_inflate);
TELEGRAM_RUST_ANSWER(telegram_zip_store);
TELEGRAM_RUST_ANSWER(telegram_zip_directory);
TELEGRAM_RUST_FILL(telegram_zip_payload_range);
TELEGRAM_RUST_ANSWER(telegram_zip_writer_create);
TELEGRAM_RUST_FILL(telegram_zip_writer_begin);
TELEGRAM_RUST_FILL(telegram_zip_writer_write);
TELEGRAM_RUST_FILL(telegram_zip_writer_finish);

TELEGRAM_RUST_ANSWER(telegram_export_new_password);
TELEGRAM_RUST_ANSWER(telegram_export_staging_create);
TELEGRAM_RUST_ANSWER(telegram_export_staging_info);
TELEGRAM_RUST_FILL(telegram_export_staging_remove);
TELEGRAM_RUST_ANSWER(telegram_export_sweep);
TELEGRAM_RUST_ANSWER(telegram_export_write_file);
TELEGRAM_RUST_ANSWER(telegram_export_read_file);
TELEGRAM_RUST_ANSWER(telegram_export_session_start);
TELEGRAM_RUST_ANSWER(telegram_export_session_step);

TELEGRAM_RUST_ANSWER(telegram_text_paste);

TELEGRAM_RUST_ANSWER(telegram_draft_shortcuts);
TELEGRAM_RUST_ANSWER(telegram_draft_expand);
TELEGRAM_RUST_ANSWER(telegram_draft_fence);
TELEGRAM_RUST_ANSWER(telegram_build_screens);
TELEGRAM_RUST_ANSWER(telegram_compile_checkout);
TELEGRAM_RUST_ANSWER(telegram_source_diff_unified);
TELEGRAM_RUST_ANSWER(telegram_source_diff_edits);
TELEGRAM_RUST_FILL(telegram_plugin_update_source);
TELEGRAM_RUST_FILL(telegram_plugin_release_asset);

TELEGRAM_RUST_FILL(telegram_file_check);
TELEGRAM_RUST_FILL(telegram_host_name_to_ascii);
TELEGRAM_RUST_FILL(telegram_loom_app_id);
TELEGRAM_RUST_ANSWER(telegram_loom_app_manifest);
TELEGRAM_RUST_ANSWER(telegram_skin_folder_pack);
TELEGRAM_RUST_ANSWER(telegram_skin_folder_split);

TELEGRAM_RUST_ANSWER(telegram_lzw_expand);
TELEGRAM_RUST_ANSWER(telegram_lzw_open);
TELEGRAM_RUST_FILL(telegram_lzw_step);
TELEGRAM_RUST_ANSWER(telegram_lzw_take);
TELEGRAM_RUST_ANSWER(telegram_fax_open);
TELEGRAM_RUST_FILL(telegram_fax_step);
TELEGRAM_RUST_ANSWER(telegram_fax_take);
TELEGRAM_RUST_ANSWER(telegram_fax_skip_end);

TELEGRAM_RUST_ANSWER(telegram_draft_blocks);
TELEGRAM_RUST_RAW_ANSWER(telegram_call_open);
TELEGRAM_RUST_FILL(telegram_call_paint);
TELEGRAM_RUST_FILL(telegram_call_part_header);
TELEGRAM_RUST_FILL(telegram_call_film_validate);
TELEGRAM_RUST_FILL(telegram_call_sound_validate);
TELEGRAM_RUST_FILL(telegram_call_backdrop_frame);
TELEGRAM_RUST_FILL(telegram_call_backdrop_bitmap);

TELEGRAM_RUST_RAW_ANSWER(telegram_frame_open);
TELEGRAM_RUST_RAW_ANSWER(telegram_video_thumbnail_open);
TELEGRAM_RUST_ANSWER(telegram_video_thumbnail_make);
TELEGRAM_RUST_FILL(telegram_frame_bgra);

TELEGRAM_RUST_ANSWER(telegram_mini_app_parse);
TELEGRAM_RUST_ANSWER(telegram_mini_app_call);

TELEGRAM_RUST_ANSWER(telegram_message_search_words);
TELEGRAM_RUST_ANSWER(telegram_message_search_analytics);
TELEGRAM_RUST_ANSWER(telegram_message_search_rank);
TELEGRAM_RUST_ANSWER(telegram_message_search_thread);
uint32_t telegram_message_mentions(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_message_timecodes(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

uint32_t telegram_text_preview_pieces(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_text_runs(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_message_entity_order(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_quote_paragraphs(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_link_overlay(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_separate_block_entities(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_bold_mark_plan(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_caption_bold_plan(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_caption_segments(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_ANSWER(telegram_emoji_glyphs_sequences);
TELEGRAM_RUST_ANSWER(telegram_emoji_panel);
TELEGRAM_RUST_RAW_FILL(telegram_canvas_strokes_arrow_head);
TELEGRAM_RUST_RAW_FILL(telegram_canvas_strokes_marker_stamps);
TELEGRAM_RUST_RAW_ANSWER(telegram_model_wireframe_build);
TELEGRAM_RUST_RAW_FILL(telegram_model_wireframe_meta);
TELEGRAM_RUST_RAW_FILL(telegram_model_wireframe_part);
uint32_t telegram_profile_text_pieces(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_shared_links_ranges(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_studio_rank_scores(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_compact_stream_prefix(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_text_emoji_ranges(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_widget_menu_ascii_titles(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_FILL(telegram_widget_payload_header);
uint32_t telegram_caption_offsets(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_mention_prepared_order(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_FILL(telegram_agent_markup_encode);
TELEGRAM_RUST_FILL(telegram_agent_markup_decode);
TELEGRAM_RUST_RAW_ANSWER(telegram_quote_slices);
TELEGRAM_RUST_ANSWER(telegram_selection_copy);
TELEGRAM_RUST_ANSWER(telegram_message_preview_cut);

TELEGRAM_RUST_RAW_ANSWER(telegram_video_trim_layout);
TELEGRAM_RUST_RAW_ANSWER(telegram_video_trim_frame_path);
TELEGRAM_RUST_RAW_FILL(telegram_video_trim_step);
TELEGRAM_RUST_RAW_FILL(telegram_video_trim_query);

TELEGRAM_RUST_ANSWER(telegram_duck_wire_framer_open);
TELEGRAM_RUST_ANSWER(telegram_duck_wire_framer_drain);
TELEGRAM_RUST_FILL(telegram_duck_wire_encode);
TELEGRAM_RUST_FILL(telegram_duck_wire_decode);
TELEGRAM_RUST_FILL(telegram_duck_wire_framer_feed);

TELEGRAM_RUST_FILL(telegram_png_dimensions);
TELEGRAM_RUST_ANSWER(telegram_png_pixels);
TELEGRAM_RUST_FILL(telegram_ico_frame_count);
TELEGRAM_RUST_ANSWER(telegram_ico_preview);
TELEGRAM_RUST_ANSWER(telegram_png_encode);
TELEGRAM_RUST_ANSWER(telegram_deflate);

TELEGRAM_RUST_ANSWER(telegram_subject_cutout_open);
TELEGRAM_RUST_ANSWER(telegram_subject_cutout_read);
TELEGRAM_RUST_ANSWER(telegram_subject_cutout_cut);
TELEGRAM_RUST_FILL(telegram_subject_cutout_cancel);

TELEGRAM_RUST_RAW_ANSWER(telegram_news_avatars_open);
TELEGRAM_RUST_RAW_FILL(telegram_news_avatars_rebuild);
TELEGRAM_RUST_RAW_FILL(telegram_news_avatars_scroll);
TELEGRAM_RUST_RAW_FILL(telegram_news_avatars_suspend);
TELEGRAM_RUST_RAW_FILL(telegram_news_changes);
TELEGRAM_RUST_RAW_ANSWER(telegram_text_reveal_open);
TELEGRAM_RUST_RAW_ANSWER(telegram_reveal_plan);
TELEGRAM_RUST_ANSWER(telegram_chart_columns_read);
TELEGRAM_RUST_FILL(telegram_gift_background_render);
TELEGRAM_RUST_ANSWER(telegram_formula_font);
TELEGRAM_RUST_ANSWER(telegram_formula_draw);
TELEGRAM_RUST_FILL(telegram_formula_raster);
TELEGRAM_RUST_ANSWER(telegram_clipboard_links);
TELEGRAM_RUST_ANSWER(telegram_clipboard_latin1);
TELEGRAM_RUST_ANSWER(telegram_clipboard_utf16);
TELEGRAM_RUST_ANSWER(telegram_design_review);
TELEGRAM_RUST_ANSWER(telegram_screen_examples_scan);
TELEGRAM_RUST_ANSWER(telegram_screen_examples_index_new);
TELEGRAM_RUST_ANSWER(telegram_screen_examples_index_screens);
TELEGRAM_RUST_ANSWER(telegram_screen_examples_index_keys);
TELEGRAM_RUST_ANSWER(telegram_screen_examples_index_search);
TELEGRAM_RUST_ANSWER(telegram_export_text_escape);
TELEGRAM_RUST_ANSWER(telegram_export_text_style);
TELEGRAM_RUST_ANSWER(telegram_export_text_script);
TELEGRAM_RUST_ANSWER(telegram_export_text_page);
TELEGRAM_RUST_ANSWER(telegram_export_text_name);
TELEGRAM_RUST_ANSWER(telegram_export_text_json_open);
TELEGRAM_RUST_ANSWER(telegram_export_text_json_step);
TELEGRAM_RUST_ANSWER(telegram_export_text_chat);
TELEGRAM_RUST_ANSWER(telegram_update_delta_open);
TELEGRAM_RUST_ANSWER(telegram_update_delta_expand_bzip2);
TELEGRAM_RUST_ANSWER(telegram_update_delta_patch_open);
TELEGRAM_RUST_ANSWER(telegram_update_delta_patch_start);
TELEGRAM_RUST_ANSWER(telegram_update_delta_patch_part);

TELEGRAM_RUST_RAW_ANSWER(telegram_video_captions_pcm_open);
TELEGRAM_RUST_ANSWER(telegram_video_captions_phrases);
TELEGRAM_RUST_RAW_FILL(telegram_video_captions_window);
TELEGRAM_RUST_RAW_FILL(telegram_video_captions_pcm_mix);
TELEGRAM_RUST_RAW_FILL(telegram_video_captions_chunks);
TELEGRAM_RUST_RAW_FILL(telegram_video_captions_cut);
TELEGRAM_RUST_RAW_FILL(telegram_video_captions_kept);

TELEGRAM_RUST_ANSWER(telegram_screen_updates_signed_content);
TELEGRAM_RUST_ANSWER(telegram_screen_updates_index_parse);
TELEGRAM_RUST_ANSWER(telegram_screen_updates_manifest_parse);
TELEGRAM_RUST_ANSWER(telegram_screen_updates_sources_manifest_parse);
TELEGRAM_RUST_ANSWER(telegram_screen_updates_archive_names);
TELEGRAM_RUST_ANSWER(telegram_screen_updates_archive_files);
TELEGRAM_RUST_FILL(telegram_screen_updates_check_name);
TELEGRAM_RUST_ANSWER(telegram_message_preview);
uint32_t telegram_message_preview_conceal(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_message_preview_coalesced(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

TELEGRAM_RUST_ANSWER(telegram_draft_format);
TELEGRAM_RUST_RAW_FILL(telegram_draft_refresh);
TELEGRAM_RUST_ANSWER(telegram_message_parts_split);
TELEGRAM_RUST_RAW_FILL(telegram_draft_marks_normalize);
TELEGRAM_RUST_RAW_FILL(telegram_draft_typing_in_code);
TELEGRAM_RUST_RAW_ANSWER(telegram_page_table_place);
TELEGRAM_RUST_RAW_FILL(telegram_page_table_cells);
TELEGRAM_RUST_RAW_FILL(telegram_page_table_column_widths);
TELEGRAM_RUST_RAW_FILL(telegram_page_table_layout);

TELEGRAM_RUST_RAW_FILL(telegram_language_code_hash);
TELEGRAM_RUST_FILL(telegram_plural_form);
TELEGRAM_RUST_FILL(telegram_currency_digits);
TELEGRAM_RUST_FILL(telegram_currency_price);
TELEGRAM_RUST_FILL(telegram_currency_short_price);

TELEGRAM_RUST_FILL(telegram_frost_mask);

TELEGRAM_RUST_RAW_FILL(telegram_album_grid);

TELEGRAM_RUST_RAW_ANSWER(telegram_music_features_open);
TELEGRAM_RUST_RAW_ANSWER(telegram_music_features_append_f32);
TELEGRAM_RUST_RAW_ANSWER(telegram_music_features_append_i16);
TELEGRAM_RUST_RAW_FILL(telegram_music_features_reset);
TELEGRAM_RUST_RAW_FILL(telegram_music_features_status);
TELEGRAM_RUST_RAW_ANSWER(telegram_music_beats_open);
TELEGRAM_RUST_RAW_FILL(telegram_music_beats_reset);
TELEGRAM_RUST_RAW_FILL(telegram_music_beats_tempo);
TELEGRAM_RUST_RAW_FILL(telegram_music_beats_append);
TELEGRAM_RUST_RAW_FILL(telegram_music_beats_sample);

TELEGRAM_RUST_RAW_FILL(telegram_passcode_strength);
TELEGRAM_RUST_FILL(telegram_password_key_argon2id);
TELEGRAM_RUST_ANSWER(telegram_signature_open);
TELEGRAM_RUST_FILL(telegram_signature_update);
TELEGRAM_RUST_FILL(telegram_signature_check);
TELEGRAM_RUST_FILL(telegram_hmac_sha512);
TELEGRAM_RUST_FILL(telegram_digests_compute);

TELEGRAM_RUST_ANSWER(telegram_animation_catalog_read);

TELEGRAM_RUST_RAW_FILL(telegram_rich_reveal_simulate);

TELEGRAM_RUST_RAW_FILL(telegram_theme_design_plan);
TELEGRAM_RUST_ANSWER(telegram_theme_design_text);
TELEGRAM_RUST_ANSWER(telegram_palette_file_read);
TELEGRAM_RUST_FILL(telegram_palette_file_color);
TELEGRAM_RUST_ANSWER(telegram_palette_file_patched);
TELEGRAM_RUST_RAW_FILL(telegram_rich_rows_column_widths);
TELEGRAM_RUST_RAW_FILL(telegram_rich_rows_justified_buttons);
TELEGRAM_RUST_RAW_FILL(telegram_rich_rows_hugging_buttons);
TELEGRAM_RUST_RAW_FILL(telegram_rich_rows_spacing);
TELEGRAM_RUST_ANSWER(telegram_sticker_outline_trace);
TELEGRAM_RUST_RAW_ANSWER(telegram_story_reveal_open);
TELEGRAM_RUST_RAW_FILL(telegram_story_reveal_step);
TELEGRAM_RUST_FILL(telegram_script_arguments_check);
TELEGRAM_RUST_ANSWER(telegram_script_arguments_without_hidden);
TELEGRAM_RUST_FILL(telegram_script_arguments_parse);
TELEGRAM_RUST_FILL(telegram_studio_snapshot_decode);
TELEGRAM_RUST_FILL(telegram_studio_snapshot_allowed_path);
TELEGRAM_RUST_ANSWER(telegram_speech_routing_open);
TELEGRAM_RUST_ANSWER(telegram_speech_routing_codes);
TELEGRAM_RUST_ANSWER(telegram_speech_routing_verdict);
TELEGRAM_RUST_FILL(telegram_speech_routing_route);
TELEGRAM_RUST_FILL(telegram_speech_routing_policy);
TELEGRAM_RUST_RAW_FILL(telegram_poll_rules_nice_percent);
TELEGRAM_RUST_FILL(telegram_poll_rules_plan);
TELEGRAM_RUST_FILL(telegram_proxy_rules_check);
TELEGRAM_RUST_ANSWER(telegram_proxy_rules_endpoint);
TELEGRAM_RUST_RAW_FILL(telegram_localized_format);
TELEGRAM_RUST_ANSWER(telegram_notification_call);
TELEGRAM_RUST_ANSWER(telegram_notification_store_open);
TELEGRAM_RUST_ANSWER(telegram_notification_store_copy);
TELEGRAM_RUST_ANSWER(telegram_notification_store_step);
TELEGRAM_RUST_ANSWER(telegram_images_heif_canvas_open);
TELEGRAM_RUST_ANSWER(telegram_images_heif_canvas_draw);
TELEGRAM_RUST_ANSWER(telegram_images_heif_canvas_pixels);
TELEGRAM_RUST_RAW_FILL(telegram_drop_target_landing);

TELEGRAM_RUST_ANSWER(telegram_notification_call);
TELEGRAM_RUST_ANSWER(telegram_notification_store_open);
TELEGRAM_RUST_ANSWER(telegram_notification_store_copy);
TELEGRAM_RUST_ANSWER(telegram_notification_store_step);

TELEGRAM_RUST_ANSWER(telegram_language_codes);
TELEGRAM_RUST_ANSWER(telegram_sticker_key_paths);
TELEGRAM_RUST_ANSWER(telegram_frame_source_open);
TELEGRAM_RUST_ANSWER(telegram_frame_source_step);
TELEGRAM_RUST_ANSWER(telegram_render_policy_open);
TELEGRAM_RUST_ANSWER(telegram_render_policy_step);
TELEGRAM_RUST_FILL(telegram_frame_source_kind);
TELEGRAM_RUST_FILL(telegram_frame_source_mirror);
TELEGRAM_RUST_FILL(telegram_frame_source_cache_read);
TELEGRAM_RUST_FILL(telegram_frame_source_cache_store);
TelegramRustAnswer telegram_language_sentences(uint64_t id, const char *_Nonnull input, size_t count);
uint32_t telegram_storage_rows_order(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
TELEGRAM_RUST_ANSWER(telegram_wav_pcm_decode);
TELEGRAM_RUST_FILL(telegram_wav_pcm_copy);
uint32_t telegram_plugin_composer_choice(uint64_t id, const void *_Nonnull input, size_t count, void *_Nonnull output, size_t length);
uint32_t telegram_language_hypotheses(uint64_t id, const char *_Nonnull input, size_t count, void *_Nonnull output, size_t length);

typedef struct {
    uint64_t value;
    uint32_t key_offset;
    uint32_t key_length;
    uint32_t value_length;
    uint32_t kind;
} TelegramImageWireProperty;

typedef struct {
    int64_t width;
    int64_t height;
    int64_t count;
    int64_t orientation;
    int64_t pixel_width;
    int64_t pixel_height;
    int64_t row_bytes;
    uint64_t type_offset;
    uint64_t type_length;
    uint64_t color_space_offset;
    uint64_t color_space_length;
    int64_t named_color_space;
    int64_t source_bits_per_component;
    uint64_t property_node_count;
    uint64_t property_handle;
    uint8_t opaque;
    uint8_t has_type;
    uint8_t has_color_space;
    uint8_t has_named_color_space;
    uint8_t has_source_bits_per_component;
    uint8_t reserved[3];
} TelegramImageWireReplyHeader;

typedef struct {
    TelegramImageWireReplyHeader header;
    TelegramImageWireProperty inline_nodes[16];
} TelegramImageWireReplyPacket;

TELEGRAM_RUST_RAW_FILL(telegram_image_wire_decode_reply);
TELEGRAM_RUST_RAW_FILL(telegram_image_wire_take_reply_properties);

typedef struct {
    uint64_t range_start;
    uint64_t range_end;
    uint64_t query_start;
    uint64_t query_end;
    uint8_t kinds;
    uint8_t has_result;
    uint8_t has_query;
    uint8_t needs_single_emoji;
    uint8_t reserved[4];
} TelegramInputContextResult;

TELEGRAM_RUST_RAW_FILL(telegram_input_context_query);
TELEGRAM_RUST_FILL(telegram_input_context_has_non_letter);

typedef struct { double v[6]; } TelegramMorphValues;
typedef struct { TelegramMorphValues from, to, velocity; double duration, t; } TelegramMorphSample;
typedef struct { double omega, damping, a, b, c; } TelegramMorphSpringInput;
typedef struct { double x, v; } TelegramMorphSpringState;

TELEGRAM_RUST_RAW_FILL(telegram_morph_plan);

typedef struct { double duration, start, end, cover; } TelegramAvatarTrim;
typedef struct { int64_t start, end, thumbnail; double key_frame; } TelegramAvatarRange;
typedef struct { double width, height, m11, m12, m21, m22, tx, ty; } TelegramAvatarGeometry;
typedef struct { TelegramAvatarGeometry video; double x, y, width, height, view_width, view_height; } TelegramAvatarCrop;
typedef struct { int64_t start, end, fps; } TelegramAvatarFrames;
typedef struct { int64_t source, ticks, timescale; double progress; } TelegramAvatarFrame;

TELEGRAM_RUST_RAW_FILL(telegram_avatar_video_range);
TELEGRAM_RUST_RAW_FILL(telegram_avatar_video_geometry);
TELEGRAM_RUST_RAW_FILL(telegram_avatar_video_crop);
TELEGRAM_RUST_RAW_FILL(telegram_avatar_video_frame);

typedef struct {
    uint64_t maximum_requests, maximum_bytes, maximum_failed_starts, maximum_losses_per_minute;
    uint64_t user_requests_ahead_of_background, refuses_paused_requests;
    double request_lifetime, startup_time, cancellation_grace, relaunch_delay, maximum_relaunch_delay, failed_start_delay, idle_time;
    uint64_t concurrency, waiting, maximum_message_bytes;
} TelegramIsolatedLimits;
typedef struct {
    uint64_t step, id, generation;
    double now, timeout, time_limit;
    uint64_t bytes, maximum_reply_bytes, operation, detail, kind, lane, flags;
} TelegramIsolatedCall;
typedef struct { uint64_t result, generation, requests, bytes; double wake; uint64_t flags, effects; } TelegramIsolatedState;
typedef struct { uint64_t kind, id, generation, request, operation, detail, code; } TelegramIsolatedEffect;

TELEGRAM_RUST_RAW_ANSWER(telegram_isolated_session_open);
TELEGRAM_RUST_RAW_FILL(telegram_isolated_session_step);
TELEGRAM_RUST_RAW_FILL(telegram_isolated_session_admit);
TELEGRAM_RUST_RAW_FILL(telegram_isolated_session_effects);

typedef enum : uint64_t { TelegramBroadcastStepLook, TelegramBroadcastStepAppend, TelegramBroadcastStepBegin, TelegramBroadcastStepObserve } TelegramBroadcastStep;
typedef enum : uint64_t { TelegramBroadcastListEvents, TelegramBroadcastListQueue, TelegramBroadcastListRemoval } TelegramBroadcastList;
typedef enum : uint64_t { TelegramBroadcastNothing, TelegramBroadcastAnnounce, TelegramBroadcastPlay, TelegramBroadcastPlayAnnounced, TelegramBroadcastStall, TelegramBroadcastHeld } TelegramBroadcastEventKind;
typedef enum : uint8_t { TelegramBroadcastHandoffTick, TelegramBroadcastHandoffMode, TelegramBroadcastHandoffRtc, TelegramBroadcastHandoffStop } TelegramBroadcastHandoff;
typedef struct {
    TelegramBroadcastStep step;
    int64_t timestamp, duration;
    uint64_t flags;
    double time;
    uint64_t level;
    int64_t byte_count, offset;
} TelegramBroadcastCall;
typedef struct { int64_t buffered, position; double wake; uint64_t flags, room; } TelegramBroadcastPlayhead;
typedef struct { TelegramBroadcastList list; double time; } TelegramBroadcastQuery;
typedef struct { TelegramBroadcastEventKind kind; int64_t timestamp, offset; double host_time; } TelegramBroadcastEvent;
typedef struct { int64_t reported, stalls, window; double count, increase; } TelegramBroadcastEdge;
typedef struct { int64_t edge, position, part; } TelegramBroadcastAnchor;
typedef struct { int64_t timestamp; double duration; uint64_t has_audio; } TelegramBroadcastPart;
typedef struct { uint8_t has_playing, is_playing, has_state, is_connected, is_transitioning, mode; } TelegramBroadcastChanges;

TELEGRAM_RUST_RAW_ANSWER(telegram_broadcast_open);
uint32_t telegram_broadcast_list(uint64_t id, const TelegramBroadcastQuery *_Nonnull input, size_t count, TelegramBroadcastEvent *_Nonnull output, size_t length);
uint32_t telegram_broadcast_step(uint64_t id, const TelegramBroadcastCall *_Nonnull input, size_t count, TelegramBroadcastPlayhead *_Nonnull output, size_t length);
uint32_t telegram_broadcast_bitrate(uint64_t id, const uint64_t *_Nonnull input, size_t count, double *_Nonnull output, size_t length);
uint32_t telegram_broadcast_live(uint64_t id, const TelegramBroadcastEdge *_Nonnull input, size_t count, TelegramBroadcastAnchor *_Nonnull output, size_t length);
uint32_t telegram_broadcast_offset(uint64_t id, const TelegramBroadcastPart *_Nonnull input, size_t count, double *_Nonnull output, size_t length);
uint32_t telegram_broadcast_handoff(uint64_t id, const uint8_t *_Nonnull input, size_t count, TelegramBroadcastChanges *_Nonnull output, size_t length);

typedef struct {
    uint32_t a;
    uint32_t b;
    uint32_t c;
    uint32_t d;
} TelegramCaptionWireQuad;

typedef struct {
    uint64_t session;
    int64_t stream;
    uint32_t a;
    uint32_t b;
    uint32_t c;
    uint32_t payload_offset;
    uint32_t payload_length;
    uint32_t reserved;
} TelegramCaptionWireRequestPacket;

TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_encode_samples);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_decode_samples);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_encode_events);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_decode_events);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_take_quads);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_decode_request);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_encode_request);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_encode_reply);
TELEGRAM_RUST_RAW_FILL(telegram_caption_wire_decode_reply);

TELEGRAM_RUST_ANSWER(telegram_xkb_rules_parse);

TELEGRAM_RUST_FILL(telegram_lottie_chroma_ranges);
TELEGRAM_RUST_FILL(telegram_lottie_open_validate);

TELEGRAM_RUST_ANSWER(telegram_instant_page_source);

#endif

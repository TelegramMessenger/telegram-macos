#![forbid(unsafe_code)]

#[cfg(feature = "android-image-helper")]
pub use loom_media;

mod album_grid;
mod assistant_motion;
mod blur;
mod call_pixels;
mod chart_columns;
mod chat_changes;
mod chat_position;
mod clipboard_pictures;
mod code_highlight;
mod document_records;
mod document_text;
mod encodings;
mod export_archive;
mod folder_badges;
mod frame_pixels;
mod html_preview;
mod images;
mod jpeg_writer;
mod markdown_article;
mod media_checks;
mod media_mix;
mod models;
mod movie;
mod neural;
mod open_type;
mod pdf;
mod photo_editing;
mod picture;
mod plain_pictures;
mod qr;
mod sound;
mod sound_speed;
mod speech_features;
mod sticker;
mod svg;
mod webp_writer;
mod windows_clipboard;
mod zip_archive;

mod particles;
mod pixel;
mod qr_writer;
mod sticker_frames;
mod theme_filter;

mod reveal_plan;
mod rich_text_copy;

mod text_paste;

mod draft_edits;
mod host_names;
mod picture_compression;
mod source_diff;

mod draft_blocks;

mod mini_app;

mod message_search;

mod agent_markup;
mod linux_mime;
mod canvas_strokes;
mod currency_format;
mod duck_wire;
mod emoji_glyphs;
mod menu_icons;
mod model_wireframe;
mod news_avatars;
mod news_changes;
mod notification_store;
mod png_pixels;
mod png_writer;
mod quote_slices;
mod selection_copy;
mod skin_folder;
mod subject_cutout;
mod text_fields;
mod text_runs;
mod tiff;
mod video_thumbnail;
mod video_trim;
mod heif_canvas;

pub use loom_bridge;

loom_bridge::border! {
    answer telegram_movie_start = movie::start;
    answer telegram_movie_media = movie::media;
    answer telegram_movie_space = movie::space;
    answer telegram_movie_track = movie::track;
    answer telegram_movie_header = movie::header;
    answer telegram_qr_open = qr::open;
    answer telegram_qr_codes = qr::codes;
    answer telegram_qr_levels = qr::levels;
    answer telegram_qr_message = qr::content;
    answer telegram_qr_modules = qr::modules;
    answer telegram_qr_corrected = qr::corrected;
    answer telegram_qr_version = qr::versions;
    answer telegram_qr_tables = qr::tables;
    answer telegram_qr_divisor = qr::divisor;
    answer telegram_encoding_page = encodings::page;
    answer telegram_encoding_decode_page = encodings::decode_page;
    answer telegram_encoding_decode_charset = encodings::decode_charset;
    answer telegram_code_highlight_open = code_highlight::open;
    answer telegram_code_highlight_tokenize = code_highlight::tokenize;
    answer telegram_code_highlight_languages = code_highlight::languages;
    answer telegram_images_file_header = images::file_header;
    answer telegram_images_icns_elements = images::icns_elements;
    answer telegram_images_pdf_stream_scan = images::pdf_stream_scan;
    answer telegram_images_heif_parse = images::heif_parse;
    answer telegram_models_read = models::read_sync;
    answer telegram_models_start = models::start;
    answer telegram_models_step = models::step;
    answer telegram_svg_prepare = svg::prepare_svg;
    answer telegram_svg_picture_read = svg::picture_read;
    answer telegram_svg_slots_layout = svg::slots_layout;
    answer telegram_svg_color_open = svg::color_open;
    answer telegram_svg_color_image = svg::color_image;
    answer telegram_webp_encode = webp_writer::encode;
    answer telegram_webp_alpha = webp_writer::alpha;
    answer telegram_picture_adjustments_open = picture::adjustments_open;
    answer telegram_picture_vignette_open = picture::vignette_open;
    answer telegram_picture_enhancement_open = picture::enhancement_open;
    answer telegram_picture_cube_open = picture::cube_open;
    answer telegram_picture_cube_colors = picture::cube_colors;
    answer telegram_picture_hs_open = picture::hs_open;
    answer telegram_picture_wb_open = picture::wb_open;
    answer telegram_picture_curve_open = picture::curve_open;
    answer telegram_picture_gaussian_plan = picture::gaussian_plan;
    answer telegram_picture_gaussian_open = picture::gaussian_open;
    answer telegram_picture_gaussian_meta = picture::gaussian_meta;
    answer telegram_picture_gaussian_stream = picture::gaussian_stream;
    answer telegram_picture_axis_open = picture::axis_open;
    answer telegram_picture_axis_meta = picture::axis_meta;
    answer telegram_picture_reduction_open = picture::reduction_open;
    answer telegram_picture_reduction_plan = picture::reduction_plan;
    answer telegram_image_blur_open = blur::open;
    answer telegram_document_text_html = document_text::html;
    answer telegram_document_text_markdown = document_text::markdown;
    answer telegram_document_text_prepare = document_text::prepare;
    answer telegram_document_text_html_blocks = document_text::html_blocks;
    answer telegram_document_text_encode_link = document_text::encode_link;
    answer telegram_jpeg_encode = jpeg_writer::encode;
    answer telegram_jpeg_photo_start = jpeg_writer::photo_start;
    answer telegram_jpeg_photo_finish = jpeg_writer::photo_finish;
    answer telegram_jpeg_huffman = jpeg_writer::huffman;
    answer telegram_jpeg_empty_scan = jpeg_writer::scan_empty;
    answer telegram_jpeg_writer_open = jpeg_writer::writer_open;
    answer telegram_jpeg_writer_take = jpeg_writer::writer_take;
    answer telegram_clipboard_write_bitmap = clipboard_pictures::write_bitmap;
    answer telegram_clipboard_read_unicode = windows_clipboard::read_unicode;
    answer telegram_clipboard_read_ansi = windows_clipboard::read_ansi;
    answer telegram_clipboard_write_html = windows_clipboard::write_html;
    answer telegram_clipboard_write_files = windows_clipboard::write_files;
    answer telegram_clipboard_read_files = windows_clipboard::read_files;
    answer telegram_sticker_open = sticker::open;
    answer telegram_sticker_prepare = sticker::prepare;
    answer telegram_document_records_cards = document_records::contact_cards;
    answer telegram_document_records_crop = document_records::crop_subject;
    answer telegram_markdown_article = markdown_article::article;
    answer telegram_pdf_names_tables = pdf::names_tables;
    answer telegram_pdf_open = pdf::open;
    answer telegram_pdf_step = pdf::step;
    answer telegram_html_preview_plain_text = html_preview::plain_text;

    answer telegram_pixel_open = pixel::open;
    answer telegram_open_type_names = open_type::names;
    answer telegram_open_type_font_create = open_type::font_create;
    answer telegram_open_type_font_names = open_type::font_names;
    answer telegram_open_type_font_coverage = open_type::font_coverage;
    answer telegram_open_type_formula_create = open_type::formula_create;
    answer telegram_open_type_formula_name = open_type::formula_name;
    answer telegram_open_type_formula_outline = open_type::formula_outline;
    answer telegram_open_type_outlines_create = open_type::outlines_create;
    answer telegram_open_type_outlines_outline = open_type::outlines_outline;

    answer telegram_reveal_plan = reveal_plan::reveal;
    answer telegram_rich_text_copy = rich_text_copy::copy;
    answer telegram_zip_store = zip_archive::store;
    answer telegram_zip_directory = zip_archive::directory;
    answer telegram_zip_writer_create = zip_archive::writer_create;
    answer telegram_export_new_password = export_archive::make_password;
    answer telegram_export_viewer_html = export_archive::viewer_html;
    answer telegram_export_crypto_ctr = export_archive::crypto_ctr;
    answer telegram_export_crypto_seal = export_archive::crypto_seal;
    answer telegram_export_crypto_chunk_script = export_archive::crypto_chunk_script;
    answer telegram_export_lock_open = export_archive::lock_open;
    answer telegram_export_lock_status = export_archive::lock_status;
    answer telegram_export_staging_create = export_archive::staging_create;
    answer telegram_export_staging_info = export_archive::staging_info;
    answer telegram_export_sweep = export_archive::sweep;
    answer telegram_export_write_file = export_archive::write_file_checked;
    answer telegram_export_read_file = export_archive::read_file_checked;
    answer telegram_export_scan = export_archive::scan_folder;
    answer telegram_export_session_start = export_archive::session_start;
    answer telegram_export_session_step = export_archive::session_step;

    answer telegram_text_paste = text_paste::paste;

    answer telegram_draft_shortcuts = draft_edits::shortcuts;
    answer telegram_draft_expand = draft_edits::expand;
    answer telegram_message_parts = draft_edits::message_parts;
    answer telegram_draft_fence = draft_edits::fence;
    answer telegram_draft_literals = draft_edits::literals;
    answer telegram_draft_find_shortcuts = draft_edits::find_shortcuts;

    answer telegram_draft_blocks = draft_blocks::convert;
    answer telegram_call_open = call_pixels::open;
    answer telegram_frame_open = frame_pixels::open;

    answer telegram_mini_app_parse = mini_app::parse;
    answer telegram_mini_app_call = mini_app::call;

    answer telegram_message_search_words = message_search::words;
    answer telegram_message_search_analytics = message_search::analytics;
    answer telegram_message_search_rank = message_search::rank;
    answer telegram_quote_slices = quote_slices::project;
    answer telegram_selection_copy = selection_copy::copy;
}

loom_bridge::border! {
    fill telegram_movie_is_format = movie::is_format;
    fill telegram_movie_add = movie::add;
    fill telegram_qr_add = qr::add;
    fill telegram_qr_remainder = qr::remainder;
    fill telegram_encoding_charset_page = encodings::charset_page;
    fill telegram_plain_picture_header = plain_pictures::header;
    fill telegram_plain_picture_probe = plain_pictures::probe;
    fill telegram_plain_picture_needed = plain_pictures::needed;
    fill telegram_plain_picture_decode = plain_pictures::decode;
    fill telegram_images_icns_representation = images::icns_representation;
    fill telegram_images_pdf_image_header = images::pdf_image_header;
    fill telegram_images_pdf_hides_filter = images::pdf_hides_filter;
    fill telegram_images_heif_has_header = images::heif_has_header;
    fill telegram_images_heif_bitstream = images::heif_bitstream;
    fill telegram_svg_preflight = svg::preflight;
    fill telegram_svg_playback_validate = svg::playback_validate;
    fill telegram_svg_document_size = svg::document_size;
    fill telegram_svg_color_size = svg::color_size;
    fill telegram_webp_levels = webp_writer::levels;
    fill telegram_picture_averaged = picture::averaged;
    fill telegram_picture_placed_row = picture::placed_row;
    fill telegram_picture_placed_rgba = picture::placed_rgba;
    fill telegram_picture_filter_row = picture::filter_row;
    fill telegram_picture_filter_rgba = picture::filter_rgba;
    fill telegram_picture_cube_lookup = picture::cube_lookup;
    fill telegram_picture_gaussian_slice = picture::gaussian_slice;
    fill telegram_picture_gaussian_downsample = picture::gaussian_downsample;
    fill telegram_picture_gaussian_rgba = picture::gaussian_rgba;
    fill telegram_picture_gaussian_row = picture::gaussian_row;
    fill telegram_picture_gaussian_finish = picture::gaussian_finish;
    fill telegram_picture_reduce_rgba = picture::reduce_rgba;
    fill telegram_picture_reduction_tile = picture::reduction_tile;
    fill telegram_image_blur_plan = blur::plan;
    fill telegram_image_blur_apply = blur::apply;
    fill telegram_jpeg_photo_fits = jpeg_writer::photo_fits;
    fill telegram_jpeg_photo_add = jpeg_writer::photo_add;
    fill telegram_jpeg_writer_put = jpeg_writer::writer_put;
    fill telegram_clipboard_html_range = windows_clipboard::html_range;
    fill telegram_clipboard_bitmap_bytes = clipboard_pictures::bitmap_bytes;
    fill telegram_clipboard_probe_bitmap = clipboard_pictures::probe_bitmap;
    fill telegram_clipboard_decode_bitmap = clipboard_pictures::decode_bitmap;
    fill telegram_document_records_safe_link = document_records::safe_link;
    fill telegram_document_records_plain_link = document_records::plain_link;
    fill telegram_html_preview_is_widget = html_preview::widget;
    fill telegram_html_preview_has_markup = html_preview::markup;

    fill telegram_pixel_rows = pixel::rows;
    fill telegram_open_type_font_glyph = open_type::font_glyph;
    fill telegram_open_type_font_advance = open_type::font_advance;
    fill telegram_open_type_font_shape = open_type::font_shape;
    fill telegram_open_type_formula_glyph_named = open_type::formula_glyph_named;
    fill telegram_open_type_formula_glyph_index = open_type::formula_glyph_index;
    fill telegram_open_type_formula_glyph_char = open_type::formula_glyph_char;
    fill telegram_open_type_formula_advance = open_type::formula_advance;
    fill telegram_open_type_formula_metrics = open_type::formula_metrics;
    fill telegram_open_type_outlines_header = open_type::outlines_header;
    fill telegram_open_type_outlines_glyph = open_type::outlines_glyph;
    fill telegram_open_type_outlines_advance = open_type::outlines_advance;
    fill telegram_open_type_outlines_kerning = open_type::outlines_kerning;
    fill telegram_zip_crc32 = zip_archive::crc32;
    fill telegram_zip_payload_range = zip_archive::payload_range;
    fill telegram_zip_writer_begin = zip_archive::writer_begin;
    fill telegram_zip_writer_write = zip_archive::writer_write;
    fill telegram_zip_writer_finish = zip_archive::writer_finish;
    fill telegram_export_required_space = export_archive::calc_required_space;
    fill telegram_export_crypto_derive = export_archive::crypto_derive;
    fill telegram_export_crypto_hmac = export_archive::crypto_hmac;
    fill telegram_export_crypto_password_check = export_archive::crypto_password_check;
    fill telegram_export_name_check = export_archive::name_check;
    fill telegram_export_lock_is_free = export_archive::lock_is_free;
    fill telegram_export_lock_discard = export_archive::lock_discard;
    fill telegram_export_staging_remove = export_archive::staging_remove;

    fill telegram_text_paste_self_ref = text_paste::self_referential;
    fill telegram_call_paint = call_pixels::paint;
    fill telegram_call_backdrop_frame = call_pixels::backdrop_frame;
    fill telegram_call_backdrop_bitmap = call_pixels::backdrop_bitmap;
    fill telegram_frame_bgra = frame_pixels::bgra;

    fill telegram_text_runs = text_runs::runs;
    fill telegram_shared_links_ranges = text_runs::shared_links_ranges;
    fill telegram_agent_markup_encode = agent_markup::encode;
    fill telegram_agent_markup_decode = agent_markup::decode;
}

loom_bridge::border! {
    answer telegram_skin_folder_pack = skin_folder::packed;
    answer telegram_skin_folder_split = skin_folder::parts;
    answer telegram_images_heif_canvas_open = heif_canvas::open;
    answer telegram_images_heif_canvas_draw = heif_canvas::draw;
    answer telegram_images_heif_canvas_pixels = heif_canvas::pixels;
}

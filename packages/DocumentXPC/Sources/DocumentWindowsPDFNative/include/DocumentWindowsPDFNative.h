#pragma once
#include <stdint.h>

typedef struct document_windows_pdf document_windows_pdf;

void document_windows_pdf_prepare(void);
document_windows_pdf *document_windows_pdf_open(const uint8_t *bytes, uint32_t count);
int32_t document_windows_pdf_page_count(const document_windows_pdf *doc);
int32_t document_windows_pdf_page_size(const document_windows_pdf *doc, int32_t page_index, double *width, double *height);
int32_t document_windows_pdf_render_bgra(const document_windows_pdf *doc, int32_t page_index, int32_t width, int32_t height, uint8_t *output, uint32_t output_bytes);
int32_t document_windows_pdf_bitmap_bgra(const uint8_t *bmp, uint32_t size, int32_t width, int32_t height, uint8_t *output);
void document_windows_pdf_close(document_windows_pdf *doc);

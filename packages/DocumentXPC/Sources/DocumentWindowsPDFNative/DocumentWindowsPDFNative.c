#include "DocumentWindowsPDFNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <math.h>
#include <objidl.h>
#include <roapi.h>
#include <stdlib.h>
#include <string.h>
#include <winstring.h>
#include <windows.foundation.h>
#include <windows.data.pdf.h>
#include <windows.storage.streams.h>
#include <windows.graphics.imaging.h>
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "runtimeobject.lib")

#define CALL(object, method, ...) (object)->lpVtbl->method((object), ##__VA_ARGS__)
#define RELEASE(object) do { if (object) CALL(object, Release); } while (0)

#define MAXIMUM_PDF_BYTES (64u * 1024u * 1024u)
#define MAXIMUM_PDF_PAGES 100000u
#define MAXIMUM_RENDER_SIDE 8192
#define MAXIMUM_BMP_BYTES (256u * 1024u * 1024u)
#define MAXIMUM_DIRECT_PIXELS (4u * 1024u * 1024u)
#define TRIAL_DIVISOR 16

typedef __x_ABI_CWindows_CData_CPdf_CIPdfDocumentStatics pdf_document_statics;
typedef __x_ABI_CWindows_CData_CPdf_CIPdfDocument pdf_document;
typedef __x_ABI_CWindows_CData_CPdf_CIPdfPage pdf_page;
typedef __x_ABI_CWindows_CData_CPdf_CIPdfPageRenderOptions pdf_render_options;
typedef __x_ABI_CWindows_CGraphics_CImaging_CIBitmapEncoderStatics bitmap_encoder_statics;
typedef __x_ABI_CWindows_CStorage_CStreams_CIRandomAccessStream random_access_stream;
typedef __x_ABI_CWindows_CStorage_CStreams_CIOutputStream output_stream;
typedef __x_ABI_CWindows_CStorage_CStreams_CIInputStream input_stream;
typedef __x_ABI_CWindows_CStorage_CStreams_CIBuffer byte_buffer;
typedef __x_ABI_CWindows_CStorage_CStreams_CIBufferFactory buffer_factory;
typedef __x_ABI_CWindows_CFoundation_CIClosable closable;
typedef __x_ABI_CWindows_CFoundation_CIAsyncAction async_action;
typedef __x_ABI_CWindows_CFoundation_CIAsyncActionCompletedHandler action_handler;
typedef __x_ABI_CWindows_CFoundation_CIAsyncActionCompletedHandlerVtbl action_handler_table;
typedef __FIAsyncOperation_1_Windows__CData__CPdf__CPdfDocument load_operation;
typedef __FIAsyncOperationCompletedHandler_1_Windows__CData__CPdf__CPdfDocument load_handler;
typedef __FIAsyncOperationCompletedHandler_1_Windows__CData__CPdf__CPdfDocumentVtbl load_handler_table;
typedef __FIAsyncOperationWithProgress_2_UINT32_UINT32 write_operation;
typedef __FIAsyncOperationWithProgressCompletedHandler_2_UINT32_UINT32 write_handler;
typedef __FIAsyncOperationWithProgressCompletedHandler_2_UINT32_UINT32Vtbl write_handler_table;
typedef __FIAsyncOperationWithProgress_2_Windows__CStorage__CStreams__CIBuffer_UINT32 read_operation;
typedef __FIAsyncOperationWithProgressCompletedHandler_2_Windows__CStorage__CStreams__CIBuffer_UINT32 read_handler;
typedef __FIAsyncOperationWithProgressCompletedHandler_2_Windows__CStorage__CStreams__CIBuffer_UINT32Vtbl read_handler_table;

typedef struct byte_access byte_access;
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(byte_access *, REFIID, void **);
    ULONG (STDMETHODCALLTYPE *AddRef)(byte_access *);
    ULONG (STDMETHODCALLTYPE *Release)(byte_access *);
    HRESULT (STDMETHODCALLTYPE *Buffer)(byte_access *, BYTE **);
} byte_access_table;
struct byte_access { const byte_access_table *lpVtbl; };

static const IID pdf_document_statics_id = { 0x433a0b5f, 0xc007, 0x4788, { 0x90, 0xf2, 0x08, 0x14, 0x3d, 0x92, 0x25, 0x99 } };
static const IID pdf_document_id = { 0xac7ebedd, 0x80fa, 0x4089, { 0x84, 0x6e, 0x81, 0xb7, 0x7f, 0xf5, 0xa8, 0x6c } };
static const IID pdf_page_id = { 0x9db4b0c8, 0x5320, 0x4cfc, { 0xad, 0x76, 0x49, 0x3f, 0xda, 0xd0, 0xe5, 0x94 } };
static const IID pdf_render_options_id = { 0x3c98056f, 0xb7cf, 0x4c29, { 0x9a, 0x04, 0x52, 0xd9, 0x02, 0x67, 0xf4, 0x25 } };
static const IID bitmap_encoder_statics_id = { 0xa74356a7, 0xa4e4, 0x4eb9, { 0x8e, 0x40, 0x56, 0x4d, 0xe7, 0xe1, 0xcc, 0xb2 } };
static const IID random_access_stream_id = { 0x905a0fe1, 0xbc53, 0x11df, { 0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda } };
static const IID output_stream_id = { 0x905a0fe6, 0xbc53, 0x11df, { 0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda } };
static const IID input_stream_id = { 0x905a0fe2, 0xbc53, 0x11df, { 0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda } };
static const IID buffer_factory_id = { 0x71af914d, 0xc10f, 0x484b, { 0xbc, 0x50, 0x14, 0xbc, 0x62, 0x3b, 0x3a, 0x27 } };
static const IID byte_access_id = { 0x905a0fef, 0xbc53, 0x11df, { 0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda } };
static const IID closable_id = { 0x30d5a829, 0x7fa4, 0x4026, { 0x83, 0xbb, 0xd7, 0x5b, 0xae, 0x4e, 0xa9, 0x9e } };
static const IID action_handler_id = { 0xa4ed5c81, 0x76c9, 0x40bd, { 0x8b, 0xe6, 0xb1, 0xd9, 0x0f, 0xb2, 0x0a, 0xe7 } };
static const IID load_handler_id = { 0x8d4950b3, 0x629d, 0x5d7d, { 0x84, 0xcc, 0x04, 0xc0, 0xdc, 0xf7, 0x94, 0x2b } };
static const IID write_handler_id = { 0x1e466dc5, 0x840f, 0x54f9, { 0xb8, 0x77, 0x5e, 0x3a, 0x9f, 0x4b, 0x6c, 0x74 } };
static const IID read_handler_id = { 0x06386a7a, 0xe009, 0x5b0b, { 0xab, 0x68, 0xa8, 0xe4, 0x8b, 0x51, 0x66, 0x47 } };
static const IID agile_object_id = { 0x94ea2b94, 0xe9cc, 0x49e0, { 0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90 } };
static const IID unknown_id = { 0x00000000, 0x0000, 0x0000, { 0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46 } };

struct document_windows_pdf {
    pdf_document *document;
    random_access_stream *stream;
    UINT32 page_count;
};

static INIT_ONCE runtime_once = INIT_ONCE_STATIC_INIT;

static BOOL CALLBACK start_runtime(PINIT_ONCE once, void *parameter, void **context) {
    CO_MTA_USAGE_COOKIE cookie;
    (void)once;
    (void)parameter;
    (void)context;
    return SUCCEEDED(CoIncrementMTAUsage(&cookie));
}

static BOOL ensure_runtime(void) {
    return InitOnceExecuteOnce(&runtime_once, start_runtime, NULL, NULL);
}

static void *get_factory(const wchar_t *name, REFIID identifier) {
    HSTRING text = NULL;
    void *result = NULL;
    if (!ensure_runtime()) return NULL;
    if (SUCCEEDED(WindowsCreateString(name, (UINT32)wcslen(name), &text)) && FAILED(RoGetActivationFactory(text, identifier, &result))) result = NULL;
    WindowsDeleteString(text);
    return result;
}

static void *activate_object(const wchar_t *name, REFIID identifier) {
    HSTRING text = NULL;
    IInspectable *instance = NULL;
    void *result = NULL;
    if (!ensure_runtime()) return NULL;
    if (SUCCEEDED(WindowsCreateString(name, (UINT32)wcslen(name), &text)) && SUCCEEDED(RoActivateInstance(text, &instance)) && instance) {
        if (FAILED(CALL(instance, QueryInterface, identifier, &result))) result = NULL;
        RELEASE(instance);
    }
    WindowsDeleteString(text);
    return result;
}

static void close_and_release(void *object) {
    if (!object) return;
    IUnknown *unknown = (IUnknown *)object;
    closable *item = NULL;
    if (SUCCEEDED(CALL(unknown, QueryInterface, &closable_id, (void **)&item)) && item) {
        CALL(item, Close);
        RELEASE(item);
    }
    RELEASE(unknown);
}

typedef struct {
    const void *lpVtbl;
    volatile LONG references;
    HANDLE done;
    const IID *handler_id;
} async_completion;

static HRESULT STDMETHODCALLTYPE async_query(void *self, REFIID identifier, void **object) {
    async_completion *waiting = (async_completion *)self;
    if (!object) return E_POINTER;
    *object = NULL;
    if (!IsEqualIID(identifier, &unknown_id) && !IsEqualIID(identifier, &agile_object_id) && !IsEqualIID(identifier, waiting->handler_id)) return E_NOINTERFACE;
    InterlockedIncrement(&waiting->references);
    *object = self;
    return S_OK;
}

static ULONG STDMETHODCALLTYPE async_retain(void *self) {
    return (ULONG)InterlockedIncrement(&((async_completion *)self)->references);
}

static ULONG STDMETHODCALLTYPE async_release(void *self) {
    async_completion *waiting = (async_completion *)self;
    LONG left = InterlockedDecrement(&waiting->references);
    if (!left) {
        CloseHandle(waiting->done);
        free(waiting);
    }
    return (ULONG)left;
}

static HRESULT STDMETHODCALLTYPE async_action_invoke(action_handler *handler, async_action *operation, AsyncStatus status) {
    (void)operation;
    (void)status;
    SetEvent(((async_completion *)handler)->done);
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE async_load_invoke(load_handler *handler, load_operation *operation, AsyncStatus status) {
    (void)operation;
    (void)status;
    SetEvent(((async_completion *)handler)->done);
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE async_write_invoke(write_handler *handler, write_operation *operation, AsyncStatus status) {
    (void)operation;
    (void)status;
    SetEvent(((async_completion *)handler)->done);
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE async_read_invoke(read_handler *handler, read_operation *operation, AsyncStatus status) {
    (void)operation;
    (void)status;
    SetEvent(((async_completion *)handler)->done);
    return S_OK;
}

static action_handler_table action_vtable = {
    (HRESULT (STDMETHODCALLTYPE *)(action_handler *, REFIID, void **))async_query,
    (ULONG (STDMETHODCALLTYPE *)(action_handler *))async_retain,
    (ULONG (STDMETHODCALLTYPE *)(action_handler *))async_release,
    async_action_invoke
};

static load_handler_table load_vtable = {
    (HRESULT (STDMETHODCALLTYPE *)(load_handler *, REFIID, void **))async_query,
    (ULONG (STDMETHODCALLTYPE *)(load_handler *))async_retain,
    (ULONG (STDMETHODCALLTYPE *)(load_handler *))async_release,
    async_load_invoke
};

static write_handler_table write_vtable = {
    (HRESULT (STDMETHODCALLTYPE *)(write_handler *, REFIID, void **))async_query,
    (ULONG (STDMETHODCALLTYPE *)(write_handler *))async_retain,
    (ULONG (STDMETHODCALLTYPE *)(write_handler *))async_release,
    async_write_invoke
};

static read_handler_table read_vtable = {
    (HRESULT (STDMETHODCALLTYPE *)(read_handler *, REFIID, void **))async_query,
    (ULONG (STDMETHODCALLTYPE *)(read_handler *))async_retain,
    (ULONG (STDMETHODCALLTYPE *)(read_handler *))async_release,
    async_read_invoke
};

static async_completion *create_completion(const void *vtable, REFIID handler_id) {
    async_completion *waiting = calloc(1, sizeof(*waiting));
    if (!waiting) return NULL;
    waiting->lpVtbl = vtable;
    waiting->references = 1;
    waiting->handler_id = handler_id;
    waiting->done = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (waiting->done) return waiting;
    free(waiting);
    return NULL;
}

static BOOL wait_action(async_action *operation) {
    BOOL ok = FALSE;
    async_completion *waiting = create_completion(&action_vtable, &action_handler_id);
    if (!waiting) return FALSE;
    if (SUCCEEDED(CALL(operation, put_Completed, (action_handler *)waiting)) && WaitForSingleObject(waiting->done, INFINITE) == WAIT_OBJECT_0) {
        ok = SUCCEEDED(CALL(operation, GetResults));
    }
    async_release(waiting);
    return ok;
}

static pdf_document *wait_load(load_operation *operation) {
    pdf_document *result = NULL;
    async_completion *waiting = create_completion(&load_vtable, &load_handler_id);
    if (!waiting) return NULL;
    if (SUCCEEDED(CALL(operation, put_Completed, (load_handler *)waiting)) && WaitForSingleObject(waiting->done, INFINITE) == WAIT_OBJECT_0) {
        if (FAILED(CALL(operation, GetResults, &result))) result = NULL;
    }
    async_release(waiting);
    return result;
}

static BOOL wait_write(write_operation *operation, UINT32 *written) {
    BOOL ok = FALSE;
    async_completion *waiting = create_completion(&write_vtable, &write_handler_id);
    if (!waiting) return FALSE;
    if (SUCCEEDED(CALL(operation, put_Completed, (write_handler *)waiting)) && WaitForSingleObject(waiting->done, INFINITE) == WAIT_OBJECT_0) {
        ok = SUCCEEDED(CALL(operation, GetResults, written));
    }
    async_release(waiting);
    return ok;
}

static byte_buffer *wait_read(read_operation *operation) {
    byte_buffer *result = NULL;
    async_completion *waiting = create_completion(&read_vtable, &read_handler_id);
    if (!waiting) return NULL;
    if (SUCCEEDED(CALL(operation, put_Completed, (read_handler *)waiting)) && WaitForSingleObject(waiting->done, INFINITE) == WAIT_OBJECT_0) {
        if (FAILED(CALL(operation, GetResults, &result))) result = NULL;
    }
    async_release(waiting);
    return result;
}

static byte_buffer *create_buffer(const uint8_t *bytes, uint32_t count) {
    buffer_factory *buffers = get_factory(RuntimeClass_Windows_Storage_Streams_Buffer, &buffer_factory_id);
    byte_buffer *buffer = NULL;
    byte_access *access = NULL;
    BYTE *target = NULL;
    BOOL ok = FALSE;
    if (buffers && SUCCEEDED(CALL(buffers, Create, count, &buffer)) && buffer) {
        if (!bytes) {
            ok = TRUE;
        } else if (SUCCEEDED(CALL(buffer, QueryInterface, &byte_access_id, (void **)&access)) && access && SUCCEEDED(CALL(access, Buffer, &target)) && target) {
            memcpy(target, bytes, count);
            ok = SUCCEEDED(CALL(buffer, put_Length, count));
        }
    }
    RELEASE(access);
    RELEASE(buffers);
    if (ok) return buffer;
    RELEASE(buffer);
    return NULL;
}

static random_access_stream *create_memory_stream(void) {
    return activate_object(RuntimeClass_Windows_Storage_Streams_InMemoryRandomAccessStream, &random_access_stream_id);
}

static BOOL write_stream(random_access_stream *stream, const uint8_t *bytes, uint32_t count) {
    byte_buffer *buffer = create_buffer(bytes, count);
    output_stream *out = NULL;
    write_operation *op = NULL;
    UINT32 written = 0;
    BOOL ok = FALSE;
    if (buffer && SUCCEEDED(CALL(stream, QueryInterface, &output_stream_id, (void **)&out)) && out && SUCCEEDED(CALL(out, WriteAsync, buffer, &op)) && op) {
        ok = wait_write(op, &written) && written == count && SUCCEEDED(CALL(stream, Seek, 0));
    }
    RELEASE(op);
    RELEASE(out);
    RELEASE(buffer);
    return ok;
}

static uint8_t *read_stream(random_access_stream *stream, uint32_t size) {
    uint8_t *data = malloc(size);
    input_stream *in = NULL;
    uint32_t offset = 0;
    BOOL ok = data && SUCCEEDED(CALL(stream, Seek, 0)) && SUCCEEDED(CALL(stream, QueryInterface, &input_stream_id, (void **)&in)) && in;
    while (ok && offset < size) {
        uint32_t wanted = size - offset;
        byte_buffer *buffer = create_buffer(NULL, wanted);
        read_operation *op = NULL;
        byte_buffer *filled = NULL;
        byte_access *access = NULL;
        UINT32 got = 0;
        BYTE *source = NULL;
        ok = buffer && SUCCEEDED(CALL(in, ReadAsync, buffer, wanted, InputStreamOptions_None, &op)) && op;
        if (ok) filled = wait_read(op);
        if (ok && filled && SUCCEEDED(CALL(filled, get_Length, &got)) && got > 0 && got <= wanted
            && SUCCEEDED(CALL(filled, QueryInterface, &byte_access_id, (void **)&access)) && access
            && SUCCEEDED(CALL(access, Buffer, &source)) && source) {
            memcpy(data + offset, source, got);
            offset += got;
        } else {
            ok = FALSE;
        }
        RELEASE(access);
        RELEASE(filled);
        RELEASE(op);
        RELEASE(buffer);
    }
    RELEASE(in);
    if (ok) return data;
    free(data);
    return NULL;
}

static uint16_t read_u16_le(const uint8_t *p) {
    uint16_t v = 0;
    memcpy(&v, p, sizeof(v));
    return v;
}

static uint32_t read_u32_le(const uint8_t *p) {
    uint32_t v = 0;
    memcpy(&v, p, sizeof(v));
    return v;
}

static int32_t read_i32_le(const uint8_t *p) {
    int32_t v = 0;
    memcpy(&v, p, sizeof(v));
    return v;
}

static BOOL get_bmp_encoder_id(GUID *encoder_id) {
    bitmap_encoder_statics *encoders = get_factory(RuntimeClass_Windows_Graphics_Imaging_BitmapEncoder, &bitmap_encoder_statics_id);
    BOOL ok = encoders && SUCCEEDED(CALL(encoders, get_BmpEncoderId, encoder_id));
    RELEASE(encoders);
    return ok;
}

static BOOL shrink_to_bgra(const uint8_t *pixels, uint64_t stride, uint32_t bytes_per_pixel, BOOL top_down, uint32_t from_width, uint32_t from_height, uint32_t width, uint32_t height, uint8_t *output) {
    uint64_t *row = malloc((size_t)width * 3u * sizeof(*row));
    if (!row) return FALSE;
    uint64_t area = (uint64_t)from_width * from_height;
    for (uint32_t y = 0; y < height; y++) {
        uint64_t top = (uint64_t)y * from_height, bottom = top + from_height;
        memset(row, 0, (size_t)width * 3u * sizeof(*row));
        for (uint64_t from_y = top / height; from_y * height < bottom; from_y++) {
            uint64_t low = from_y * height, high = low + height;
            uint64_t rows = (high < bottom ? high : bottom) - (low > top ? low : top);
            const uint8_t *source = pixels + (size_t)((top_down ? from_y : from_height - 1u - from_y) * stride);
            for (uint32_t x = 0; x < width; x++) {
                uint64_t left = (uint64_t)x * from_width, right = left + from_width;
                for (uint64_t from_x = left / width; from_x * width < right; from_x++) {
                    uint64_t start = from_x * width, end = start + width;
                    uint64_t weight = rows * ((end < right ? end : right) - (start > left ? start : left));
                    for (uint32_t channel = 0; channel < 3u; channel++) row[(size_t)x * 3u + channel] += weight * source[(size_t)from_x * bytes_per_pixel + channel];
                }
            }
        }
        uint8_t *target = output + (size_t)y * width * 4u;
        for (uint32_t x = 0; x < width; x++) {
            for (uint32_t channel = 0; channel < 3u; channel++) target[(size_t)x * 4u + channel] = (uint8_t)((row[(size_t)x * 3u + channel] + area / 2u) / area);
            target[(size_t)x * 4u + 3u] = 255u;
        }
    }
    free(row);
    return TRUE;
}

int32_t document_windows_pdf_bitmap_bgra(const uint8_t *bmp, uint32_t size, int32_t width, int32_t height, uint8_t *output) {
    if (!bmp || !output || width <= 0 || height <= 0 || size < 54 || bmp[0] != 'B' || bmp[1] != 'M') return 0;
    uint32_t pixel_offset = read_u32_le(bmp + 10);
    uint32_t header_size = read_u32_le(bmp + 14);
    if (header_size < 40 || header_size > size - 14 || pixel_offset < 14 + header_size || pixel_offset > size) return 0;
    int32_t bmp_width = read_i32_le(bmp + 18);
    int32_t bmp_height = read_i32_le(bmp + 22);
    uint16_t planes = read_u16_le(bmp + 26);
    uint16_t bit_count = read_u16_le(bmp + 28);
    uint32_t compression = read_u32_le(bmp + 30);
    if (bmp_height == INT32_MIN || planes != 1) return 0;
    int32_t bmp_rows = bmp_height < 0 ? -bmp_height : bmp_height;
    if (bmp_width < width || bmp_rows < height) return 0;
    if (bit_count != 24 && bit_count != 32) return 0;
    if (compression == 3) {
        if (bit_count != 32 || size < 66) return 0;
        if (header_size < 52 && pixel_offset < 66) return 0;
        if (read_u32_le(bmp + 54) != 0x00FF0000u || read_u32_le(bmp + 58) != 0x0000FF00u || read_u32_le(bmp + 62) != 0x000000FFu) return 0;
    } else if (compression != 0) {
        return 0;
    }
    uint64_t bytes_per_pixel = (uint64_t)(bit_count / 8);
    uint64_t row_bytes = (uint64_t)bmp_width * bytes_per_pixel;
    uint64_t stride = (row_bytes + 3u) & ~(uint64_t)3u;
    if (stride > ((uint64_t)size - (uint64_t)pixel_offset) / (uint64_t)bmp_rows) return 0;
    return shrink_to_bgra(bmp + pixel_offset, stride, (uint32_t)bytes_per_pixel, bmp_height < 0, (uint32_t)bmp_width, (uint32_t)bmp_rows, (uint32_t)width, (uint32_t)height, output) ? 1 : 0;
}

void document_windows_pdf_prepare(void) {
    if (!ensure_runtime()) return;
    pdf_document_statics *statics = get_factory(RuntimeClass_Windows_Data_Pdf_PdfDocument, &pdf_document_statics_id);
    buffer_factory *buffers = get_factory(RuntimeClass_Windows_Storage_Streams_Buffer, &buffer_factory_id);
    bitmap_encoder_statics *encoders = get_factory(RuntimeClass_Windows_Graphics_Imaging_BitmapEncoder, &bitmap_encoder_statics_id);
    random_access_stream *stream = create_memory_stream();
    pdf_render_options *options = activate_object(RuntimeClass_Windows_Data_Pdf_PdfPageRenderOptions, &pdf_render_options_id);
    GUID bmp_id = { 0 };
    if (encoders) CALL(encoders, get_BmpEncoderId, &bmp_id);
    RELEASE(options);
    close_and_release(stream);
    RELEASE(encoders);
    RELEASE(buffers);
    RELEASE(statics);
}

document_windows_pdf *document_windows_pdf_open(const uint8_t *bytes, uint32_t count) {
    if (!bytes || count == 0 || count > MAXIMUM_PDF_BYTES) return NULL;
    pdf_document_statics *statics = get_factory(RuntimeClass_Windows_Data_Pdf_PdfDocument, &pdf_document_statics_id);
    random_access_stream *stream = statics ? create_memory_stream() : NULL;
    load_operation *op = NULL;
    pdf_document *document = NULL;
    boolean is_protected = FALSE;
    UINT32 page_count = 0;
    BOOL ok = FALSE;
    if (stream && write_stream(stream, bytes, count) && SUCCEEDED(CALL(statics, LoadFromStreamAsync, stream, &op)) && op) {
        document = wait_load(op);
        if (document && SUCCEEDED(CALL(document, get_IsPasswordProtected, &is_protected)) && !is_protected
            && SUCCEEDED(CALL(document, get_PageCount, &page_count)) && page_count > 0 && page_count <= MAXIMUM_PDF_PAGES) {
            ok = TRUE;
        }
    }
    RELEASE(op);
    RELEASE(statics);
    if (ok) {
        document_windows_pdf *wrapper = calloc(1, sizeof(*wrapper));
        if (wrapper) {
            wrapper->document = document;
            wrapper->stream = stream;
            wrapper->page_count = page_count;
            return wrapper;
        }
    }
    close_and_release(document);
    close_and_release(stream);
    return NULL;
}

int32_t document_windows_pdf_page_count(const document_windows_pdf *doc) {
    return doc ? (int32_t)doc->page_count : 0;
}

static double dip_to_point(float dip) {
    if (!isfinite(dip) || dip <= 0.0f) return 0.0;
    double points = (double)dip * 0.75;
    double rounded = floor(points + 0.5);
    double tolerance = rounded * 1e-6;
    if (tolerance < 1e-5) tolerance = 1e-5;
    return fabs(points - rounded) <= tolerance ? rounded : points;
}

int32_t document_windows_pdf_page_size(const document_windows_pdf *doc, int32_t page_index, double *width, double *height) {
    if (!doc || !width || !height || page_index < 0 || (uint32_t)page_index >= doc->page_count) return 0;
    pdf_page *page = NULL;
    struct __x_ABI_CWindows_CFoundation_CSize size = { 0 };
    BOOL ok = SUCCEEDED(CALL(doc->document, GetPage, (UINT32)page_index, &page)) && page && SUCCEEDED(CALL(page, get_Size, &size));
    if (ok) {
        *width = dip_to_point(size.Width);
        *height = dip_to_point(size.Height);
    }
    close_and_release(page);
    return ok ? 1 : 0;
}

static uint8_t *draw_page(pdf_page *page, GUID bmp_id, uint32_t width, uint32_t height, uint32_t *bytes) {
    pdf_render_options *options = activate_object(RuntimeClass_Windows_Data_Pdf_PdfPageRenderOptions, &pdf_render_options_id);
    random_access_stream *stream = options ? create_memory_stream() : NULL;
    async_action *op = NULL;
    UINT64 size = 0;
    uint8_t *bmp = NULL;
    struct __x_ABI_CWindows_CUI_CColor white = { 255, 255, 255, 255 };
    if (options && stream
        && SUCCEEDED(CALL(options, put_DestinationWidth, width))
        && SUCCEEDED(CALL(options, put_DestinationHeight, height))
        && SUCCEEDED(CALL(options, put_BackgroundColor, white))
        && SUCCEEDED(CALL(options, put_BitmapEncoderId, bmp_id))
        && SUCCEEDED(CALL(page, RenderWithOptionsToStreamAsync, stream, options, &op)) && op
        && wait_action(op)
        && SUCCEEDED(CALL(stream, get_Size, &size)) && size >= 54u && size <= MAXIMUM_BMP_BYTES) {
        bmp = read_stream(stream, (uint32_t)size);
        *bytes = (uint32_t)size;
    }
    RELEASE(op);
    close_and_release(stream);
    RELEASE(options);
    return bmp;
}

static BOOL fit_to_screen_scale(pdf_page *page, GUID bmp_id, uint32_t *width, uint32_t *height) {
    uint32_t trial_width = *width / TRIAL_DIVISOR + 1u, trial_height = *height / TRIAL_DIVISOR + 1u, bytes = 0;
    uint8_t *bmp = draw_page(page, bmp_id, trial_width, trial_height, &bytes);
    if (!bmp) return FALSE;
    uint32_t drawn_width = read_u32_le(bmp + 18);
    free(bmp);
    if (drawn_width <= trial_width || drawn_width > MAXIMUM_RENDER_SIDE) return drawn_width == trial_width;
    *width = (uint32_t)(((uint64_t)*width * trial_width + drawn_width - 1u) / drawn_width) + 1u;
    *height = (uint32_t)(((uint64_t)*height * trial_width + drawn_width - 1u) / drawn_width) + 1u;
    return TRUE;
}

int32_t document_windows_pdf_render_bgra(const document_windows_pdf *doc, int32_t page_index, int32_t width, int32_t height, uint8_t *output, uint32_t output_bytes) {
    if (!doc || !output || page_index < 0 || (uint32_t)page_index >= doc->page_count) return 0;
    if (width <= 0 || height <= 0 || width > MAXIMUM_RENDER_SIDE || height > MAXIMUM_RENDER_SIDE) return 0;
    if ((uint64_t)width * (uint64_t)height * 4u != (uint64_t)output_bytes) return 0;
    GUID bmp_id = { 0 };
    if (!get_bmp_encoder_id(&bmp_id)) return 0;
    pdf_page *page = NULL;
    int32_t ok = 0;
    if (SUCCEEDED(CALL(doc->document, GetPage, (UINT32)page_index, &page)) && page) {
        uint32_t drawn_width = (uint32_t)width, drawn_height = (uint32_t)height, bytes = 0;
        if (output_bytes / 4u <= MAXIMUM_DIRECT_PIXELS || fit_to_screen_scale(page, bmp_id, &drawn_width, &drawn_height)) {
            uint8_t *bmp = draw_page(page, bmp_id, drawn_width, drawn_height, &bytes);
            ok = document_windows_pdf_bitmap_bgra(bmp, bytes, width, height, output);
            free(bmp);
        }
    }
    close_and_release(page);
    return ok;
}

void document_windows_pdf_close(document_windows_pdf *doc) {
    if (!doc) return;
    close_and_release(doc->document);
    close_and_release(doc->stream);
    free(doc);
}
#endif

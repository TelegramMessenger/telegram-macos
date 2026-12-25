#include "PlatformWindowsTextNative.h"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <objidl.h>
#include <roapi.h>
#include <stdlib.h>
#include <string.h>
#include <winstring.h>
#include <windows.globalization.h>
#include <windows.graphics.imaging.h>
#include <windows.media.ocr.h>
#include <windows.storage.streams.h>
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "runtimeobject.lib")

#define CALL(object, method, ...) (object)->lpVtbl->method((object), ##__VA_ARGS__)
#define RELEASE(object) do { if (object) CALL(object, Release); } while (0)

#define MAXIMUM_LINES 4096u
#define MAXIMUM_WORDS 65536
#define MAXIMUM_WORD_UNITS 1024u

typedef __x_ABI_CWindows_CMedia_COcr_CIOcrEngineStatics engine_statics;
typedef __x_ABI_CWindows_CMedia_COcr_CIOcrEngine text_engine;
typedef __x_ABI_CWindows_CMedia_COcr_CIOcrResult text_result;
typedef __x_ABI_CWindows_CMedia_COcr_CIOcrLine text_line;
typedef __x_ABI_CWindows_CMedia_COcr_CIOcrWord text_word;
typedef __x_ABI_CWindows_CGlobalization_CILanguage text_language;
typedef __x_ABI_CWindows_CGlobalization_CILanguageFactory language_factory;
typedef __x_ABI_CWindows_CStorage_CStreams_CIBuffer byte_buffer;
typedef __x_ABI_CWindows_CStorage_CStreams_CIBufferFactory buffer_factory;
typedef __x_ABI_CWindows_CGraphics_CImaging_CISoftwareBitmap software_bitmap;
typedef __x_ABI_CWindows_CGraphics_CImaging_CISoftwareBitmapStatics bitmap_statics;
typedef __FIAsyncOperation_1_Windows__CMedia__COcr__COcrResult reading;
typedef __FIAsyncOperationCompletedHandler_1_Windows__CMedia__COcr__COcrResult completed_handler;
typedef __FIAsyncOperationCompletedHandler_1_Windows__CMedia__COcr__COcrResultVtbl completed_handler_table;

typedef struct byte_access byte_access;
typedef struct {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(byte_access *, REFIID, void **);
    ULONG (STDMETHODCALLTYPE *AddRef)(byte_access *);
    ULONG (STDMETHODCALLTYPE *Release)(byte_access *);
    HRESULT (STDMETHODCALLTYPE *Buffer)(byte_access *, BYTE **);
} byte_access_table;
struct byte_access { const byte_access_table *lpVtbl; };

static const IID engine_statics_id = { 0x5bffa85a, 0x3384, 0x3540, { 0x99, 0x40, 0x69, 0x91, 0x20, 0xd4, 0x28, 0xa8 } };
static const IID language_factory_id = { 0x9b0252ac, 0x0c27, 0x44f8, { 0xb7, 0x92, 0x97, 0x93, 0xfb, 0x66, 0xc6, 0x3e } };
static const IID buffer_factory_id = { 0x71af914d, 0xc10f, 0x484b, { 0xbc, 0x50, 0x14, 0xbc, 0x62, 0x3b, 0x3a, 0x27 } };
static const IID bitmap_statics_id = { 0xdf0385db, 0x672f, 0x4a9d, { 0x80, 0x6e, 0xc2, 0x44, 0x2f, 0x34, 0x3e, 0x86 } };
static const IID byte_access_id = { 0x905a0fef, 0xbc53, 0x11df, { 0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda } };
static const IID completed_handler_id = { 0x989c1371, 0x444a, 0x5e7e, { 0xb1, 0x97, 0x9e, 0xaa, 0xf9, 0xd2, 0x82, 0x9a } };
static const IID agile_object_id = { 0x94ea2b94, 0xe9cc, 0x49e0, { 0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90 } };
static const IID unknown_id = { 0x00000000, 0x0000, 0x0000, { 0xc0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46 } };

typedef struct {
    platform_windows_text_place place;
    HSTRING text;
} found_word;

struct platform_windows_text_page {
    double angle;
    int32_t count;
    int32_t capacity;
    found_word *words;
};

typedef struct {
    completed_handler handler;
    volatile LONG references;
    HANDLE done;
} completion;

static BOOL CALLBACK start_runtime(PINIT_ONCE once, void *parameter, void **context) {
    CO_MTA_USAGE_COOKIE cookie;
    (void)once;
    (void)parameter;
    (void)context;
    return SUCCEEDED(CoIncrementMTAUsage(&cookie));
}

static void *factory(const wchar_t *name, REFIID identifier) {
    static INIT_ONCE runtime = INIT_ONCE_STATIC_INIT;
    HSTRING text = NULL;
    void *result = NULL;
    if (!InitOnceExecuteOnce(&runtime, start_runtime, NULL, NULL)) return NULL;
    if (SUCCEEDED(WindowsCreateString(name, (UINT32)wcslen(name), &text)) && FAILED(RoGetActivationFactory(text, identifier, &result))) result = NULL;
    WindowsDeleteString(text);
    return result;
}

static HRESULT STDMETHODCALLTYPE completion_query(completed_handler *handler, REFIID identifier, void **object) {
    if (!object) return E_POINTER;
    *object = NULL;
    if (!IsEqualIID(identifier, &unknown_id) && !IsEqualIID(identifier, &agile_object_id) && !IsEqualIID(identifier, &completed_handler_id)) return E_NOINTERFACE;
    CALL(handler, AddRef);
    *object = handler;
    return S_OK;
}

static ULONG STDMETHODCALLTYPE completion_retain(completed_handler *handler) {
    return (ULONG)InterlockedIncrement(&((completion *)handler)->references);
}

static ULONG STDMETHODCALLTYPE completion_release(completed_handler *handler) {
    completion *waiting = (completion *)handler;
    LONG left = InterlockedDecrement(&waiting->references);
    if (!left) {
        CloseHandle(waiting->done);
        free(waiting);
    }
    return (ULONG)left;
}

static HRESULT STDMETHODCALLTYPE completion_invoke(completed_handler *handler, reading *operation, AsyncStatus status) {
    (void)operation;
    (void)status;
    SetEvent(((completion *)handler)->done);
    return S_OK;
}

static completed_handler_table completion_table = { completion_query, completion_retain, completion_release, completion_invoke };

static completion *create_completion(void) {
    completion *waiting = calloc(1, sizeof(*waiting));
    if (!waiting) return NULL;
    waiting->handler.lpVtbl = &completion_table;
    waiting->references = 1;
    waiting->done = CreateEventW(NULL, TRUE, FALSE, NULL);
    if (waiting->done) return waiting;
    free(waiting);
    return NULL;
}

static text_result *wait_for(reading *operation) {
    text_result *result = NULL;
    completion *waiting = create_completion();
    if (!waiting) return NULL;
    if (SUCCEEDED(CALL(operation, put_Completed, &waiting->handler)) && WaitForSingleObject(waiting->done, INFINITE) == WAIT_OBJECT_0
        && FAILED(CALL(operation, GetResults, &result))) result = NULL;
    CALL(&waiting->handler, Release);
    return result;
}

static int32_t copy_text(HSTRING text, uint16_t *units, int32_t capacity) {
    UINT32 length = 0;
    const wchar_t *source = WindowsGetStringRawBuffer(text, &length);
    if (!units || capacity <= 0 || !length || length > (UINT32)capacity) return 0;
    memcpy(units, source, length * sizeof(*units));
    return (int32_t)length;
}

static HSTRING tag_of(text_language *language) {
    HSTRING tag = NULL;
    if (!language || FAILED(CALL(language, get_LanguageTag, &tag))) return NULL;
    return tag;
}

static text_language *preferred_language(engine_statics *engines) {
    text_engine *engine = NULL;
    text_language *language = NULL;
    if (SUCCEEDED(CALL(engines, TryCreateFromUserProfileLanguages, &engine)) && engine
        && FAILED(CALL(engine, get_RecognizerLanguage, &language))) language = NULL;
    RELEASE(engine);
    return language;
}

static text_language *installed_language(engine_statics *engines, uint32_t index) {
    __FIVectorView_1_Windows__CGlobalization__CLanguage *languages = NULL;
    text_language *language = NULL;
    unsigned int count = 0;
    if (SUCCEEDED(CALL(engines, get_AvailableRecognizerLanguages, &languages)) && languages && SUCCEEDED(CALL(languages, get_Size, &count))
        && index < count && FAILED(CALL(languages, GetAt, index, &language))) language = NULL;
    RELEASE(languages);
    return language;
}

int32_t platform_windows_text_language(int32_t index, uint16_t *units, int32_t capacity) {
    engine_statics *engines = index < 0 ? NULL : factory(RuntimeClass_Windows_Media_Ocr_OcrEngine, &engine_statics_id);
    if (!engines) return 0;
    text_language *language = index ? installed_language(engines, (uint32_t)index - 1) : preferred_language(engines);
    if (!language && !index) language = installed_language(engines, 0);
    HSTRING tag = tag_of(language);
    int32_t length = copy_text(tag, units, capacity);
    WindowsDeleteString(tag);
    RELEASE(language);
    RELEASE(engines);
    return length;
}

int32_t platform_windows_text_maximum_side(void) {
    engine_statics *engines = factory(RuntimeClass_Windows_Media_Ocr_OcrEngine, &engine_statics_id);
    UINT32 side = 0;
    if (!engines || FAILED(CALL(engines, get_MaxImageDimension, &side)) || side > INT32_MAX) side = 0;
    RELEASE(engines);
    return (int32_t)side;
}

static text_engine *open_engine(engine_statics *engines, const uint16_t *name, int32_t length) {
    language_factory *languages = factory(RuntimeClass_Windows_Globalization_Language, &language_factory_id);
    text_language *language = NULL;
    text_engine *engine = NULL;
    HSTRING tag = NULL;
    if (languages && SUCCEEDED(WindowsCreateString((const wchar_t *)name, (UINT32)length, &tag)) && SUCCEEDED(CALL(languages, CreateLanguage, tag, &language))
        && language && FAILED(CALL(engines, TryCreateFromLanguage, language, &engine))) engine = NULL;
    WindowsDeleteString(tag);
    RELEASE(language);
    RELEASE(languages);
    return engine;
}

static byte_buffer *copy_bytes(const uint8_t *bytes, uint32_t count) {
    buffer_factory *buffers = factory(RuntimeClass_Windows_Storage_Streams_Buffer, &buffer_factory_id);
    byte_buffer *buffer = NULL;
    byte_access *access = NULL;
    BYTE *target = NULL;
    BOOL copied = FALSE;
    if (buffers && SUCCEEDED(CALL(buffers, Create, count, &buffer)) && buffer && SUCCEEDED(CALL(buffer, QueryInterface, &byte_access_id, (void **)&access))
        && SUCCEEDED(CALL(access, Buffer, &target)) && target) {
        memcpy(target, bytes, count);
        copied = SUCCEEDED(CALL(buffer, put_Length, count));
    }
    RELEASE(access);
    RELEASE(buffers);
    if (copied) return buffer;
    RELEASE(buffer);
    return NULL;
}

static software_bitmap *open_bitmap(const uint8_t *gray, uint32_t count, int32_t width, int32_t height) {
    bitmap_statics *bitmaps = factory(RuntimeClass_Windows_Graphics_Imaging_SoftwareBitmap, &bitmap_statics_id);
    byte_buffer *buffer = bitmaps ? copy_bytes(gray, count) : NULL;
    software_bitmap *bitmap = NULL;
    if (buffer && FAILED(CALL(bitmaps, CreateCopyFromBuffer, buffer, BitmapPixelFormat_Gray8, width, height, &bitmap))) bitmap = NULL;
    RELEASE(buffer);
    RELEASE(bitmaps);
    return bitmap;
}

static BOOL add_word(platform_windows_text_page *page, int32_t line, text_word *word) {
    struct __x_ABI_CWindows_CFoundation_CRect frame = { 0 };
    HSTRING text = NULL;
    if (FAILED(CALL(word, get_BoundingRect, &frame)) || FAILED(CALL(word, get_Text, &text))) return FALSE;
    UINT32 length = WindowsGetStringLen(text);
    if (!length || length > MAXIMUM_WORD_UNITS) {
        WindowsDeleteString(text);
        return TRUE;
    }
    if (page->count == page->capacity) {
        int32_t capacity = page->capacity ? page->capacity * 2 : 64;
        found_word *words = realloc(page->words, (size_t)capacity * sizeof(*words));
        if (!words) {
            WindowsDeleteString(text);
            return FALSE;
        }
        page->words = words;
        page->capacity = capacity;
    }
    page->words[page->count++] = (found_word){ { line, frame.X, frame.Y, frame.Width, frame.Height }, text };
    return TRUE;
}

static BOOL add_line(platform_windows_text_page *page, int32_t index, text_line *line) {
    __FIVectorView_1_Windows__CMedia__COcr__COcrWord *words = NULL;
    unsigned int count = 0;
    BOOL added = SUCCEEDED(CALL(line, get_Words, &words)) && words && SUCCEEDED(CALL(words, get_Size, &count));
    for (unsigned int position = 0; added && position < count && page->count < MAXIMUM_WORDS; position++) {
        text_word *word = NULL;
        added = SUCCEEDED(CALL(words, GetAt, position, &word)) && word && add_word(page, index, word);
        RELEASE(word);
    }
    RELEASE(words);
    return added;
}

static BOOL add_lines(platform_windows_text_page *page, text_result *result) {
    __FIVectorView_1_Windows__CMedia__COcr__COcrLine *lines = NULL;
    __FIReference_1_double *angle = NULL;
    unsigned int count = 0;
    if (SUCCEEDED(CALL(result, get_TextAngle, &angle)) && angle && FAILED(CALL(angle, get_Value, &page->angle))) page->angle = 0;
    BOOL added = SUCCEEDED(CALL(result, get_Lines, &lines)) && lines && SUCCEEDED(CALL(lines, get_Size, &count));
    for (unsigned int index = 0; added && index < min(count, MAXIMUM_LINES); index++) {
        text_line *line = NULL;
        added = SUCCEEDED(CALL(lines, GetAt, index, &line)) && line && add_line(page, (int32_t)index, line);
        RELEASE(line);
    }
    RELEASE(angle);
    RELEASE(lines);
    return added;
}

platform_windows_text_page *platform_windows_text_read(const uint16_t *language, int32_t language_length, const uint8_t *gray, int64_t count, int32_t width, int32_t height) {
    int32_t side = platform_windows_text_maximum_side();
    if (!language || language_length <= 0 || !gray || width <= 0 || height <= 0 || width > side || height > side || (int64_t)width * height != count || count > UINT32_MAX) return NULL;
    engine_statics *engines = factory(RuntimeClass_Windows_Media_Ocr_OcrEngine, &engine_statics_id);
    text_engine *engine = engines ? open_engine(engines, language, language_length) : NULL;
    software_bitmap *bitmap = engine ? open_bitmap(gray, (uint32_t)count, width, height) : NULL;
    reading *operation = NULL;
    text_result *result = bitmap && SUCCEEDED(CALL(engine, RecognizeAsync, bitmap, &operation)) && operation ? wait_for(operation) : NULL;
    platform_windows_text_page *page = result ? calloc(1, sizeof(*page)) : NULL;
    if (page && !add_lines(page, result)) {
        platform_windows_text_close(page);
        page = NULL;
    }
    RELEASE(result);
    RELEASE(operation);
    RELEASE(bitmap);
    RELEASE(engine);
    RELEASE(engines);
    return page;
}

double platform_windows_text_angle(const platform_windows_text_page *page) { return page ? page->angle : 0; }

int32_t platform_windows_text_word_count(const platform_windows_text_page *page) { return page ? page->count : 0; }

int32_t platform_windows_text_word(const platform_windows_text_page *page, int32_t index, platform_windows_text_place *place, uint16_t *units, int32_t capacity) {
    if (!page || !place || index < 0 || index >= page->count) return 0;
    *place = page->words[index].place;
    return copy_text(page->words[index].text, units, capacity);
}

void platform_windows_text_close(platform_windows_text_page *page) {
    if (!page) return;
    for (int32_t index = 0; index < page->count; index++) WindowsDeleteString(page->words[index].text);
    free(page->words);
    free(page);
}
#endif

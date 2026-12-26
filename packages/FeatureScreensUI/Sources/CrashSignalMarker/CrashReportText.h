#ifndef CrashReportText_h
#define CrashReportText_h

#include "CrashMarkerText.h"
#include <string.h>

enum {
    imageCapacity = 512,
    threadCapacity = 512,
    crashedThreadFrames = 256,
    otherThreadFrames = 64,
    threadTextLimit = 24 << 10,
    reportCapacity = 1 << 20,
    otherThreadsMilliseconds = 1500,
    reportMilliseconds = 3000,
};

#if defined(_M_ARM64) || defined(__aarch64__)
#define crashArchitecture "arm64"
#else
#define crashArchitecture "x86_64"
#endif

typedef struct {
    unsigned long long base, size;
    unsigned char identifier[16];
    CrashCharacter name[64];
    CrashImageDetails details;
} CrashImage;

static struct {
    unsigned long thread, code;
    unsigned long long information[2];
    int informationCount;
    CrashContext context;
    char signalName[16], queue[512];
} request;

static char reportBeginning[8 << 10];
static char reportText[reportCapacity];
static size_t reportLength;
static CrashImage images[imageCapacity];
static size_t imageCount;

static void collectImages(void);
static int holdsCode(const CrashImage *image, unsigned long long address);
static void addImageDetails(const CrashImage *image);
static size_t readThreadName(CrashThread thread, const CrashCharacter **name);
static unsigned long long programCounter(const CrashContext *context);
static int unwindFrame(CrashContext *context, int isFirst);
static void addOtherThreads(void);
static void addCurrentTime(void);
static int writeReportText(CrashReportFile file);

static void addText(const char *text) {
    size_t length = strlen(text);
    if (length <= sizeof(reportText) - reportLength) {
        memcpy(reportText + reportLength, text, length);
        reportLength += length;
    }
}

static void addNumber(const char *key, long long value) {
    char digits[32];
    digits[appendCrashNumber(digits, 0, value)] = 0;
    addText(key);
    addText(digits);
}

static void addHexadecimal(unsigned long long value, int digits) {
    char text[17];
    for (int i = 0; i < digits; i++) {
        text[i] = "0123456789abcdef"[value >> 4 * (digits - 1 - i) & 15];
    }
    text[digits] = 0;
    addText(text);
}

static void addCharacter(unsigned character) {
    char text[2] = { (char)character, 0 };
    if (character < 0x20 || (character >= 0xd800 && character < 0xe000)) {
        addText("?");
    } else if (character > 0x7e || character == '"' || character == '\\') {
        addText("\\u");
        addHexadecimal(character, 4);
    } else {
        addText(text);
    }
}

static void addPadded(int value, int digits, const char *after) {
    char text[5];
    for (int i = digits - 1; i >= 0; i--) {
        text[i] = (char)('0' + value % 10);
        value /= 10;
    }
    text[digits] = 0;
    addText(text);
    addText(after);
}

static void addTime(int year, int month, int day, int hour, int minute, int second, int millisecond) {
    addPadded(year, 4, "-");
    addPadded(month, 2, "-");
    addPadded(day, 2, " ");
    addPadded(hour, 2, ":");
    addPadded(minute, 2, ":");
    addPadded(second, 2, ".");
    addPadded(millisecond, 3, " +0000");
}

static size_t findImage(unsigned long long address) {
    size_t index = 0;
    while (index < imageCount && !holdsCode(&images[index], address)) {
        index++;
    }
    return index;
}

static void addImages(void) {
    addText(",\"usedImages\":[");
    for (size_t i = 0; i < imageCount; i++) {
        const CrashImage *image = &images[i];
        addNumber("{\"source\":\"P\",\"arch\":\"" crashArchitecture "\",\"base\":", (long long)image->base);
        addNumber(",\"size\":", (long long)image->size);
        addImageDetails(image);
        addText(",\"uuid\":\"");
        for (int byte = 0; byte < 16; byte++) {
            addText(byte == 4 || byte == 6 || byte == 8 || byte == 10 ? "-" : "");
            addHexadecimal(image->identifier[byte], 2);
        }
        addText("\",\"name\":\"");
        for (size_t character = 0; image->name[character] != 0; character++) {
            addCharacter(image->name[character]);
        }
        addText("\"},");
    }
    addText("{\"source\":\"A\",\"base\":0,\"size\":0,\"uuid\":\"00000000-0000-0000-0000-000000000000\"}]");
}

static void addFrame(unsigned long long address) {
    size_t index = findImage(address);
    addNumber("{\"imageIndex\":", (long long)index);
    addNumber(",\"imageOffset\":", (long long)(address - (index < imageCount ? images[index].base : 0)));
    addText("}");
}

static void addThread(unsigned long identifier, CrashThread thread, CrashContext *context, int frames) {
    const CrashCharacter *name = NULL;
    size_t length = readThreadName(thread, &name);
    addNumber("{\"id\":", identifier);
    if (length > 0) {
        addText(",\"name\":\"");
        for (size_t i = 0; i < length && i < 64; i++) {
            addCharacter(name[i]);
        }
        addText("\"");
    }
    if (identifier == request.thread) {
        addText(",\"triggered\":true,\"queue\":\"");
        for (size_t i = 0; request.queue[i] != 0; i++) {
            addCharacter((unsigned char)request.queue[i]);
        }
        addText("\"");
    }
    addText(",\"frames\":[");
    for (int i = 0; i < frames; i++) {
        addText(i > 0 ? "," : "");
        addFrame(programCounter(context));
        if (i + 1 == frames || !unwindFrame(context, i == 0)) {
            break;
        }
    }
    addText("]}");
}

static void addException(void) {
    addText(",\"captureTime\":\"");
    addCurrentTime();
    addText("\",\"exception\":{\"signal\":\"");
    addText(request.signalName);
    addText("\",\"type\":\"0x");
    addHexadecimal(request.code, 8);
    addText("\",\"codes\":\"");
    for (int i = 0; i < request.informationCount; i++) {
        addText(i > 0 ? ", 0x" : "0x");
        addHexadecimal(request.information[i], 16);
    }
    addText("\"}");
}

static int saveReport(CrashReportFile file) {
    size_t length = reportLength;
    addText("]}");
    int isWhole = writeReportText(file);
    reportLength = length;
    return isWhole;
}

static void writeReport(CrashReportFile file, CrashThread thread) {
    collectImages();
    addText(reportBeginning);
    addException();
    addImages();
    addText(",\"faultingThread\":0,\"threads\":[");
    size_t start = reportLength;
    addThread(request.thread, thread, &request.context, 1);
    saveReport(file);
    reportLength = start;
    addThread(request.thread, thread, &request.context, crashedThreadFrames);
    size_t length = reportLength;
    if (saveReport(file)) {
        addOtherThreads();
        if (!saveReport(file)) {
            reportLength = length;
            saveReport(file);
        }
    }
}

#endif

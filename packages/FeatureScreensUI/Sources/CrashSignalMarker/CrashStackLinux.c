#if defined(__linux__)
#define _GNU_SOURCE
#include "CrashStackLinux.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <sys/uio.h>
#include <unistd.h>

typedef struct {
    const unsigned char *bytes;
    uint64_t address;
    size_t position, end;
    int isCut, isBroken;
} Reader;

typedef struct {
    enum { sameValue, savedAtOffset, offsetValue, savedInRegister, undefinedValue, unknownValue } kind;
    int64_t value;
} Rule;

typedef struct {
    Rule rules[crashRegisterCount];
    uint64_t frameRegister;
    int64_t frameOffset;
} Row;

typedef struct {
    uint64_t start, size, codeUnit;
    int64_t dataUnit;
    Reader common, own;
} Entry;

static int memoryPipe[2] = { -1, -1 };
static int isPipeNeeded;

int prepareCrashMemory(void) { return pipe2(memoryPipe, O_CLOEXEC | O_NONBLOCK) == 0; }

static int readThroughPipe(char *result, uint64_t address, size_t size) {
    while (size > 0) {
        ssize_t count = write(memoryPipe[1], (const void *)address, size < 512 ? size : 512);
        if (count <= 0 || read(memoryPipe[0], result, (size_t)count) != count) {
            return 0;
        }
        result += count;
        address += (uint64_t)count;
        size -= (size_t)count;
    }
    return 1;
}

int readCrashMemory(void *result, uint64_t address, size_t size) {
    struct iovec local = { result, size }, remote = { (void *)address, size };
    if (!isPipeNeeded && process_vm_readv(getpid(), &local, 1, &remote, 1, 0) == (ssize_t)size) {
        return 1;
    }
    isPipeNeeded = isPipeNeeded || errno == ENOSYS || errno == EPERM;
    return isPipeNeeded && readThroughPipe(result, address, size);
}

void readCrashRegisters(CrashRegisters *registers, const mcontext_t *context) {
#if defined(__aarch64__)
    memcpy(registers->values, context->regs, sizeof(context->regs));
    registers->values[stackPointer] = context->sp;
    registers->values[programCounterRegister] = context->pc;
#else
    static const unsigned char order[] = { REG_RAX, REG_RDX, REG_RCX, REG_RBX, REG_RSI, REG_RDI, REG_RBP, REG_RSP, REG_R8, REG_R9, REG_R10, REG_R11, REG_R12, REG_R13, REG_R14, REG_R15, REG_RIP };
    for (int i = 0; i < crashRegisterCount; i++) {
        registers->values[i] = (uint64_t)context->gregs[order[i]];
    }
#endif
    registers->isExact = 1;
}

static uint64_t readNumber(Reader *reader, size_t size) {
    uint64_t value = 0;
    if (reader->isBroken || size > sizeof(value) || size > reader->end - reader->position) {
        reader->isBroken = 1;
        return 0;
    }
    memcpy(&value, reader->bytes + reader->position, size);
    reader->position += size;
    return value;
}

static uint64_t readVariable(Reader *reader, int isSigned) {
    uint64_t value = 0, byte = 0x80;
    int shift = 0;
    while (byte & 0x80 && !reader->isBroken) {
        byte = readNumber(reader, 1);
        value |= shift < 64 ? (byte & 0x7f) << shift : 0;
        shift += 7;
    }
    return isSigned && byte & 0x40 && shift < 64 ? value | ~0ULL << shift : value;
}

static int64_t readOffset(Reader *reader, const Entry *entry, int isSigned) { return (int64_t)(readVariable(reader, isSigned) * (uint64_t)entry->dataUnit); }

static uint64_t readPointer(Reader *reader, uint64_t encoding, int isLength) {
    uint64_t place = reader->address + reader->position, value;
    if ((encoding & 0x7) == 0x3) {
        value = readNumber(reader, 4);
        value = encoding & 0x8 ? (uint64_t)(int64_t)(int32_t)value : value;
    } else {
        value = readNumber(reader, 8);
    }
    return value + ((encoding & 0x70) == 0x10 && !isLength ? place : 0);
}

static void skip(Reader *reader, uint64_t size) {
    if (size > reader->end - reader->position) {
        reader->isBroken = 1;
    } else {
        reader->position += size;
    }
}

static Reader readRecord(uint64_t address, unsigned char *buffer, size_t capacity) {
    uint32_t length = 0;
    Reader reader = { buffer, address + sizeof(length), 0, 0, 0, 1 };
    if (readCrashMemory(&length, address, sizeof(length)) && length != 0 && length != UINT32_MAX) {
        reader.isCut = length > capacity;
        reader.end = reader.isCut ? capacity : length;
        reader.isBroken = !readCrashMemory(buffer, reader.address, reader.end);
    }
    return reader;
}

static int readEntry(Entry *entry, uint64_t address) {
    static unsigned char common[512], own[8 << 10];
    entry->own = readRecord(address, own, sizeof(own));
    uint64_t encoding = 0, distance = readNumber(&entry->own, 4);
    entry->common = readRecord(entry->own.address - distance, common, sizeof(common));
    Reader *reader = &entry->common;
    readNumber(reader, 4);
    uint64_t version = readNumber(reader, 1);
    const char *letters = (const char *)common + reader->position;
    size_t count = strnlen(letters, reader->end - reader->position);
    skip(reader, count + 1);
    entry->codeUnit = readVariable(reader, 0);
    entry->dataUnit = (int64_t)readVariable(reader, 1);
    uint64_t returnColumn = version == 1 ? readNumber(reader, 1) : readVariable(reader, 0);
    if (reader->isBroken || entry->own.isBroken || (version != 1 && version != 3) || returnColumn != returnAddress || (count > 0 && letters[0] != 'z')) {
        return 0;
    }
    if (count > 0) {
        uint64_t size = readVariable(reader, 0);
        Reader details = *reader;
        for (size_t i = 1; i < count; i++) {
            if (letters[i] == 'R') {
                encoding = readNumber(&details, 1);
            } else if (letters[i] == 'L') {
                readNumber(&details, 1);
            } else if (letters[i] == 'P') {
                readPointer(&details, readNumber(&details, 1), 1);
            }
        }
        skip(reader, size);
    }
    entry->start = readPointer(&entry->own, encoding, 0);
    entry->size = readPointer(&entry->own, encoding, 1);
    if (count > 0) {
        skip(&entry->own, readVariable(&entry->own, 0));
    }
    return !reader->isBroken && !entry->own.isBroken;
}

static int findEntry(Entry *entry, uint64_t table, uint64_t address) {
    struct { unsigned char version, pointer, count, order; int32_t frames; uint32_t entries; } header;
    struct { int32_t start, entry; } place;
    if (table == 0 || !readCrashMemory(&header, table, sizeof(header)) || header.version != 1 || header.count != 0x03 || header.order != 0x3b) {
        return 0;
    }
    uint32_t low = 0, high = header.entries;
    while (low < high) {
        uint32_t middle = low + (high - low) / 2;
        if (!readCrashMemory(&place, table + sizeof(header) + middle * sizeof(place), sizeof(place))) {
            return 0;
        }
        if (table + (uint64_t)(int64_t)place.start <= address) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    return low > 0 && readCrashMemory(&place, table + sizeof(header) + (low - 1) * sizeof(place), sizeof(place))
        && readEntry(entry, table + (uint64_t)(int64_t)place.entry) && address - entry->start < entry->size;
}

static void setRule(Row *row, uint64_t number, int kind, int64_t value) {
    if (number < crashRegisterCount) {
        row->rules[number] = (Rule){ kind, value };
    }
}

static int runEntry(const Entry *entry, Reader *reader, Row *row, const Row *first, uint64_t address) {
    static Row saved[8];
    size_t savedCount = 0;
    uint64_t place = entry->start;
    while (reader->position < reader->end && !reader->isBroken && place <= address) {
        uint64_t code = readNumber(reader, 1), low = code & 0x3f, number;
        if (code >> 6 == 1) {
            place += low * entry->codeUnit;
            continue;
        }
        if (code >> 6 == 2) {
            setRule(row, low, savedAtOffset, readOffset(reader, entry, 0));
            continue;
        }
        if (code >> 6 == 3 || code == 0x06) {
            number = code == 0x06 ? readVariable(reader, 0) : low;
            if (number < crashRegisterCount) {
                row->rules[number] = first->rules[number];
            }
            continue;
        }
        number = (code >= 0x05 && code <= 0x09) || code == 0x0c || code == 0x0d || (code >= 0x10 && code <= 0x12) || (code >= 0x14 && code <= 0x16) ? readVariable(reader, 0) : 0;
        switch (code) {
        case 0x00:
        case 0x2d:
            break;
        case 0x02:
        case 0x03:
        case 0x04:
            place += readNumber(reader, (size_t)1 << (code - 0x02)) * entry->codeUnit;
            break;
        case 0x05:
            setRule(row, number, savedAtOffset, readOffset(reader, entry, 0));
            break;
        case 0x07:
            setRule(row, number, undefinedValue, 0);
            break;
        case 0x08:
            setRule(row, number, sameValue, 0);
            break;
        case 0x09:
            setRule(row, number, savedInRegister, (int64_t)readVariable(reader, 0));
            break;
        case 0x0a:
        case 0x0b:
            if (code == 0x0a ? savedCount == sizeof(saved) / sizeof(saved[0]) : savedCount == 0) {
                return 0;
            }
            if (code == 0x0a) {
                saved[savedCount++] = *row;
            } else {
                *row = saved[--savedCount];
            }
            break;
        case 0x0c:
            row->frameRegister = number;
            row->frameOffset = (int64_t)readVariable(reader, 0);
            break;
        case 0x0d:
            row->frameRegister = number;
            break;
        case 0x0e:
            row->frameOffset = (int64_t)readVariable(reader, 0);
            break;
        case 0x0f:
            row->frameRegister = crashRegisterCount;
            skip(reader, readVariable(reader, 0));
            break;
        case 0x10:
        case 0x16:
            setRule(row, number, unknownValue, 0);
            skip(reader, readVariable(reader, 0));
            break;
        case 0x11:
            setRule(row, number, savedAtOffset, readOffset(reader, entry, 1));
            break;
        case 0x12:
            row->frameRegister = number;
            row->frameOffset = readOffset(reader, entry, 1);
            break;
        case 0x13:
            row->frameOffset = readOffset(reader, entry, 1);
            break;
        case 0x14:
            setRule(row, number, offsetValue, readOffset(reader, entry, 0));
            break;
        case 0x15:
            setRule(row, number, offsetValue, readOffset(reader, entry, 1));
            break;
        case 0x2e:
            readVariable(reader, 0);
            break;
        default:
            return 0;
        }
    }
    return !reader->isBroken && (place > address || !reader->isCut);
}

static int applyRow(CrashRegisters *registers, const Row *row) {
    const CrashRegisters before = *registers;
    if (row->frameRegister >= crashRegisterCount) {
        return 0;
    }
    uint64_t frame = before.values[row->frameRegister] + (uint64_t)row->frameOffset;
    registers->values[stackPointer] = frame;
    for (int i = 0; i < crashRegisterCount; i++) {
        Rule rule = row->rules[i];
        uint64_t *value = &registers->values[i];
        if (rule.kind == savedAtOffset && !readCrashMemory(value, frame + (uint64_t)rule.value, sizeof(*value))) {
            return 0;
        } else if (rule.kind == offsetValue) {
            *value = frame + (uint64_t)rule.value;
        } else if (rule.kind == savedInRegister) {
            *value = rule.value >= 0 && rule.value < crashRegisterCount ? before.values[rule.value] : 0;
        } else if (rule.kind == undefinedValue || rule.kind == unknownValue) {
            *value = 0;
        }
    }
    return frame > before.values[stackPointer] || (frame == before.values[stackPointer] && before.isExact);
}

static int followFramePointer(CrashRegisters *registers) {
    uint64_t frame = registers->values[framePointer], saved[2];
    if (frame < registers->values[stackPointer] || frame % sizeof(frame) != 0 || !readCrashMemory(saved, frame, sizeof(saved))) {
        return 0;
    }
    registers->values[framePointer] = saved[0];
    registers->values[returnAddress] = saved[1];
    registers->values[stackPointer] = frame + sizeof(saved);
    return 1;
}

static int leaveSignalHandler(CrashRegisters *registers) {
#if defined(__aarch64__)
    static const unsigned char call[] = { 0x68, 0x11, 0x80, 0xd2, 0x01, 0x00, 0x00, 0xd4 };
    const uint64_t context = registers->values[stackPointer] + sizeof(siginfo_t) + offsetof(ucontext_t, uc_mcontext);
#else
    static const unsigned char call[] = { 0x48, 0xc7, 0xc0, 0x0f, 0x00, 0x00, 0x00, 0x0f, 0x05 };
    const uint64_t context = registers->values[stackPointer] + offsetof(ucontext_t, uc_mcontext);
#endif
    unsigned char code[sizeof(call)];
#if defined(__aarch64__)
    struct { uint64_t fault, regs[31], sp, pc; } saved;
#else
    struct { gregset_t gregs; } saved;
#endif
    if (registers->isExact || !readCrashMemory(code, registers->values[programCounterRegister], sizeof(code)) || memcmp(code, call, sizeof(call)) != 0 || !readCrashMemory(&saved, context, sizeof(saved))) {
        return 0;
    }
    static mcontext_t interrupted;
    memcpy(&interrupted, &saved, sizeof(saved));
    readCrashRegisters(registers, &interrupted);
    return 1;
}

#if defined(__aarch64__)
static uint64_t withoutSignature(uint64_t address) {
    __asm__("mov x30, %0\n hint #7\n mov %0, x30" : "+r"(address) : : "x30");
    return address;
}
#endif

int unwindCrashFrame(CrashRegisters *registers, uint64_t unwindTable) {
    static Row row, first;
    Entry entry;
    uint64_t address = registers->values[programCounterRegister];
    unsigned char byte;
    if (leaveSignalHandler(registers)) {
        return registers->values[programCounterRegister] != 0;
    }
    if (registers->isExact && !readCrashMemory(&byte, address, 1)) {
#if !defined(__aarch64__)
        if (!readCrashMemory(&registers->values[returnAddress], registers->values[stackPointer], sizeof(uint64_t))) {
            return 0;
        }
        registers->values[stackPointer] += sizeof(uint64_t);
#endif
    } else {
        memset(&row, 0, sizeof(row));
        address -= registers->isExact ? 0 : 1;
        const CrashRegisters before = *registers;
        int isKnown = findEntry(&entry, unwindTable, address) && runEntry(&entry, &entry.common, &row, &row, entry.start);
        first = row;
        isKnown = isKnown && runEntry(&entry, &entry.own, &row, &first, address);
        if (isKnown && row.rules[returnAddress].kind == undefinedValue) {
            return 0;
        }
        if (!isKnown || !applyRow(registers, &row)) {
            *registers = before;
            if (!followFramePointer(registers)) {
                return 0;
            }
        }
    }
#if defined(__aarch64__)
    registers->values[programCounterRegister] = withoutSignature(registers->values[returnAddress]);
#endif
    registers->isExact = 0;
    return registers->values[programCounterRegister] != 0;
}
#endif

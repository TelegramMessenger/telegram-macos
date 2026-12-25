#ifndef TELEGRAM_UPDATE_DELTA_FILES_H
#define TELEGRAM_UPDATE_DELTA_FILES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

typedef enum : int32_t {
    DeltaDigestSHA1 = 1,
    DeltaDigestSHA256 = 2,
    DeltaDigestSHA512 = 3
} DeltaDigest;

typedef struct {
    int descriptor;
    mode_t mode;
    char name[64];
} DeltaTemporary;

void deltaFail(const char *message) __attribute__((noreturn));
void deltaStart(const char *name);
size_t deltaRead(uint8_t *bytes, size_t capacity);
void deltaWasRead(void);
bool deltaDigest(DeltaDigest style, const uint8_t *bytes, size_t offset, size_t length, uint8_t *output);

bool deltaHashSource(uint8_t *output);
bool deltaHashOutput(uint8_t *output);
bool deltaCopySource(const char *name);
int deltaOpenSource(const char *name);
int deltaOpenOutput(const char *name);
void deltaClose(int descriptor);
bool deltaRemoveOutput(const char *name);
bool deltaOutputIsWithinLimits(void);

int deltaParentFolder(int root, const char *relative, bool *missing);
void deltaWillWrite(const char *relative);
bool deltaRemove(int folder, const char *name);
bool deltaChangePermissions(int folder, const char *name, mode_t requested);
bool deltaExtractFile(int folder, const char *name, const uint8_t *bytes, size_t length, mode_t mode);
bool deltaExtractFolder(int folder, const char *name);
bool deltaExtractLink(int folder, const char *name, const char *target);

int deltaOpenFile(int folder, const char *name, size_t *size, mode_t *mode);
bool deltaReadFile(int descriptor, uint8_t *bytes, size_t length);
bool deltaBeginPatched(int folder, const char *name, mode_t sourceMode, DeltaTemporary *temporary);
bool deltaWrite(int descriptor, const uint8_t *bytes, size_t length);
bool deltaFinishPatched(int folder, const char *name, DeltaTemporary *temporary, bool isComplete);

#endif

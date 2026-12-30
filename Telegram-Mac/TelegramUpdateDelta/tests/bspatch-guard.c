/* A bound in front of the vendored bspatch.
 *
 * The patch is bytes that arrive over the network, and the bspatch.c that this
 * test links (from the Sparkle submodule) trusts the lengths in the patch: a
 * block length drives an fread/malloc pair without a check, so the difference
 * between "refused" and "heap overflow" is whatever the caller allows. These
 * guard tests say the helper refuses a broken or hostile patch. Check the
 * header and the control records here, walking the patch the same way bspatch
 * will but with overflow-checks, and call bspatch only when they pass. */

#include <bzlib.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

int bspatch(int argc, const char * const argv[]);

static bool readFully(FILE *file, void *buffer, size_t count)
{
    return fread(buffer, 1, count, file) == count;
}

/* bspatch reads each magnitude as little-endian bytes[0..7] with the sign in
   the top bit of bytes[7], exactly like its offtin. Reading it in unsigned
   64-bit first keeps a hostile magnitude from overflowing the signed shift. */
static int64_t signedValue(const unsigned char bytes[8])
{
    uint64_t magnitude = 0;
    for (int i = 7; i > 0; i--)
        magnitude = (magnitude << 8) | bytes[i];
    magnitude = (magnitude << 8) | bytes[0];
    bool negative = (bytes[7] & 0x80) != 0;
    if (negative)
        return -(int64_t)(magnitude & 0x7FFFFFFFFFFFFFFFULL);
    return (int64_t)magnitude;
}

typedef struct {
    FILE *file;
    BZFILE *bzip;
    bool compressed;
} Stream;

static bool openControl(Stream *stream, FILE *file, bool compressed)
{
    stream->file = file;
    stream->compressed = compressed;
    stream->bzip = NULL;
    if (!compressed)
        return fseeko(file, 32, SEEK_SET) == 0;
    if (fseeko(file, 32, SEEK_SET) != 0)
        return false;
    int error = 0;
    stream->bzip = BZ2_bzReadOpen(&error, file, 0, 0, NULL, 0);
    return stream->bzip != NULL && error == BZ_OK;
}

static void closeControl(Stream *stream)
{
    if (stream->bzip != NULL) {
        int error = 0;
        BZ2_bzReadClose(&error, stream->bzip);
    }
}

static bool readRecord(Stream *stream, int64_t *add, int64_t *copy, int64_t *seek)
{
    unsigned char record[24];
    if (stream->compressed) {
        int used = 0;
        while (used < (int)sizeof(record)) {
            int error = 0;
            int count = BZ2_bzRead(&error, stream->bzip, record + used, (int)sizeof(record) - used);
            if (count <= 0)
                return false;
            used += count;
        }
    } else if (!readFully(stream->file, record, sizeof(record))) {
        return false;
    }
    *add = signedValue(record);
    *copy = signedValue(record + 8);
    *seek = signedValue(record + 16);
    return true;
}

static bool safePatch(FILE *patch)
{
    unsigned char header[32];
    if (!readFully(patch, header, sizeof(header)))
        return false;
    bool compressed;
    if (memcmp(header, "BSDIFF40", 8) == 0)
        compressed = true;
    else if (memcmp(header, "BSDIFN40", 8) == 0)
        compressed = false;
    else
        return false;

    int64_t controlLength = signedValue(header + 8);
    int64_t diffLength = signedValue(header + 16);
    int64_t newSize = signedValue(header + 24);
    if (controlLength < 0 || diffLength < 0 || newSize < 0)
        return false;

    /* The three sections have to lie inside the patch file. bspatch computes
       32 + controlLength + diffLength in a signed offset and overflows. */
    uint64_t controlEnd = 32 + (uint64_t)controlLength;
    uint64_t diffEnd = controlEnd + (uint64_t)diffLength;
    if (diffEnd < controlEnd)
        return false;
    if (fseeko(patch, 0, SEEK_END) != 0)
        return false;
    off_t fileSize = ftello(patch);
    if (fileSize < 0 || (uint64_t)fileSize < diffEnd)
        return false;

    Stream control;
    if (!openControl(&control, patch, compressed)) {
        closeControl(&control);
        return false;
    }
    int64_t newPosition = 0;
    int64_t oldPosition = 0;
    while (newPosition < newSize) {
        int64_t add = 0, copy = 0, seek = 0;
        if (!readRecord(&control, &add, &copy, &seek)) {
            closeControl(&control);
            return false;
        }
        if (add < 0 || copy < 0) {
            closeControl(&control);
            return false;
        }
        if (newPosition > newSize - add || oldPosition > INT64_MAX - add) {
            closeControl(&control);
            return false;
        }
        newPosition += add;
        oldPosition += add;
        if (newPosition > newSize - copy) {
            closeControl(&control);
            return false;
        }
        newPosition += copy;
        if (seek < 0 ? oldPosition < INT64_MIN - seek : oldPosition > INT64_MAX - seek) {
            closeControl(&control);
            return false;
        }
        oldPosition += seek;
    }
    closeControl(&control);
    return true;
}

int main(int argc, const char * const argv[])
{
    if (argc != 4) {
        fprintf(stderr, "usage: bspatch-guard old new patch\n");
        return 2;
    }
    FILE *patch = fopen(argv[3], "rb");
    if (patch == NULL) {
        fprintf(stderr, "bspatch: open(%s)\n", argv[3]);
        return 1;
    }
    bool safe = safePatch(patch);
    fclose(patch);
    if (!safe) {
        fprintf(stderr, "bspatch: Corrupt patch\n");
        return 1;
    }
    const char *arguments[] = { "bspatch", argv[1], argv[2], argv[3] };
    return bspatch(4, arguments) == 0 ? 0 : 1;
}
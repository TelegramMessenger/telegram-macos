#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef int32_t (*MDInputRead)(void *, int64_t, uint8_t *, int32_t);
#include "MediaDecodeThumbnailInput.h"

typedef struct { uint8_t *bytes; size_t count; } Input;
static int32_t read_bytes(void *context, int64_t offset, uint8_t *bytes, int32_t count) {
    Input *input = context;
    assert(offset >= 0 && (uint64_t)offset <= input->count && count > 0 && count <= 65536);
    if (count > input->count - offset) count = (int32_t)(input->count - offset);
    memcpy(bytes, input->bytes + offset, count);
    return count;
}
int main(int argc, char **argv) {
    assert(argc == 2);
    FILE *file = fopen(argv[1], "rb");
    assert(file && fseek(file, 0, SEEK_END) == 0);
    Input source = {.count = (size_t)ftell(file)};
    source.bytes = malloc(source.count);
    rewind(file);
    assert(fread(source.bytes, 1, source.count, file) == source.count);
    fclose(file);
    MDThumbnailInput *input = thumbnail_input_create(&source, source.count, read_bytes);
    assert(input && input->metadataBytes <= MD_THUMBNAIL_METADATA_LIMIT && input->indexBytes <= MD_THUMBNAIL_INDEX_LIMIT);
    size_t moov = 0, metadataEnd = 0, media = 0;
    for (size_t offset = 0; offset + 8 <= source.count;) {
        uint32_t length = thumbnail_u32(source.bytes + offset);
        assert(length >= 8 && length <= source.count - offset);
        if (memcmp(source.bytes + offset + 4, "moov", 4) == 0) { moov = offset; metadataEnd = offset + length; }
        if (memcmp(source.bytes + offset + 4, "mdat", 4) == 0) media = offset + 8;
        offset += length;
    }
    assert(moov && metadataEnd && media);
    uint8_t bytes[1024];
    for (size_t offset = media; offset < source.count;) {
        int32_t amount = thumbnail_input_read(input, offset, bytes, sizeof(bytes));
        assert(amount > 0 && memcmp(bytes, source.bytes + offset, amount) == 0);
        offset += amount;
    }
    memset(source.bytes + moov + 8, 0xff, metadataEnd - moov - 8);
    assert(thumbnail_input_read(input, moov + 8, bytes, 8) == 8);
    assert(memcmp(bytes, source.bytes + moov + 8, 8) != 0);
    thumbnail_input_free(input);
    file = fopen(argv[1], "rb");
    assert(file && fread(source.bytes, 1, source.count, file) == source.count);
    fclose(file);
    uint32_t seed = 19;
    for (unsigned iteration = 0; iteration < 4096; iteration++) {
        seed = seed * 1664525 + 1013904223;
        size_t offset = moov + seed % (metadataEnd - moov - 4);
        uint8_t saved[4];
        memcpy(saved, source.bytes + offset, 4);
        memset(source.bytes + offset, iteration & 1 ? 0xff : 0, 4);
        input = thumbnail_input_create(&source, source.count, read_bytes);
        if (input) {
            assert(input->metadataBytes <= MD_THUMBNAIL_METADATA_LIMIT && input->indexBytes <= MD_THUMBNAIL_INDEX_LIMIT);
            thumbnail_input_free(input);
        }
        memcpy(source.bytes + offset, saved, 4);
    }
    free(source.bytes);
    puts("4096 metadata mutations, bounded snapshots, immutable metadata and unchanged media bytes passed");
    return 0;
}

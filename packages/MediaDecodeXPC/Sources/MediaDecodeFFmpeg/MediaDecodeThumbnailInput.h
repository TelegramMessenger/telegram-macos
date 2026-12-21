#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#define MD_THUMBNAIL_METADATA_LIMIT (4 * 1024 * 1024)
#define MD_THUMBNAIL_INDEX_LIMIT (32 * 1024 * 1024)
#define MD_THUMBNAIL_PACKET_LIMIT (16 * 1024 * 1024)
#define MD_BOX(a,b,c,d) ((uint32_t)(a) << 24 | (uint32_t)(b) << 16 | (uint32_t)(c) << 8 | (uint32_t)(d))

typedef struct {
    int64_t offset;
    uint32_t count;
    uint8_t *bytes;
} MDThumbnailRegion;

typedef struct {
    void *context;
    MDInputRead read;
    int64_t size;
    uint32_t metadataBytes;
    uint32_t indexBytes;
    uint32_t maximumPixels;
    uint64_t frameWorkingBytes;
    uint32_t maximumPacketBytes;
    uint32_t boxes;
    uint32_t count;
    int64_t cacheOffset;
    int32_t cacheCount;
    uint8_t cache[65536];
    MDThumbnailRegion regions[256];
} MDThumbnailInput;

static uint32_t thumbnail_u32(const uint8_t *bytes) {
    return (uint32_t)bytes[0] << 24 | (uint32_t)bytes[1] << 16 | (uint32_t)bytes[2] << 8 | bytes[3];
}

static uint64_t thumbnail_u64(const uint8_t *bytes) {
    return (uint64_t)thumbnail_u32(bytes) << 32 | thumbnail_u32(bytes + 4);
}

static bool thumbnail_charge(MDThumbnailInput *input, uint32_t count, uint32_t bytes) {
    if (count > (MD_THUMBNAIL_INDEX_LIMIT - input->indexBytes) / bytes) return false;
    input->indexBytes += count * bytes;
    return true;
}

static bool thumbnail_descriptors(const uint8_t *bytes, size_t count, unsigned depth) {
    if (depth > 4) return false;
    while (count) {
        uint8_t tag = *bytes++; count--;
        uint32_t length = 0;
        for (unsigned i = 0; ; i++) {
            if (!count || i == 4) return false;
            uint8_t value = *bytes++; count--;
            length = (length << 7) | (value & 0x7f);
            if (!(value & 0x80)) break;
        }
        if (length > count) return false;
        size_t header = 0;
        if (tag == 3) {
            if (length < 3) return false;
            uint8_t flags = bytes[2];
            header = 3 + ((flags & 0x80) ? 2 : 0);
            if (flags & 0x40) {
                if (header >= length) return false;
                header += 1 + bytes[header];
            }
            if (flags & 0x20) header += 2;
        } else if (tag == 4) header = 13;
        if (header && (header > length || !thumbnail_descriptors(bytes + header, length - header, depth + 1))) return false;
        bytes += length; count -= length;
    }
    return true;
}

static const uint8_t *thumbnail_child(const uint8_t *bytes, size_t *count, uint32_t wanted) {
    size_t remaining = *count;
    while (remaining >= 8) {
        uint64_t length = thumbnail_u32(bytes);
        uint32_t type = thumbnail_u32(bytes + 4);
        size_t header = 8;
        if (length == 1) {
            if (remaining < 16) return NULL;
            length = thumbnail_u64(bytes + 8);
            header = 16;
        } else if (!length) length = remaining;
        if (length < header || length > remaining) return NULL;
        if (type == wanted) { *count = (size_t)length - header; return bytes + header; }
        bytes += length; remaining -= length;
    }
    return NULL;
}

static bool thumbnail_boxes(MDThumbnailInput *input, uint8_t *bytes, size_t count, unsigned depth) {
    if (depth > 8) return false;
    while (count) {
        if (count == 4 && thumbnail_u32(bytes) == 0) return true;
        if (count < 8 || ++input->boxes > 4096) return false;
        uint64_t length = thumbnail_u32(bytes);
        uint32_t type = thumbnail_u32(bytes + 4);
        size_t header = 8;
        if (length == 1) {
            if (count < 16) return false;
            length = thumbnail_u64(bytes + 8);
            header = 16;
        } else if (length == 0) length = count;
        if (length < header || length > count) return false;
        uint8_t *data = bytes + header;
        size_t payload = (size_t)length - header;
        bool container = false;
        switch (type) {
            case MD_BOX('t','r','a','k'): {
                size_t childSize = payload;
                const uint8_t *child = thumbnail_child(data, &childSize, MD_BOX('m','d','i','a'));
                if (child) child = thumbnail_child(child, &childSize, MD_BOX('h','d','l','r'));
                if (child && childSize >= 12 && thumbnail_u32(child + 8) != MD_BOX('v','i','d','e')) {
                    memcpy(bytes + 4, "skip", 4);
                } else container = true;
                break;
            }
            case MD_BOX('m','o','o','v'):
            case MD_BOX('m','d','i','a'): case MD_BOX('m','i','n','f'):
            case MD_BOX('s','t','b','l'): case MD_BOX('e','d','t','s'):
            case MD_BOX('m','v','e','x'): case MD_BOX('m','o','o','f'):
            case MD_BOX('t','r','a','f'): case MD_BOX('w','a','v','e'):
                container = true;
                break;
            case MD_BOX('s','t','s','d'): {
                if (payload < 8 || thumbnail_u32(data + 4) > 16) return false;
                size_t offset = 8;
                for (uint32_t i = 0; i < thumbnail_u32(data + 4); i++) {
                    if (payload - offset < 8) return false;
                    uint32_t size = thumbnail_u32(data + offset);
                    uint32_t codec = thumbnail_u32(data + offset + 4);
                    if (size < 8 || size > payload - offset) return false;
                    switch (codec) {
                        case MD_BOX('a','v','c','1'): case MD_BOX('a','v','c','3'):
                        case MD_BOX('h','v','c','1'): case MD_BOX('h','e','v','1'):
                        case MD_BOX('m','p','4','v'): case MD_BOX('a','v','0','1'):
                        case MD_BOX('v','p','0','9'):
                        case MD_BOX('j','p','e','g'): case MD_BOX('m','j','p','a'):
                        case MD_BOX('m','j','p','b'):
                        case MD_BOX('a','p','c','o'): case MD_BOX('a','p','c','s'):
                        case MD_BOX('a','p','c','n'): case MD_BOX('a','p','c','h'):
                        case MD_BOX('a','p','4','h'): case MD_BOX('a','p','4','x'):
                            if (size < 86) return false;
                            uint32_t width = (uint32_t)data[offset + 32] << 8 | data[offset + 33];
                            uint32_t height = (uint32_t)data[offset + 34] << 8 | data[offset + 35];
                            uint64_t pixels = (uint64_t)((width + 159) & ~31u) * ((height + 159) & ~31u);
                            if (width > 8192 || height > 8192 || (uint64_t)width * height > 16777216) return false;
                            if (pixels > input->maximumPixels) input->maximumPixels = (uint32_t)pixels;
                            uint64_t working = pixels * ((codec >> 16) == MD_BOX(0,0,'a','p') ? 16 : 8);
                            if (working > input->frameWorkingBytes) input->frameWorkingBytes = working;
                            if (!thumbnail_boxes(input, data + offset + 86, size - 86, depth + 1)) return false;
                            break;
                        default:
                            memcpy(bytes + 4, "skip", 4);
                            break;
                    }
                    offset += size;
                }
                if (offset != payload) return false;
                break;
            }
            case MD_BOX('s','t','s','z'): case MD_BOX('s','t','z','2'): {
                if (payload < 12) return false;
                uint32_t samples = thumbnail_u32(data + 8);
                uint32_t sampleSizeAndRebuiltIndexBytes = 4 + 2 * (24 + 16);
                if (!thumbnail_charge(input, samples, sampleSizeAndRebuiltIndexBytes)) return false;
                if (type == MD_BOX('s','t','s','z')) {
                    uint32_t size = thumbnail_u32(data + 4);
                    if (size > input->maximumPacketBytes) input->maximumPacketBytes = size;
                    if (size > MD_THUMBNAIL_PACKET_LIMIT || (!size && samples > (payload - 12) / 4)) return false;
                    if (!size) for (uint32_t i = 0; i < samples; i++) {
                        uint32_t packet = thumbnail_u32(data + 12 + i * 4);
                        if (packet > MD_THUMBNAIL_PACKET_LIMIT) return false;
                        if (packet > input->maximumPacketBytes) input->maximumPacketBytes = packet;
                    }
                } else {
                    uint8_t bits = data[7];
                    if ((bits != 4 && bits != 8 && bits != 16) || ((uint64_t)samples * bits + 7) / 8 > payload - 12) return false;
                    uint32_t maximum = (1u << bits) - 1;
                    if (maximum > input->maximumPacketBytes) input->maximumPacketBytes = maximum;
                }
                break;
            }
            case MD_BOX('s','t','t','s'): case MD_BOX('c','t','t','s'):
            case MD_BOX('s','t','s','c'): case MD_BOX('s','t','c','o'):
            case MD_BOX('c','o','6','4'): case MD_BOX('s','t','s','s'):
            case MD_BOX('s','t','p','s'): case MD_BOX('e','l','s','t'): {
                if (payload < 8) return false;
                uint32_t entries = thumbnail_u32(data + 4);
                uint32_t stride = type == MD_BOX('s','t','s','c') ? 12 : (type == MD_BOX('s','t','t','s') || type == MD_BOX('c','t','t','s') || type == MD_BOX('c','o','6','4') ? 8 : 4);
                if (type == MD_BOX('e','l','s','t')) {
                    if (entries > 2 || data[0] > 1) return false;
                    stride = data[0] == 1 ? 20 : 12;
                }
                uint32_t storage = type == MD_BOX('s','t','c','o') ? 8 : stride;
                if (type == MD_BOX('e','l','s','t')) storage = 32;
                if (type == MD_BOX('s','t','t','s') || type == MD_BOX('c','t','t','s')) storage = 16;
                if (entries > (payload - 8) / stride || !thumbnail_charge(input, entries, storage)) return false;
                if (type == MD_BOX('s','t','t','s') || type == MD_BOX('c','t','t','s')) {
                    uint64_t samples = 0;
                    for (uint32_t i = 0; i < entries; i++) {
                        samples += thumbnail_u32(data + 8 + i * stride);
                        if (samples > MD_THUMBNAIL_INDEX_LIMIT / 40) return false;
                    }
                }
                break;
            }
            case MD_BOX('t','r','u','n'): {
                if (payload < 8 || !thumbnail_charge(input, thumbnail_u32(data + 4), 64)) return false;
                uint32_t flags = thumbnail_u32(data) & 0xffffff;
                size_t offset = 8 + ((flags & 1) ? 4 : 0) + ((flags & 4) ? 4 : 0);
                uint32_t stride = ((flags & 0x100) ? 4 : 0) + ((flags & 0x200) ? 4 : 0) + ((flags & 0x400) ? 4 : 0) + ((flags & 0x800) ? 4 : 0);
                uint32_t samples = thumbnail_u32(data + 4);
                if (offset > payload || (stride && samples > (payload - offset) / stride)) return false;
                if (flags & 0x200) for (uint32_t i = 0; i < samples; i++) {
                    uint32_t packet = thumbnail_u32(data + offset + i * stride + ((flags & 0x100) ? 4 : 0));
                    if (packet > MD_THUMBNAIL_PACKET_LIMIT) return false;
                    if (packet > input->maximumPacketBytes) input->maximumPacketBytes = packet;
                }
                break;
            }
            case MD_BOX('t','r','e','x'):
                if (payload < 24 || thumbnail_u32(data + 16) > MD_THUMBNAIL_PACKET_LIMIT) return false;
                if (thumbnail_u32(data + 16) > input->maximumPacketBytes) input->maximumPacketBytes = thumbnail_u32(data + 16);
                break;
            case MD_BOX('t','f','h','d'): {
                if (payload < 8) return false;
                uint32_t flags = thumbnail_u32(data) & 0xffffff;
                size_t offset = 8 + ((flags & 1) ? 8 : 0) + ((flags & 2) ? 4 : 0) + ((flags & 8) ? 4 : 0);
                if (flags & 0x10) {
                    if (offset + 4 > payload || thumbnail_u32(data + offset) > MD_THUMBNAIL_PACKET_LIMIT) return false;
                    if (thumbnail_u32(data + offset) > input->maximumPacketBytes) input->maximumPacketBytes = thumbnail_u32(data + offset);
                }
                break;
            }
            case MD_BOX('e','s','d','s'):
                if (payload < 4 || !thumbnail_descriptors(data + 4, payload - 4, 0)) return false;
                break;
            case MD_BOX('m','v','h','d'): case MD_BOX('t','k','h','d'):
            case MD_BOX('m','d','h','d'): case MD_BOX('h','d','l','r'):
            case MD_BOX('v','m','h','d'): case MD_BOX('t','f','d','t'):
            case MD_BOX('a','v','c','C'): case MD_BOX('h','v','c','C'):
            case MD_BOX('a','v','1','C'):
            case MD_BOX('v','p','c','C'): case MD_BOX('p','a','s','p'):
            case MD_BOX('c','o','l','r'): case MD_BOX('c','l','a','p'):
            case MD_BOX('f','i','e','l'): case MD_BOX('b','t','r','t'):
                break;
            default:
                memcpy(bytes + 4, "skip", 4);
                break;
        }
        if (container && !thumbnail_boxes(input, data, payload, depth + 1)) return false;
        bytes += length;
        count -= length;
    }
    return true;
}

static void thumbnail_input_free(MDThumbnailInput *input) {
    if (!input) return;
    for (uint32_t i = 0; i < input->count; i++) free(input->regions[i].bytes);
    free(input);
}

static int32_t thumbnail_source_read(MDThumbnailInput *input, int64_t offset, uint8_t *bytes, int32_t count) {
    if (offset < 0 || offset > input->size || count <= 0) return -1;
    if (offset == input->size) return 0;
    if (offset < input->cacheOffset || offset >= input->cacheOffset + input->cacheCount) {
        int32_t requested = (int32_t)((input->size - offset) < 65536 ? input->size - offset : 65536);
        int32_t amount = MDInputReadBytes(input->read, input->context, offset, input->cache, requested);
        if (amount <= 0 || amount > requested) return -1;
        input->cacheOffset = offset; input->cacheCount = amount;
    }
    int32_t available = (int32_t)(input->cacheOffset + input->cacheCount - offset);
    if (count > available) count = available;
    memcpy(bytes, input->cache + offset - input->cacheOffset, count);
    return count;
}

static bool thumbnail_read_exact(MDThumbnailInput *input, int64_t offset, uint8_t *bytes, uint32_t count) {
    while (count) {
        int32_t amount = thumbnail_source_read(input, offset, bytes, count > 524288 ? 524288 : count);
        if (amount <= 0 || (uint32_t)amount > count) return false;
        count -= amount; bytes += amount; offset += amount;
    }
    return true;
}

static MDThumbnailInput *thumbnail_input_create(void *context, int64_t size, MDInputRead read) {
    MDThumbnailInput *input = calloc(1, sizeof(*input));
    if (!input) return NULL;
    input->context = context; input->read = read; input->size = size;
    bool movie = false;
    uint32_t topLevelBoxes = 0;
    for (int64_t offset = 0; offset < size;) {
        if (++topLevelBoxes > 4096) goto failed;
        uint8_t header[16];
        if (size - offset < 8) break;
        if (!thumbnail_read_exact(input, offset, header, 8)) goto failed;
        uint64_t length = thumbnail_u32(header);
        uint32_t type = thumbnail_u32(header + 4);
        uint32_t headerBytes = 8;
        if (length == 1) {
            if (size - offset < 16 || !thumbnail_read_exact(input, offset + 8, header + 8, 8)) goto failed;
            length = thumbnail_u64(header + 8); headerBytes = 16;
        } else if (length == 0) length = size - offset;
        if (type == MD_BOX('m','d','a','t') && length > (uint64_t)(size - offset)) length = size - offset;
        if (length < headerBytes || length > (uint64_t)(size - offset) || input->count == 256) goto failed;
        bool fileType = type == MD_BOX('f','t','y','p');
        if (fileType && length > 4096) goto failed;
        bool metadata = type == MD_BOX('m','o','o','v') || type == MD_BOX('m','o','o','f');
        if (type != MD_BOX('m','d','a','t')) {
            uint64_t count = metadata || fileType ? length : headerBytes;
            if (count > MD_THUMBNAIL_METADATA_LIMIT - input->metadataBytes) goto failed;
            input->metadataBytes += (uint32_t)count;
            MDThumbnailRegion *region = &input->regions[input->count++];
            region->offset = offset; region->count = (uint32_t)count;
            region->bytes = malloc(count);
            if (!region->bytes || !thumbnail_read_exact(input, offset, region->bytes, (uint32_t)count)) goto failed;
            if (metadata) {
                if (!thumbnail_boxes(input, region->bytes, count, 0)) goto failed;
                if (type == MD_BOX('m','o','o','v')) movie = true;
            } else if (!fileType) memcpy(region->bytes + 4, "skip", 4);
        }
        offset += length;
    }
    if (!movie) goto failed;
    return input;
failed:
    thumbnail_input_free(input);
    return NULL;
}

static int32_t thumbnail_input_read_bytes(void *context, int64_t offset, uint8_t *bytes, int32_t count) {
    MDThumbnailInput *input = context;
    if (offset < 0 || offset > input->size || count <= 0) return -1;
    if (count > input->size - offset) count = (int32_t)(input->size - offset);
    for (uint32_t i = 0; i < input->count; i++) {
        MDThumbnailRegion *region = &input->regions[i];
        if (offset >= region->offset && offset < region->offset + region->count) {
            int32_t amount = (int32_t)(region->offset + region->count - offset);
            if (amount > count) amount = count;
            memcpy(bytes, region->bytes + offset - region->offset, amount);
            return amount;
        }
        if (offset < region->offset && region->offset - offset < count) count = (int32_t)(region->offset - offset);
    }
    return thumbnail_source_read(input, offset, bytes, count);
}

static int32_t thumbnail_input_read(void *context, int64_t offset, MDInputSink *sink, int32_t count) {
    if (!sink || sink->written != 0 || count < 0 || count > sink->capacity) return -1;
    int32_t result = thumbnail_input_read_bytes(context, offset, sink->bytes, count);
    if (result > 0) sink->written = result;
    return result;
}

#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <type_traits>
#include <vector>

namespace calls::channel {

constexpr uint32_t messagesVersion = 2;

struct Opening {
    uint32_t version = messagesVersion;
    uint32_t channels = 0;
    uint32_t generatesPlc = 0;
};

struct SoundRequest {
    uint64_t sequence = 0;
    uint64_t operation = 0;
    uint64_t requested = 0;
};

struct SoundAnswer {
    uint64_t sequence = 0;
    int32_t count = 0;
    int32_t duration = -1;
    int32_t redundantDuration = -1;
    int32_t speech = 1;
    int32_t fec = 0;
    int32_t reserved = 0;
};

struct PictureRequest {
    uint32_t codec = 0;
    uint32_t cores = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t timestamp = 0;
    uint32_t isKey = 0;
};

struct PictureAnswer {
    int32_t status = 0;
    int32_t qp = -1;
    uint32_t width = 0;
    uint32_t height = 0;
    uint32_t timestamp = 0;
    uint32_t hasPicture = 0;
    uint32_t isFullRange = 0;
};

template <typename Head>
uint8_t *write(std::vector<uint8_t> &message, const Head &head, size_t size) {
    static_assert(std::has_unique_object_representations_v<Head>);
    message.resize(sizeof(head) + size);
    memcpy(message.data(), &head, sizeof(head));
    return message.data() + sizeof(head);
}

template <typename Head>
bool read(const uint8_t *&bytes, size_t &count, Head &head) {
    static_assert(std::has_unique_object_representations_v<Head>);
    if (!bytes || count < sizeof(head)) return false;
    memcpy(&head, bytes, sizeof(head));
    bytes += sizeof(head);
    count -= sizeof(head);
    return true;
}

}

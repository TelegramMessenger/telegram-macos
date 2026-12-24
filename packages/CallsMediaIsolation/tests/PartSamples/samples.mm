#include "part_samples.h"

#import <AVFoundation/AVFoundation.h>

#include <cmath>
#include <cstring>
#include <numbers>
#include <string>
#include <utility>
#include <vector>

#include "opus/opus_multistream.h"

namespace {

struct Speaker {
    uint32_t source = 0;
    double tone = 0;
};

std::string base64(const std::string &bytes) {
    return [[NSData dataWithBytes:bytes.data() length:bytes.size()] base64EncodedStringWithOptions:0].UTF8String;
}

void appendNumber(std::string &bytes, uint64_t value, size_t size) {
    for (size_t index = 0; index < size; index++) {
        bytes.push_back(static_cast<char>(value >> (8 * index)));
    }
}

void appendPage(std::string &file, uint8_t kind, uint64_t position, uint32_t number, const std::string &packet) {
    std::string page = "OggS";
    page.push_back(0);
    page.push_back(static_cast<char>(kind));
    appendNumber(page, position, 8);
    appendNumber(page, 7, 4);
    appendNumber(page, number, 4);
    appendNumber(page, 0, 4);
    page.push_back(static_cast<char>(packet.size() / 255 + 1));
    page.append(packet.size() / 255, static_cast<char>(255));
    page.push_back(static_cast<char>(packet.size() % 255));
    page += packet;
    uint32_t checksum = 0;
    for (const char byte : page) {
        checksum ^= static_cast<uint32_t>(static_cast<uint8_t>(byte)) << 24;
        for (int bit = 0; bit < 8; bit++) {
            checksum = (checksum << 1) ^ ((checksum & 0x80000000) != 0 ? 0x04c11db7 : 0);
        }
    }
    for (size_t index = 0; index < 4; index++) {
        page[22 + index] = static_cast<char>(checksum >> (8 * index));
    }
    file += page;
}

std::string channelMap(const std::vector<Speaker> &speakers) {
    std::string map;
    appendNumber(map, speakers.size(), 4);
    appendNumber(map, speakers.size(), 4);
    for (size_t channel = 0; channel < speakers.size(); channel++) {
        appendNumber(map, 0, 4);
        appendNumber(map, channel, 4);
        appendNumber(map, speakers[channel].source, 4);
    }
    return map;
}

std::string sound(const std::vector<Speaker> &speakers, const std::string &map, const std::string &endpoints, uint32_t mask, size_t seconds) {
    const size_t channels = speakers.size();
    std::vector<unsigned char> mapping;
    for (size_t channel = 0; channel < channels; channel++) {
        mapping.push_back(static_cast<unsigned char>(channel));
    }
    std::string head = "OpusHead";
    head.push_back(1);
    head.push_back(static_cast<char>(channels));
    appendNumber(head, 0, 2);
    appendNumber(head, 48000, 4);
    appendNumber(head, 0, 2);
    for (const size_t byte : {size_t(255), channels, size_t(0)}) {
        head.push_back(static_cast<char>(byte));
    }
    if (channels == 3) {
        for (const char stream : {0, 2, 1}) {
            head.push_back(stream);
        }
    } else {
        head.append(mapping.begin(), mapping.end());
    }

    const std::vector<std::string> comments = {"TG_META=" + base64(map.empty() ? channelMap(speakers) : map), "ACTIVE_MASK=" + std::to_string(mask), "ENDPOINTS=" + endpoints};
    std::string tags = "OpusTags";
    appendNumber(tags, 0, 4);
    appendNumber(tags, comments.size(), 4);
    for (const auto &comment : comments) {
        appendNumber(tags, comment.size(), 4);
        tags += comment;
    }

    std::string file;
    appendPage(file, 2, 0, 0, head);
    appendPage(file, 0, 0, 1, tags);
    int error = 0;
    auto *encoder = opus_multistream_encoder_create(48000, static_cast<int>(channels), static_cast<int>(channels), 0, mapping.data(), OPUS_APPLICATION_AUDIO, &error);
    std::vector<int16_t> samples(960 * channels);
    std::vector<unsigned char> packet(4000 * channels);
    const size_t packets = 50 * seconds;
    for (size_t index = 0; index < packets; index++) {
        for (size_t sample = 0; sample < 960; sample++) {
            const double time = static_cast<double>(index * 960 + sample) / 48000;
            for (size_t channel = 0; channel < channels; channel++) {
                samples[sample * channels + channel] = static_cast<int16_t>(8000 * std::sin(2 * std::numbers::pi * speakers[channel].tone * time));
            }
        }
        const int size = opus_multistream_encode(encoder, samples.data(), 960, packet.data(), static_cast<int>(packet.size()));
        appendPage(file, index + 1 == packets ? 4 : 0, (index + 1) * 960, static_cast<uint32_t>(index + 2), std::string(packet.begin(), packet.begin() + std::max(0, size)));
    }
    opus_multistream_encoder_destroy(encoder);
    return file;
}

void appendText(std::string &bytes, const std::string &text) {
    bytes.push_back(static_cast<char>(text.size()));
    bytes += text;
    while (bytes.size() % 4 != 0) {
        bytes.push_back(0);
    }
}

std::string video(const std::string &slice, const std::string &endpoint, int32_t rotation) {
    std::string part;
    appendNumber(part, 0xa12e810d, 4);
    appendText(part, "mp4");
    appendNumber(part, 1, 4);
    appendNumber(part, 1, 4);
    appendNumber(part, 0, 4);
    appendText(part, endpoint);
    appendNumber(part, static_cast<uint32_t>(rotation), 4);
    appendNumber(part, 0, 4);
    return part + slice;
}

CVPixelBufferRef CF_RETURNS_RETAINED makePixels(int width, int height, uint8_t luma) {
    CVPixelBufferRef pixels = nullptr;
    CVPixelBufferCreate(nullptr, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, &pixels);
    CVPixelBufferLockBaseAddress(pixels, 0);
    for (size_t plane = 0; plane < 2; plane++) {
        memset(CVPixelBufferGetBaseAddressOfPlane(pixels, plane), plane == 0 ? luma : 128, CVPixelBufferGetBytesPerRowOfPlane(pixels, plane) * CVPixelBufferGetHeightOfPlane(pixels, plane));
    }
    CVPixelBufferUnlockBaseAddress(pixels, 0);
    return pixels;
}

std::string makeFilm(uint8_t luma) {
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mp4"]]];
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:nil];
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @320, AVVideoHeightKey: @240}];
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:nil];
    [writer addInput:input];
    [writer startWriting];
    [writer startSessionAtSourceTime:kCMTimeZero];
    for (int index = 0; index < 10; index++) {
        while (!input.readyForMoreMediaData) {
            [NSThread sleepForTimeInterval:0.01];
        }
        CVPixelBufferRef pixels = makePixels(320, 240, luma);
        [adaptor appendPixelBuffer:pixels withPresentationTime:CMTimeMake(index, 10)];
        CVPixelBufferRelease(pixels);
    }
    [input markAsFinished];
    dispatch_semaphore_t finished = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(finished); }];
    dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
    NSData *film = [NSData dataWithContentsOfURL:url];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    return {static_cast<const char *>(film.bytes), film.length};
}

thread_local std::string sample;

size_t keep(std::string bytes) {
    sample = std::move(bytes);
    return sample.size();
}

}

size_t part_samples_sound(int32_t speakers, int32_t seconds, const char *endpoints, uint32_t mask, const uint8_t *map, size_t mapCount) {
    std::vector<Speaker> voices;
    for (int32_t index = 0; index < speakers; index++) {
        voices.push_back({static_cast<uint32_t>(101 + index), 440.0 * (index + 1)});
    }
    return keep(sound(voices, map ? std::string(reinterpret_cast<const char *>(map), mapCount) : std::string(), endpoints, mask, static_cast<size_t>(seconds)));
}

size_t part_samples_film(uint8_t luma, const char *endpoint, int32_t rotation) {
    return keep(video(makeFilm(luma), endpoint, rotation));
}

size_t part_samples_copy(uint8_t *bytes, size_t capacity) {
    const auto made = std::exchange(sample, {});
    if (made.size() > capacity) {
        return 0;
    }
    memcpy(bytes, made.data(), made.size());
    return made.size();
}

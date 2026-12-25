#include "TLottieNative.h"
#include <tlottie.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

namespace {

class KeyPath {
public:
    explicit KeyPath(const std::string &keyPath) {
        std::stringstream stream(keyPath);
        std::string item;
        while (std::getline(stream, item, '.')) {
            _keys.push_back(item);
        }
    }

    bool isEmpty() const {
        return _keys.empty();
    }

    bool matches(std::string_view key, size_t depth) const {
        if (skip(key)) {
            return true;
        }
        if (depth > size()) {
            return false;
        }
        return _keys[depth] == key || _keys[depth] == "*" || _keys[depth] == "**";
    }

    size_t nextDepth(std::string_view key, size_t depth) const {
        if (skip(key)) {
            return depth;
        }
        if (_keys[depth] != "**") {
            return depth + 1;
        }
        if (depth == size()) {
            return depth;
        }
        if (_keys[depth + 1] == key) {
            return depth + 2;
        }
        return depth;
    }

    bool fullyResolvesTo(std::string_view key, size_t depth) const {
        if (depth >= _keys.size()) {
            return false;
        }
        const bool isLastDepth = depth == size();
        if (!isGlobstar(depth)) {
            const bool matched = _keys[depth] == key || isGlob(depth);
            return (isLastDepth || (depth == size() - 1 && endsWithGlobstar())) && matched;
        }
        const bool nextKeyMatches = !isLastDepth && _keys[depth + 1] == key;
        if (nextKeyMatches) {
            return depth == size() - 1 || (depth == size() - 2 && endsWithGlobstar());
        }
        if (isLastDepth) {
            return true;
        }
        if (depth + 1 < size()) {
            return false;
        }
        return _keys[depth + 1] == key;
    }

    bool propagate(std::string_view key, size_t depth) const {
        return skip(key) ? true : (depth < size()) || (_keys[depth] == "**");
    }

private:
    bool skip(std::string_view key) const {
        return key == "__";
    }
    bool isGlobstar(size_t depth) const {
        return _keys[depth] == "**";
    }
    bool isGlob(size_t depth) const {
        return _keys[depth] == "*";
    }
    bool endsWithGlobstar() const {
        return _keys.back() == "**";
    }
    size_t size() const {
        return _keys.size() - 1;
    }

    std::vector<std::string> _keys;
};

}

struct tlottie_native_animation {
    TLottieInstance *instance;
    std::vector<uint32_t> scratch;
};

struct tlottie_native_key_path {
    KeyPath path;
};

tlottie_native_animation *tlottie_native_open(const uint8_t *json, size_t count) noexcept {
    auto *animation = new (std::nothrow) tlottie_native_animation{ nullptr, {} };
    if (animation == nullptr) {
        return nullptr;
    }
    animation->instance = tlottie_new_with_options(json, count, TLOTTIE_FITZ_NONE, nullptr, 0, nullptr, 0, TLOTTIE_CHANNEL_BGRA);
    if (animation->instance == nullptr) {
        delete animation;
        return nullptr;
    }
    return animation;
}

void tlottie_native_close(tlottie_native_animation *animation) noexcept {
    if (animation == nullptr) {
        return;
    }
    tlottie_drop(animation->instance);
    delete animation;
}

tlottie_native_size tlottie_native_measure(const tlottie_native_animation *animation) noexcept {
    return {
        (int32_t)tlottie_width(animation->instance),
        (int32_t)tlottie_height(animation->instance),
        (int32_t)tlottie_frame_count(animation->instance),
        (int32_t)tlottie_frame_rate(animation->instance)
    };
}

bool tlottie_native_draw(tlottie_native_animation *animation, int32_t index, uint8_t *buffer, int32_t width, int32_t height, int32_t bytesPerRow) noexcept {
    if (width <= 0 || height <= 0 || (int64_t)bytesPerRow < (int64_t)width * 4) {
        return false;
    }
    const tlottie_native_size size = tlottie_native_measure(animation);
    const size_t stride = (size_t)bytesPerRow;
    if (size.width <= 0 || size.height <= 0) {
        return false;
    }
    const double scale = std::min(width / (double)size.width, height / (double)size.height);
    const int32_t fitWidth = std::clamp((int32_t)std::lround(size.width * scale), 1, width);
    const int32_t fitHeight = std::clamp((int32_t)std::lround(size.height * scale), 1, height);

    if (fitWidth == width && fitHeight == height && stride == (size_t)width * 4) {
        const size_t count = (size_t)width * (size_t)height;
        return tlottie_render(animation->instance, (float)index, (uint32_t)width, (uint32_t)height, (uint32_t *)buffer, count, 1) == TLOTTIE_OK;
    }

    try {
        animation->scratch.resize((size_t)fitWidth * (size_t)fitHeight);
    } catch (...) {
        return false;
    }
    if (tlottie_render(animation->instance, (float)index, (uint32_t)fitWidth, (uint32_t)fitHeight, animation->scratch.data(), animation->scratch.size(), 1) != TLOTTIE_OK) {
        return false;
    }
    const int32_t skipX = (width - fitWidth) / 2;
    const int32_t skipY = (height - fitHeight) / 2;
    const int32_t after = skipX + fitWidth;
    for (int32_t y = 0; y < height; y++) {
        uint8_t *line = buffer + (size_t)y * stride;
        if (y < skipY || y >= skipY + fitHeight) {
            memset(line, 0, stride);
            continue;
        }
        if (skipX > 0) {
            memset(line, 0, (size_t)skipX * 4);
        }
        memcpy(line + (size_t)skipX * 4, animation->scratch.data() + (size_t)(y - skipY) * (size_t)fitWidth, (size_t)fitWidth * 4);
        if ((size_t)after * 4 < stride) {
            memset(line + (size_t)after * 4, 0, stride - (size_t)after * 4);
        }
    }
    return true;
}

tlottie_native_key_path *tlottie_native_key_path_new(const char *text) noexcept {
    try {
        KeyPath path{std::string(text)};
        return path.isEmpty() ? nullptr : new tlottie_native_key_path{ path };
    } catch (...) {
        return nullptr;
    }
}

void tlottie_native_key_path_free(tlottie_native_key_path *path) noexcept {
    delete path;
}

bool tlottie_native_key_path_enter(const tlottie_native_key_path *path, const char *name, size_t *depth) noexcept {
    const std::string_view key(name);
    if (!path->path.matches(key, *depth) || !path->path.propagate(key, *depth)) {
        return false;
    }
    *depth = path->path.nextDepth(key, *depth);
    return true;
}

bool tlottie_native_key_path_selects(const tlottie_native_key_path *path, const char *name, size_t depth) noexcept {
    const std::string_view key(name);
    return path->path.matches(key, depth) && path->path.fullyResolvesTo(key, depth);
}

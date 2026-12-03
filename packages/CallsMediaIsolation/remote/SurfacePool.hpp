#pragma once

#include <cstdint>
#include <map>
#include <memory>

namespace calls::video {

template <typename Surface>
class SurfacePool {
public:
    template <typename Create>
    std::unique_ptr<Surface> acquire(int width, int height, Create create) {
        if (outstanding_.size() >= 6) return nullptr;
        if (available_ && available_->width == width && available_->height == height) return std::move(available_);
        available_.reset();
        return create(width, height);
    }
    uint64_t publish(std::unique_ptr<Surface> surface) {
        if (!surface) return 0;
        auto token = ++token_;
        outstanding_.emplace(token, std::move(surface));
        return token;
    }
    void release(uint64_t token) {
        auto found = outstanding_.find(token);
        if (found == outstanding_.end()) return;
        available_ = std::move(found->second);
        outstanding_.erase(found);
    }
    size_t outstanding() const { return outstanding_.size(); }
private:
    std::unique_ptr<Surface> available_;
    std::map<uint64_t, std::unique_ptr<Surface>> outstanding_;
    uint64_t token_ = 0;
};

}

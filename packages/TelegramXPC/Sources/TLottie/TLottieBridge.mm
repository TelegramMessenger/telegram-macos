#import "TLottieBridge.h"

#include <TLottieNative.h>

#include <algorithm>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

struct KeyPathColor {
    std::string keyPath;
    double red;
    double green;
    double blue;
};

std::string NameOf(NSDictionary *object) {
    id name = object[@"nm"];
    if ([name isKindOfClass:[NSString class]]) {
        return std::string([name UTF8String]);
    }
    return std::string();
}

void ResolveContent(NSMutableDictionary *content, const tlottie_native_key_path *keyPath, size_t depth, NSDictionary *color) {
    id type = content[@"ty"];
    if (![type isKindOfClass:[NSString class]]) {
        return;
    }
    const std::string name = NameOf(content);
    if ([type isEqualToString:@"gr"]) {
        size_t next = depth;
        if (!tlottie_native_key_path_enter(keyPath, name.c_str(), &next)) {
            return;
        }
        id items = content[@"it"];
        if ([items isKindOfClass:[NSArray class]]) {
            for (id item in items) {
                if ([item isKindOfClass:[NSMutableDictionary class]]) {
                    ResolveContent(item, keyPath, next, color);
                }
            }
        }
    } else if ([type isEqualToString:@"fl"] || [type isEqualToString:@"st"]) {
        if (tlottie_native_key_path_selects(keyPath, name.c_str(), depth)) {
            content[@"c"] = color;
        }
    }
}

void ResolveLayer(NSMutableDictionary *layer, const tlottie_native_key_path *keyPath, size_t depth, NSDictionary *assets, NSDictionary *color) {
    const std::string name = NameOf(layer);
    size_t next = depth;
    if (!tlottie_native_key_path_enter(keyPath, name.c_str(), &next)) {
        return;
    }
    id type = layer[@"ty"];
    if (![type isKindOfClass:[NSNumber class]]) {
        return;
    }
    if ([type integerValue] == 4) {
        id shapes = layer[@"shapes"];
        if ([shapes isKindOfClass:[NSArray class]]) {
            for (id shape in shapes) {
                if ([shape isKindOfClass:[NSMutableDictionary class]]) {
                    ResolveContent(shape, keyPath, next, color);
                }
            }
        }
    } else if ([type integerValue] == 0) {
        id refId = layer[@"refId"];
        NSDictionary *asset = refId != nil ? assets[[NSString stringWithFormat:@"%@", refId]] : nil;
        id children = asset[@"layers"];
        if ([children isKindOfClass:[NSArray class]]) {
            for (id child in children) {
                if ([child isKindOfClass:[NSMutableDictionary class]]) {
                    ResolveLayer(child, keyPath, next, assets, color);
                }
            }
        }
    }
}

NSData *ApplyKeyPathColors(NSData *json, const std::vector<KeyPathColor> &colors) {
    NSMutableDictionary *root = [NSJSONSerialization JSONObjectWithData:json options:NSJSONReadingMutableContainers error:nil];
    if (![root isKindOfClass:[NSMutableDictionary class]]) {
        return nil;
    }
    NSMutableDictionary *assets = [[NSMutableDictionary alloc] init];
    id assetList = root[@"assets"];
    if ([assetList isKindOfClass:[NSArray class]]) {
        for (id asset in assetList) {
            if ([asset isKindOfClass:[NSDictionary class]] && asset[@"id"] != nil) {
                assets[[NSString stringWithFormat:@"%@", asset[@"id"]]] = asset;
            }
        }
    }
    id layers = root[@"layers"];
    if (![layers isKindOfClass:[NSArray class]]) {
        return nil;
    }
    for (const auto &entry : colors) {
        const std::unique_ptr<tlottie_native_key_path, decltype(&tlottie_native_key_path_free)> keyPath(tlottie_native_key_path_new(entry.keyPath.c_str()), tlottie_native_key_path_free);
        if (keyPath == nullptr) {
            continue;
        }
        NSDictionary *color = @{
            @"a": @0,
            @"k": @[@(entry.red), @(entry.green), @(entry.blue), @1]
        };
        for (id layer in layers) {
            if ([layer isKindOfClass:[NSMutableDictionary class]]) {
                ResolveLayer(layer, keyPath.get(), 0, assets, color);
            }
        }
    }
    return [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
}

}

@implementation TLottieBridge {
    std::mutex _mutex;
    NSData *_json;
    std::vector<KeyPathColor> _colors;
    bool _colorsChanged;
    tlottie_native_animation *_animation;
    tlottie_native_size _size;
}

- (instancetype _Nullable)initWithJson:(NSString *)json {
    self = [super init];
    if (self != nil) {
        _json = [json dataUsingEncoding:NSUTF8StringEncoding];
        if (_json == nil) {
            return nil;
        }
        _animation = tlottie_native_open((const uint8_t *)_json.bytes, (size_t)_json.length);
        if (_animation == nullptr) {
            return nil;
        }
        _size = tlottie_native_measure(_animation);
    }
    return self;
}

- (void)dealloc {
    tlottie_native_close(_animation);
}

- (int32_t)startFrame {
    return 0;
}

- (int32_t)endFrame {
    return _size.frames;
}

- (int32_t)fps {
    return _size.rate;
}

- (int32_t)width {
    return _size.width;
}

- (int32_t)height {
    return _size.height;
}

- (void)setColorWithRed:(double)red green:(double)green blue:(double)blue forKeyPath:(NSString *)keyPath {
    if (keyPath.length == 0) {
        return;
    }
    const std::string path(keyPath.UTF8String);
    std::lock_guard<std::mutex> lock(_mutex);
    _colors.erase(std::remove_if(_colors.begin(), _colors.end(), [&path](const KeyPathColor &entry) {
        return entry.keyPath == path;
    }), _colors.end());
    _colors.push_back({ path, red, green, blue });
    _colorsChanged = true;
}

- (void)applyColorsIfNeeded {
    if (!_colorsChanged) {
        return;
    }
    _colorsChanged = false;
    NSData *json = ApplyKeyPathColors(_json, _colors);
    tlottie_native_animation *animation = json != nil ? tlottie_native_open((const uint8_t *)json.bytes, (size_t)json.length) : nullptr;
    if (animation != nullptr) {
        tlottie_native_close(_animation);
        _animation = animation;
    }
}

- (void)renderFrameWithIndex:(int32_t)index into:(uint8_t *)buffer width:(int32_t)width height:(int32_t)height bytesPerRow:(int32_t)bytesPerRow {
    if (![self renderFrameIfPossibleWithIndex:index into:buffer width:width height:height bytesPerRow:bytesPerRow] && width > 0 && height > 0 && (int64_t)bytesPerRow >= (int64_t)width * 4) {
        memset(buffer, 0, (size_t)bytesPerRow * (size_t)height);
    }
}

- (NSData * _Nullable)frameDataWithIndex:(int32_t)index width:(int32_t)width height:(int32_t)height bytesPerRow:(int32_t)bytesPerRow {
    if (width <= 0 || height <= 0 || (int64_t)bytesPerRow < (int64_t)width * 4) {
        return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:(size_t)bytesPerRow * (size_t)height];
    if (data == nil || ![self renderFrameIfPossibleWithIndex:index into:(uint8_t *)data.mutableBytes width:width height:height bytesPerRow:bytesPerRow]) {
        return nil;
    }
    return data;
}

- (BOOL)renderFrameIfPossibleWithIndex:(int32_t)index into:(uint8_t *)buffer width:(int32_t)width height:(int32_t)height bytesPerRow:(int32_t)bytesPerRow {
    if (width <= 0 || height <= 0 || (int64_t)bytesPerRow < (int64_t)width * 4) {
        return NO;
    }
    std::lock_guard<std::mutex> lock(_mutex);
    [self applyColorsIfNeeded];

    return tlottie_native_draw(_animation, index, buffer, width, height, bytesPerRow);
}

@end

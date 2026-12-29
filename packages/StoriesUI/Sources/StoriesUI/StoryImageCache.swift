import Foundation
import LoomUI
import TelegramCore
import TelegramTheme
import SwiftSignalKit

private let storyImageCache = LoomScopedImageCache(countLimit: 8, byteLimit: 20 * 1024 * 1024, idleTimeout: 60, closedScopeGrace: 0, volatileAfter: 30)

private func storyImageCacheKey(media: EngineMedia, arguments: TransformImageArguments, scale: CGFloat, highQuality: Bool) -> Int {
    var hasher = Hasher()
    hasher.combine(PhotoCacheKeyEntry.media(media._asMedia(), arguments, scale, nil))
    hasher.combine(highQuality)
    return hasher.finalize()
}

func cachedStoryMedia(media: EngineMedia, arguments: TransformImageArguments, scale: CGFloat) -> Signal<TransformImageResult?, NoError> {
    if let value = storyImageCache.image(forKey: storyImageCacheKey(media: media, arguments: arguments, scale: scale, highQuality: true)) {
        return .single(TransformImageResult(value.0, true))
    }
    if let value = storyImageCache.image(forKey: storyImageCacheKey(media: media, arguments: arguments, scale: scale, highQuality: false)) {
        return .single(TransformImageResult(value.0, false))
    }
    return .single(nil)
}

func cacheStoryMedia(_ result: TransformImageResult, media: EngineMedia, arguments: TransformImageArguments, scale: CGFloat) {
    guard let image = result.image else {
        return
    }
    storyImageCache.setImage(image, sampleBuffer: nil, forKey: storyImageCacheKey(media: media, arguments: arguments, scale: scale, highQuality: result.highQuality))
    if result.highQuality {
        storyImageCache.removeImage(forKey: storyImageCacheKey(media: media, arguments: arguments, scale: scale, highQuality: false))
    }
}

public func purgeStoryImageCache() {
    storyImageCache.removeAll()
}

final class StoryImageCacheLease {
    private static let lock = NSLock()
    private static var active = 0
    private var isActive = true

    init() {
        StoryImageCacheLease.lock.lock()
        StoryImageCacheLease.active += 1
        StoryImageCacheLease.lock.unlock()
    }

    func end() {
        StoryImageCacheLease.lock.lock()
        guard isActive else {
            StoryImageCacheLease.lock.unlock()
            return
        }
        isActive = false
        StoryImageCacheLease.active -= 1
        let isLast = StoryImageCacheLease.active == 0
        StoryImageCacheLease.lock.unlock()
        if isLast {
            purgeStoryImageCache()
        }
    }

    deinit {
        end()
    }
}

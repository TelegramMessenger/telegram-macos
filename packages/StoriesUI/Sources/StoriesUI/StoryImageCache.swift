import Cocoa
import TGUIKit
import TelegramTheme
import Postbox
import SwiftSignalKit

private let storyImageCache = ScopedImageCache(countLimit: 8, byteLimit: 20 * 1024 * 1024, idleTimeout: 60, closedScopeGrace: 0, volatileAfter: 30)

private func storyImageCacheKey(media: Media, arguments: TransformImageArguments, scale: CGFloat, highQuality: Bool) -> Int {
    var hasher = Hasher()
    hasher.combine(PhotoCacheKeyEntry.media(media, arguments, scale, nil))
    hasher.combine(highQuality)
    return hasher.finalize()
}

func cachedStoryMedia(media: Media, arguments: TransformImageArguments, scale: CGFloat) -> Signal<TransformImageResult?, NoError> {
    if let value = storyImageCache.image(forKey: storyImageCacheKey(media: media, arguments: arguments, scale: scale, highQuality: true)) {
        return .single(TransformImageResult(value.0, true, value.1))
    }
    if let value = storyImageCache.image(forKey: storyImageCacheKey(media: media, arguments: arguments, scale: scale, highQuality: false)) {
        return .single(TransformImageResult(value.0, false, value.1))
    }
    return .single(nil)
}

func cacheStoryMedia(_ result: TransformImageResult, media: Media, arguments: TransformImageArguments, scale: CGFloat) {
    guard let image = result.image else {
        return
    }
    storyImageCache.setImage(image, sampleBuffer: result.sampleBuffer, forKey: storyImageCacheKey(media: media, arguments: arguments, scale: scale, highQuality: result.highQuality))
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

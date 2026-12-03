import Cocoa
import CoreMedia

private enum System {
    static var backingScale: CGFloat = 2
}

private func generateImage(_ size: CGSize, scale: CGFloat, rotatedContext: (CGSize, CGContext) -> Void) -> CGImage? {
    let width = Int(size.width * scale)
    let height = Int(size.height * scale)
    let bytesPerRow = (width * 4 + 31) & ~0x1F
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.scaleBy(x: scale, y: scale)
    rotatedContext(size, context)
    return context.makeImage()
}

__AVATAR_CACHE__

private final class WeakImage {
    weak var value: CGImage?

    init(_ value: CGImage) {
        self.value = value
    }
}

private func makeSource(_ component: CGFloat = 1) -> CGImage {
    return generateImage(NSSize(width: 30, height: 30), scale: 2) { size, context in
        context.setFillColor(CGColor(red: component, green: 0.5, blue: 0.25, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
    }!
}

private func reset() {
    avatarClipImageCache.removeAll()
    avatarClipImageEntries.removeAllObjects()
    System.backingScale = 2
}

private func testReusesClipsAndSeparatesRenderingParameters() {
    reset()
    let source = makeSource()
    let size = NSSize(width: 30, height: 30)
    let clip = avatarClipImage(source, frameSize: size, inset: 3)
    precondition(avatarClipImage(source, frameSize: size, inset: 3) === clip)
    precondition(avatarClipImage(source, frameSize: size, inset: 4) !== clip)
    precondition(avatarClipImage(source, frameSize: NSSize(width: 20, height: 20), inset: 3) !== clip)
    System.backingScale = 1
    precondition(avatarClipImage(source, frameSize: size, inset: 3).width == 30)
    System.backingScale = 2
    precondition(clip.width == 60 && clip.height == 60)
    let differentSource = makeSource(0.25)
    precondition(avatarClipImage(differentSource, frameSize: size, inset: 3) !== clip)
}

private func testReleasesSourceAndRejectsStaleIdentity() {
    reset()
    weak var sourceReference: CGImage?
    weak var clipReference: CGImage?
    autoreleasepool {
        let source = makeSource()
        sourceReference = source
        clipReference = avatarClipImage(source, frameSize: NSSize(width: 30, height: 30), inset: 3)
    }
    precondition(sourceReference == nil)
    precondition(clipReference != nil)

    let source = makeSource()
    let size = NSSize(width: 30, height: 30)
    let clip = avatarClipImage(source, frameSize: size, inset: 3)
    let key = "\(UInt(bitPattern: ObjectIdentifier(source).hashValue))_\(size.width)_\(size.height)_3.0_\(System.backingScale)" as NSString
    let differentSource = makeSource(0.25)
    avatarClipImageEntries.setObject(AvatarClipImageEntry(source: differentSource, clip: clip), forKey: key)
    precondition(avatarClipImage(source, frameSize: size, inset: 3) !== clip)

    let currentClip = avatarClipImage(source, frameSize: size, inset: 3)
    avatarClipImageCache.setImage(makeSource(0.1), sampleBuffer: nil, forKey: key.hash)
    let refreshed = avatarClipImage(source, frameSize: size, inset: 3)
    precondition(refreshed !== currentClip)
    precondition(avatarClipImage(source, frameSize: size, inset: 3) === refreshed)
}

private func testPixelBudgetAndOversizedImages() {
    reset()
    var sources: [CGImage] = []
    var clips: [WeakImage] = []
    var peakCost = 0
    var clipCost = 0
    for index in 0..<200 {
        autoreleasepool {
            let source = makeSource(CGFloat(index) / 200)
            sources.append(source)
            let clip = avatarClipImage(source, frameSize: NSSize(width: 30, height: 30), inset: 3)
            clipCost = clip.bytesPerRow * clip.height
            clips.append(WeakImage(clip))
            precondition(avatarClipImageCache.cost <= 2 * 1024 * 1024)
            peakCost = max(peakCost, avatarClipImageCache.cost)
        }
    }
    let retained = clips.compactMap { $0.value }.count
    precondition(retained > 0 && retained < 200)
    precondition(avatarClipImageCache.cost == retained * clipCost)
    print("200 clips at 30 pt @2x: retained \(retained), peak pixel bytes \(peakCost), previous clip bytes \(200 * clipCost)")
    weak var oversized: CGImage?
    autoreleasepool {
        let clip = avatarClipImage(sources[0], frameSize: NSSize(width: 600, height: 600), inset: 3)
        oversized = clip
        precondition(clip.width == 1200)
        precondition(avatarClipImageCache.cost <= 2 * 1024 * 1024)
    }
    precondition(oversized == nil)
}

private func testSharedIdleExpiryAndTimerTeardown() {
    var now: CFAbsoluteTime = 100
    let cache = ScopedImageCache(countLimit: 200, byteLimit: 2 * 1024 * 1024, idleTimeout: 60, closedScopeGrace: 15, sweepInterval: 3600, clock: { now })
    weak var imageReference: CGImage?
    autoreleasepool {
        let image = makeSource()
        imageReference = image
        cache.setImage(image, sampleBuffer: nil, forKey: 1)
    }
    now = 159
    cache.sweep()
    precondition(imageReference != nil && cache.isSweeping)
    precondition(cache.image(forKey: 1) != nil)
    now = 218
    cache.sweep()
    precondition(imageReference != nil)
    now = 219
    cache.sweep()
    precondition(imageReference == nil && cache.cost == 0 && !cache.isSweeping)

    let timerCache = ScopedImageCache(countLimit: 200, byteLimit: 2 * 1024 * 1024, idleTimeout: 0.02, closedScopeGrace: 15, sweepInterval: 0.01)
    timerCache.setImage(makeSource(), sampleBuffer: nil, forKey: 1)
    let deadline = Date().addingTimeInterval(2)
    while timerCache.count != 0 && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    precondition(timerCache.count == 0 && !timerCache.isSweeping)
}

private func testPressurePurgeAndReload() {
    reset()
    let peerCache = ScopedImageCache(countLimit: 200, byteLimit: 8 * 1024 * 1024, idleTimeout: 600, closedScopeGrace: 15)
    let source = makeSource()
    peerCache.setImage(source, sampleBuffer: nil, forKey: 1)
    weak var clipReference: CGImage?
    autoreleasepool {
        clipReference = avatarClipImage(source, frameSize: NSSize(width: 30, height: 30), inset: 3)
    }
    precondition(clipReference != nil)
    purgeAvatarClipImageCache()
    precondition(avatarClipImageCache.cost == 0 && peerCache.cost != 0)
    precondition(!avatarClipImageCache.isSweeping)
    precondition(clipReference == nil)
    let clip = avatarClipImage(source, frameSize: NSSize(width: 30, height: 30), inset: 3)
    precondition(avatarClipImageCache.cost == clip.bytesPerRow * clip.height)
}

private func testConcurrentRenderingAndPressure() {
    reset()
    let sources = (0..<8).map { makeSource(CGFloat($0) / 8) }
    DispatchQueue.concurrentPerform(iterations: 8) { worker in
        for iteration in 0..<200 {
            autoreleasepool {
                if (worker + iteration) % 17 == 0 {
                    purgeAvatarClipImageCache()
                }
                let width = CGFloat(20 + iteration % 11)
                let height = CGFloat(20 + iteration % 7)
                let source = sources[(worker + iteration) % sources.count]
                let clip = avatarClipImage(source, frameSize: NSSize(width: width, height: height), inset: CGFloat(iteration % 5))
                precondition(clip.width == Int(width * 2) && clip.height == Int(height * 2))
                precondition(avatarClipImageCache.cost <= 2 * 1024 * 1024)
                precondition(avatarClipImageCache.count <= 200)
            }
        }
    }
    purgeAvatarClipImageCache()
    precondition(avatarClipImageCache.cost == 0 && !avatarClipImageCache.isSweeping)
    print("1600 concurrent clip requests with pressure purges: geometry and bounds passed")
}

testReusesClipsAndSeparatesRenderingParameters()
testReleasesSourceAndRejectsStaleIdentity()
testPixelBudgetAndOversizedImages()
testSharedIdleExpiryAndTimerTeardown()
testPressurePurgeAndReload()
testConcurrentRenderingAndPressure()
print("PASS: avatar clip cache identity, weak ownership, byte budget, idle expiry, timer teardown, pressure purge and reload")

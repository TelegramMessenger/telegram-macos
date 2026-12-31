import ColorPalette
import Foundation
import FoundationUtils
import ImageDecodeXPC
import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import TelegramMediaResources

final class EngineFrames: LoomFrameSource, FrameSourceSink {
    private let source: FrameSourceProviding
    private let lock = NSLock()
    private var held: Set<String> = []
    private var opens: [String: @Sendable (LoomFrameInfo?) -> Void] = [:]
    private var requests: [UInt64: (key: String, reply: @Sendable (LoomFrameBytes?) -> Void)] = [:]
    private var last: UInt64 = 1 << 61

    init(_ source: FrameSourceProviding) {
        self.source = source
        source.attach(self)
    }

    static func install() {
        LocalBundleResources.installFrames()
        LoomFrames.source = FrameSource.shared.map(EngineFrames.init)
    }

    var providesOutlines: Bool { true }

    func outline(_ key: String, size: CGSize, color: LoomColor, reply: @escaping (LoomPixelImage?) -> Void) -> LoomImageRequest? {
        guard let outline = source.outline(ContentFilter.marked(key).frames), let rgba = LoomTheme.srgbComponents(color) else { return nil }
        var task: ImageDecodeTask?
        let cancel = outline { data, dimensions in
            guard let data, !data.isEmpty, data.count <= 16 * 1024 else { return reply(nil) }
            let sized = min(dimensions.width, dimensions.height) > 0
            let side = sized ? max(dimensions.width, dimensions.height) : 512
            task = ImageDecodeClient.shared.stickerThumbnail(data, size: sized ? dimensions.aspectFitted(size) : size, scale: 1, side: side, colorRGBA: rgba, completion: reply)
        }
        return LoomImageRequest { cancel?(); task?.cancel() }
    }

    func open(_ key: String, reply: @escaping @Sendable (LoomFrameInfo?) -> Void) {
        let isNew = lock.withLock {
            opens[key] = reply
            return held.insert(key).inserted
        }
        let frames = ContentFilter.marked(key).frames
        source.open(frames)
        if !isNew { source.close(frames) }
    }

    func frames(_ key: String, first: Int, count: Int, step: Int, width: Int, height: Int, reply: @escaping @Sendable (LoomFrameBytes?) -> Void) {
        let request = lock.withLock {
            last += 1
            requests[last] = (key, reply)
            return last
        }
        source.frames(request, key: ContentFilter.marked(key).frames, first: first, count: count, step: step, width: Int32(width), height: Int32(height))
    }

    func close(_ key: String) {
        let isHeld = lock.withLock {
            opens[key] = nil
            requests = requests.filter { $0.value.key != key }
            return held.remove(key) != nil
        }
        if isHeld { source.close(ContentFilter.marked(key).frames) }
    }

    func opened(_ key: String, info: FrameSourceInfo) {
        answer(key, LoomFrameInfo(width: Int(info.width), height: Int(info.height), frames: info.frames ?? 1, rate: Int(info.rate), tintable: info.tintable))
    }

    func openFailed(_ key: String, reason: FrameSourceFailure) { answer(key, nil) }

    private func answer(_ key: String, _ info: LoomFrameInfo?) {
        let answers = lock.withLock {
            opens.filter { ContentFilter.marked($0.key).frames == key }.map { name, reply in
                opens[name] = nil
                return (reply, info == nil && held.remove(name) != nil)
            }
        }
        for (reply, isLost) in answers {
            if isLost { source.close(key) }
            reply(info)
        }
    }

    func frames(_ request: UInt64, pixels: FrameSourcePixels) {
        guard let (key, reply) = lock.withLock({ requests.removeValue(forKey: request) }) else { return }
        var data = Array(pixels.bytes)
        if pixels.rowBytes > 0 { ContentFilter.marked(key).filter.applyBGRA(&data, width: pixels.rowBytes / 4, height: data.count / pixels.rowBytes, bytesPerRow: pixels.rowBytes) }
        reply(LoomFrameBytes(rowBytes: pixels.rowBytes, data: data))
    }

    func framesFailed(_ request: UInt64, reason: FrameSourceFailure) { lock.withLock { requests.removeValue(forKey: request) }?.reply(nil) }
}

import Foundation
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

    func open(_ key: String, reply: @escaping @Sendable (LoomFrameInfo?) -> Void) {
        let isNew = lock.withLock {
            opens[key] = reply
            return held.insert(key).inserted
        }
        source.open(key)
        if !isNew { source.close(key) }
    }

    func frames(_ key: String, first: Int, count: Int, step: Int, width: Int, height: Int, reply: @escaping @Sendable (LoomFrameBytes?) -> Void) {
        let request = lock.withLock {
            last += 1
            requests[last] = (key, reply)
            return last
        }
        source.frames(request, key: key, first: first, count: count, step: step, width: Int32(width), height: Int32(height))
    }

    func close(_ key: String) {
        let isHeld = lock.withLock {
            opens[key] = nil
            requests = requests.filter { $0.value.key != key }
            return held.remove(key) != nil
        }
        if isHeld { source.close(key) }
    }

    func opened(_ key: String, info: FrameSourceInfo) {
        answer(key, LoomFrameInfo(width: Int(info.width), height: Int(info.height), frames: info.frames ?? 1, rate: Int(info.rate), tintable: info.tintable))
    }

    func openFailed(_ key: String, reason: FrameSourceFailure) { answer(key, nil) }

    private func answer(_ key: String, _ info: LoomFrameInfo?) {
        guard let (reply, isLost) = lock.withLock({
            opens.removeValue(forKey: key).map { ($0, info == nil && held.remove(key) != nil) }
        }) else { return }
        if isLost { source.close(key) }
        reply(info)
    }

    func frames(_ request: UInt64, pixels: FrameSourcePixels) {
        lock.withLock { requests.removeValue(forKey: request) }?.reply(LoomFrameBytes(rowBytes: pixels.rowBytes, data: Array(pixels.bytes)))
    }

    func framesFailed(_ request: UInt64, reason: FrameSourceFailure) { lock.withLock { requests.removeValue(forKey: request) }?.reply(nil) }
}

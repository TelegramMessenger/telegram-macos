import Foundation
import PlatformServices

public final class Shared<Value> {
    private let condition = NSCondition()
    private var stored: Value

    public init(_ value: Value) { stored = value }

    public var value: Value { change { $0 } }

    @discardableResult public func change<Result>(_ body: (inout Value) -> Result) -> Result {
        condition.lock()
        defer {
            condition.broadcast()
            condition.unlock()
        }
        return body(&stored)
    }

    public func wait(seconds: Double = 20, until isDone: (Value) -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        condition.lock()
        defer { condition.unlock() }
        while !isDone(stored) {
            guard condition.wait(until: end) else { return isDone(stored) }
        }
        return true
    }
}

public final class FakeCallSoundSource: DesktopCallSoundSource {
    public let chunks = Shared<[[Float]?]>([])
    public let closings = Shared(0)
    public let isCloseHeld = Shared(false)
    public let closeCalls = Shared(0)

    public func play(_ sound: [Float]?) { chunks.change { $0.append(sound) } }

    public func pass(_ level: Float) -> Bool {
        play([Float](repeating: level, count: 960))
        return (0 ..< 2).allSatisfy { _ in
            play([])
            return chunks.wait { $0.isEmpty }
        }
    }

    public func close() {
        closeCalls.change { $0 += 1 }
        _ = isCloseHeld.wait { !$0 }
        closings.change { $0 += 1 }
    }

    public func read() -> [Float]? {
        guard chunks.wait(seconds: 0.01, until: { !$0.isEmpty }) else { return [] }
        return chunks.change { $0.removeFirst() }
    }
}

open class FakeCallSoundHost {
    public let failures = Shared<[PlatformCallSoundError]>([])
    public let isHeld = Shared(false)
    public let attempts = Shared(0)
    public let sources = Shared<[FakeCallSoundSource]>([])

    public init() {}

    public func openSource() throws -> FakeCallSoundSource {
        attempts.change { $0 += 1 }
        _ = isHeld.wait { !$0 }
        if let failure = failures.change({ $0.isEmpty ? nil : $0.removeFirst() }) { throw failure }
        guard sources.value.allSatisfy({ $0.closings.value == 1 }) else { throw PlatformCallSoundError.coreAudio("listen twice", -1) }
        let source = FakeCallSoundSource()
        sources.change { $0.append(source) }
        return source
    }
}

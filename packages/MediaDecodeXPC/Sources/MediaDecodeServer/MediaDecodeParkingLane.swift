import BoundedMemory
import Foundation
import MediaDecodeXPC
import PlatformServices

final class MediaDecodeParkingLane<Answer> {
    enum Step {
        case parked(MediaDecodeNeed, partial: Answer?)
        case finished(Answer)
    }

    private enum Phase {
        case idle, running
        case parked(MediaDecodeNeed, Answer?)
        case supplied(Data?)
        case finished(Answer)
    }

    private let queue = DispatchQueue(label: "org.telegram.MediaDecode.item", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private let condition = NSCondition()
    private var phase = Phase.idle
    private var onIdle: (() -> Bool)?
    private var isAwaited = false
    private var cancelled = false
    #if os(macOS) && !LOOM_PORTABLE
    private var owner = BoardCrashMarker.current
    #else
    private var owner = IsolatedCrashOwner.current()
    #endif

    var isCancelled: Bool { condition.withLock { cancelled } }

    func whenIdle(_ body: @escaping () -> Bool) -> Bool {
        condition.withLock {
            guard !cancelled else { return false }
            switch phase {
            case .idle:
                return body()
            case .parked:
                return false
            case .running, .supplied, .finished:
                guard onIdle == nil else { return false }
                onIdle = body
                return true
            }
        }
    }

    func start(_ job: @escaping () -> Answer) -> Step? {
        condition.withLock {
            guard case .idle = phase, !cancelled else { return nil }
            phase = .running
            let work = {
                let answer = job()
                self.condition.withLock {
                    self.phase = .finished(answer)
                    self.condition.broadcast()
                }
            }
            #if os(macOS) && !LOOM_PORTABLE
            queue.async(execute: BoardCrashMarker.carrying(work))
            #else
            let carried = IsolatedCrashOwner.current()
            queue.async {
                IsolatedCrashOwner.adopt(carried)
                defer { IsolatedCrashOwner.adopt(0) }
                work()
            }
            #endif
            return step()
        }
    }

    func supply(offset: Int64, bytes: Data?) -> Step? {
        condition.withLock {
            guard case let .parked(need, _) = phase, need.offset == offset, (bytes?.count ?? 0) <= need.count else { return nil }
            resume(with: bytes)
            return step()
        }
    }

    func input(_ need: MediaDecodeNeed, partial: Answer?) -> Data? {
        condition.withLock {
            guard !cancelled else { return nil }
            phase = .parked(need, partial)
            condition.broadcast()
            while true {
                if case let .supplied(bytes) = phase {
                    phase = .running
                    #if os(macOS) && !LOOM_PORTABLE
                    BoardCrashMarker.adopt(owner)
                    #else
                    IsolatedCrashOwner.adopt(owner)
                    #endif
                    return bytes
                }
                condition.wait()
            }
        }
    }

    func cancel() {
        condition.withLock {
            cancelled = true
            onIdle = nil
            if case .parked = phase { resume(with: nil) }
            while true {
                switch phase {
                case .idle: return
                case .finished where !isAwaited: phase = .idle
                default: condition.wait()
                }
            }
        }
    }

    private func resume(with bytes: Data?) {
        #if os(macOS) && !LOOM_PORTABLE
        owner = BoardCrashMarker.current
        #else
        owner = IsolatedCrashOwner.current()
        #endif
        phase = .supplied(bytes)
        condition.broadcast()
    }

    private func step() -> Step {
        isAwaited = true
        defer { isAwaited = false }
        while true {
            switch phase {
            case let .parked(need, partial): return .parked(need, partial: partial)
            case let .finished(answer):
                phase = .idle
                _ = onIdle?()
                onIdle = nil
                condition.broadcast()
                return .finished(answer)
            default: condition.wait()
            }
        }
    }
}

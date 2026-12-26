import Foundation
import PlatformServices

public enum WindowsMicrophoneEnd: UInt32, Sendable {
    case denied = 1, lost = 2, unavailable = 3, overrun = 4
}

public enum WindowsMicrophoneReply: Equatable, Sendable {
    case sound([UInt8])
    case routeChanged
    case nothing
    case ended(WindowsMicrophoneEnd)
}

public protocol WindowsMicrophoneSource: AnyObject {
    var sampleRate: Int { get }
    func read() -> WindowsMicrophoneReply
    func close()
}

public protocol WindowsMicrophoneHost: AnyObject {
    func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure>
}

public struct WindowsMicrophoneFailure: Error, Equatable {
    public let end: WindowsMicrophoneEnd

    public init(_ end: WindowsMicrophoneEnd) { self.end = end }
}

public final class WindowsMicrophone: PlatformMicrophone {
    public var sampleRate: Int { source.sampleRate }
    private let source: WindowsMicrophoneSource
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var handler: ((PlatformMicrophoneEvent) -> Void)?
    private var isScheduled = false

    private final class Listener {
        private let lock = NSLock()
        private weak var microphone: WindowsMicrophone?

        func listen(_ microphone: WindowsMicrophone) { lock.withLock { self.microphone = microphone } }
        func ready() { lock.withLock { microphone }?.schedule() }
    }

    public static func start(_ host: WindowsMicrophoneHost, uniqueID: String?, on queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> WindowsMicrophone {
        let listener = Listener()
        switch host.open(endpoint: uniqueID, ready: listener.ready) {
        case let .failure(failure): throw failure.end == .denied ? PlatformMicrophoneError.denied : .unavailable
        case let .success(source):
            let microphone = WindowsMicrophone(source, queue, handler)
            listener.listen(microphone)
            microphone.schedule()
            return microphone
        }
    }

    private init(_ source: WindowsMicrophoneSource, _ queue: DispatchQueue, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) {
        (self.source, self.queue, self.handler) = (source, queue, handler)
    }

    deinit { stop() }

    public func stop() { finish(lost: false) }

    private func finish(lost: Bool) {
        var stopped: ((PlatformMicrophoneEvent) -> Void)?
        lock.withLock { swap(&handler, &stopped) }
        guard let stopped else { return }
        if lost { stopped(.lost) }
        withExtendedLifetime(stopped) { source.close() }
    }

    private func schedule() {
        let isFirst: Bool = lock.withLock {
            guard handler != nil, !isScheduled else { return false }
            isScheduled = true
            return true
        }
        if isFirst { queue.async { [weak self] in self?.deliver() } }
    }

    private func deliver() {
        lock.withLock { isScheduled = false }
        while let handler = lock.withLock({ self.handler }) {
            switch source.read() {
            case .nothing: return
            case let .sound(bytes): handler(.sound(bytes))
            case .routeChanged: handler(.routeChanged)
            case .ended: return finish(lost: true)
            }
        }
    }
}

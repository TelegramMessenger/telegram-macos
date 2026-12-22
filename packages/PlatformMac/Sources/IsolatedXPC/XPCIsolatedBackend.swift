import Darwin
import Foundation
import PlatformServices

@objc(TGIsolatedAppXPC) protocol IsolatedAppXPC {
    func receive(_ frame: Data)
}

@objc(TGIsolatedHelperXPC) protocol IsolatedHelperXPC {
    func receive(_ frame: Data)
    func stop()
}

public final class XPCIsolatedBackend: IsolatedBackend {
    private let connect: (String) -> NSXPCConnection?
    private let lock = NSLock()
    private var links: [String: XPCIsolatedLink] = [:]

    public init(connect: @escaping (String) -> NSXPCConnection? = XPCIsolatedBackend.embeddedService) { self.connect = connect }

    public static func embeddedService(_ name: String) -> NSXPCConnection? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(name).xpc", isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier.map { NSXPCConnection(serviceName: $0) }
    }

    public func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        guard let connection = connect(helper.name) else { throw IsolatedServiceError.unavailable }
        let link = XPCIsolatedLink(connection, events: events)
        let previous = lock.withLock { () -> XPCIsolatedLink? in
            defer { links[helper.name] = link }
            return links[helper.name]
        }
        if let previous { previous.whenEnded(link.open) } else { link.open() }
        return link
    }
}

private final class XPCIsolatedLink: NSObject, IsolatedConnection, IsolatedAppXPC {
    private enum Phase {
        case waiting([Data]), open, stopping, ended
    }

    private static let stopGrace: TimeInterval = 0.25
    private let queue = DispatchQueue(label: "org.telegram.IsolatedXPC", qos: .userInitiated)
    private let connection: NSXPCConnection
    private var events: ((IsolatedConnectionEvent) -> Void)?
    private var phase = Phase.waiting([])
    private var onEnd: [() -> Void] = []

    init(_ connection: NSXPCConnection, events: @escaping (IsolatedConnectionEvent) -> Void) {
        self.connection = connection
        self.events = events
    }

    func open() {
        queue.async { [self] in
            guard case let .waiting(frames) = phase else { return }
            phase = .open
            connection.exportedInterface = NSXPCInterface(with: IsolatedAppXPC.self)
            connection.exportedObject = self
            connection.remoteObjectInterface = NSXPCInterface(with: IsolatedHelperXPC.self)
            connection.interruptionHandler = { [weak self] in self?.end() }
            connection.invalidationHandler = { [weak self] in self?.end() }
            connection.resume()
            for frame in frames { remote?.receive(frame) }
        }
    }

    func whenEnded(_ action: @escaping () -> Void) {
        queue.async { [self] in
            if case .ended = phase { action() } else { onEnd.append(action) }
        }
    }

    func send(_ frame: Data) {
        queue.async { [self] in
            switch phase {
            case let .waiting(frames): phase = .waiting(frames + [frame])
            case .open: remote?.receive(frame)
            case .stopping, .ended: break
            }
        }
    }

    func terminate() {
        queue.async { [self] in
            events = nil
            switch phase {
            case .waiting:
                connection.resume()
                finish()
            case .open:
                phase = .stopping
                remote?.stop()
                queue.asyncAfter(deadline: .now() + Self.stopGrace) { self.killHelper() }
                queue.asyncAfter(deadline: .now() + 2 * Self.stopGrace) { self.finish() }
            case .stopping, .ended: break
            }
        }
    }

    func receive(_ frame: Data) {
        queue.async { [self] in
            guard frame.count <= IsolatedFrame.maximumBytes else { return finish() }
            events?(.received(frame))
        }
    }

    private var remote: IsolatedHelperXPC? {
        connection.remoteObjectProxyWithErrorHandler { [weak self] _ in self?.end() } as? IsolatedHelperXPC
    }

    private func end() { queue.async { self.finish() } }

    private func killHelper() {
        guard case .stopping = phase, connection.processIdentifier > 0, connection.processIdentifier != getpid() else { return }
        kill(connection.processIdentifier, SIGKILL)
    }

    private func finish() {
        if case .ended = phase { return }
        phase = .ended
        connection.invalidate()
        let events = self.events, onEnd = self.onEnd
        self.events = nil
        self.onEnd = []
        events?(.closed)
        onEnd.forEach { $0() }
    }
}

import Darwin
import Foundation
import IOSurface
import PlatformServices

public final class XPCIsolatedBackend: IsolatedBackend {
    public let carriesAttachments = true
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
        let link = XPCIsolatedLink(connection, board: helper.blamesCrashes ? CrashBoard() : nil, events: events)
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
        case waiting([IsolatedMessage]), open, stopping, ended
    }

    private static let stopGrace: TimeInterval = 0.25
    private let queue = DispatchQueue(label: "org.telegram.IsolatedXPC", qos: .userInitiated)
    private let connection: NSXPCConnection
    private let board: CrashBoard?
    private var events: ((IsolatedConnectionEvent) -> Void)?
    private var phase = Phase.waiting([])
    private var remote: IsolatedHelperXPC?
    private var holdsPriority = false
    private var onEnd: [() -> Void] = []

    init(_ connection: NSXPCConnection, board: CrashBoard?, events: @escaping (IsolatedConnectionEvent) -> Void) {
        self.connection = connection
        self.board = board
        self.events = events
    }

    func open() {
        queue.async { [self] in
            guard case let .waiting(frames) = phase else { return }
            phase = .open
            connection.exportedInterface = IsolatedAttachments.appInterface
            connection.exportedObject = self
            connection.remoteObjectInterface = IsolatedAttachments.helperInterface
            connection.interruptionHandler = { [weak self] in self?.end() }
            connection.invalidationHandler = { [weak self] in self?.end() }
            connection.resume()
            remote = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in self?.end() } as? IsolatedHelperXPC
            if let board { remote?.attach(crashBoard: board.surface) }
            for frame in frames { deliver(frame) }
            if holdsPriority { remote?.holdPriority {} }
        }
    }

    func holdPriority(_ held: Bool) {
        queue.async { [self] in
            guard holdsPriority != held else { return }
            holdsPriority = held
            guard case .open = phase else { return }
            if held { remote?.holdPriority {} } else { remote?.releasePriority() }
        }
    }

    func whenEnded(_ action: @escaping () -> Void) {
        queue.async { [self] in
            if case .ended = phase { action() } else { onEnd.append(action) }
        }
    }

    func send(_ frame: Data) { send(frame, attachments: IsolatedAttachments()) }

    func send(_ frame: Data, attachments: IsolatedAttachments) {
        let message = IsolatedMessage(frame, attachments: attachments)
        queue.sync {
            switch phase {
            case let .waiting(frames): phase = .waiting(frames + [message])
            case .open: deliver(message)
            case .stopping, .ended: break
            }
        }
    }

    private func deliver(_ message: IsolatedMessage) {
        if message.attachments.isEmpty {
            remote?.receive(message.data)
        } else {
            remote?.receive(message.data, files: message.attachments.files, surfaces: message.attachments.ioSurfaces)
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
        queue.sync {
            guard frame.count <= IsolatedFrame.maximumBytes else { return finish() }
            events?(.received(frame))
        }
    }

    func receive(_ frame: Data, files: [FileHandle], surfaces: [IOSurface]) {
        queue.sync {
            guard frame.count <= IsolatedFrame.maximumBytes, let attachments = IsolatedAttachments(received: files, surfaces) else { return finish() }
            surfaces.forEach(IOSurfaceRemoveAllValues)
            events?(.attached(frame, attachments))
        }
    }

    private func end() { queue.async { self.finish() } }

    private func killHelper() {
        guard case .stopping = phase, connection.processIdentifier > 0, connection.processIdentifier != getpid() else { return }
        kill(connection.processIdentifier, SIGKILL)
    }

    private func finish() {
        if case .ended = phase { return }
        phase = .ended
        remote = nil
        connection.invalidate()
        let events = self.events, onEnd = self.onEnd
        self.events = nil
        self.onEnd = []
        events?(board.map { .crashed($0.culprits) } ?? .closed)
        onEnd.forEach { $0() }
    }
}

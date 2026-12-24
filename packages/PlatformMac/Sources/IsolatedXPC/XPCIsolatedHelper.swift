import BoundedMemory
import Darwin
import Foundation
import IOSurface
import PlatformServices
import ServiceSandbox
import XPC

public final class XPCIsolatedHelper: NSObject, NSXPCListenerDelegate, IsolatedHelperXPC {
    private let helper: IsolatedHelper
    private let willServe: () -> Void
    private let exit: () -> Void
    private let work: IsolatedHelperHost.MessageWork
    private let channels: IsolatedChannelHost?
    private let lock = NSLock()
    private var onRelease: (() -> Void)?
    private var host: IsolatedHelperHost?
    private var board: CrashBoard?

    convenience init(_ helper: IsolatedHelper, exit: @escaping () -> Void, channels: IsolatedChannelHost? = nil, work: @escaping IsolatedHelperHost.Work) {
        self.init(helper, exit: exit, channels: channels, messageWork: { request, isCancelled in work(request, isCancelled).map { IsolatedMessage($0) } })
    }

    init(_ helper: IsolatedHelper, willServe: @escaping () -> Void = {}, exit: @escaping () -> Void, channels: IsolatedChannelHost? = nil, messageWork work: @escaping IsolatedHelperHost.MessageWork) {
        self.helper = helper
        self.channels = channels
        self.willServe = willServe
        self.exit = exit
        self.work = work
    }

    public static func run(_ helper: IsolatedHelper, prepare: () -> Void = {}, willServe: @escaping () -> Void = {}, channels: IsolatedChannelHost? = nil,
                           work: @escaping IsolatedHelperHost.Work) -> Never {
        run(helper, prepare: prepare, willServe: willServe, channels: channels, messageWork: { request, isCancelled in work(request, isCancelled).map { IsolatedMessage($0) } })
    }

    public static func run(_ helper: IsolatedHelper, prepare: () -> Void = {}, holdsTransaction: Bool = false, willServe: @escaping () -> Void = {}, channels: IsolatedChannelHost? = nil,
                           messageWork work: @escaping IsolatedHelperHost.MessageWork) -> Never {
        guard ServiceSandbox.isActive else { _exit(EXIT_FAILURE) }
        prepare()
        if helper.blamesCrashes { BoardCrashMarker.install(culprit: CrashBoard.crashed) }
        let service = XPCIsolatedHelper(helper, willServe: holdsTransaction ? { xpc_transaction_begin(); willServe() } : willServe, exit: { _exit(EXIT_SUCCESS) }, channels: channels, messageWork: { request, isCancelled in
            xpc_transaction_begin()
            defer { xpc_transaction_end() }
            return work(request, isCancelled)
        })
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        _exit(EXIT_FAILURE)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let accepted = lock.withLock { () -> Bool in
            guard host == nil else { return false }
            host = IsolatedHelperHost(helper: helper, sendMessage: { [weak connection] message in
                let app = connection?.remoteObjectProxy as? IsolatedAppXPC
                if message.attachments.isEmpty { return app?.receive(message.data) ?? () }
                app?.receive(message.data, files: message.attachments.files, surfaces: message.attachments.ioSurfaces)
            }, exit: exit, channels: channels, messageWork: { [weak self, work] request, isCancelled in
                guard let board = self?.board else { return work(request, isCancelled) }
                return board.track(request.id) { work(request, isCancelled) }
            })
            return true
        }
        guard accepted else { return false }
        willServe()
        connection.exportedInterface = IsolatedAttachments.helperInterface
        connection.exportedObject = self
        connection.remoteObjectInterface = IsolatedAttachments.appInterface
        connection.interruptionHandler = exit
        connection.invalidationHandler = exit
        connection.resume()
        return true
    }

    func receive(_ frame: Data) { lock.withLock { host }?.receive(frame) }

    func receive(_ frame: Data, files: [FileHandle], surfaces: [IOSurface]) {
        guard let attachments = IsolatedAttachments(received: files, surfaces) else { return exit() }
        lock.withLock { host }?.receive(frame, attachments: attachments)
    }

    func attach(crashBoard surface: IOSurface) {
        guard helper.blamesCrashes, let board = CrashBoard(surface) else { return exit() }
        self.board = board
        BoardCrashMarker.markUnattributed(in: board.unattributed)
    }

    func holdPriority(_ onRelease: @escaping () -> Void) { swapHold(onRelease) }
    func releasePriority() { swapHold(nil) }

    private func swapHold(_ next: (() -> Void)?) {
        lock.withLock { () -> (() -> Void)? in
            defer { onRelease = next }
            return onRelease
        }?()
    }

    func stop() { exit() }
}

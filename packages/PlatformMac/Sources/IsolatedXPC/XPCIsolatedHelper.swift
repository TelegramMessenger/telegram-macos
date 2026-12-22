import Darwin
import Foundation
import PlatformServices
import Security
import XPC

public final class XPCIsolatedHelper: NSObject, NSXPCListenerDelegate, IsolatedHelperXPC {
    private let helper: IsolatedHelper
    private let willServe: () -> Void
    private let exit: () -> Void
    private let work: IsolatedHelperHost.Work
    private let lock = NSLock()
    private var host: IsolatedHelperHost?

    init(_ helper: IsolatedHelper, willServe: @escaping () -> Void = {}, exit: @escaping () -> Void, work: @escaping IsolatedHelperHost.Work) {
        self.helper = helper
        self.willServe = willServe
        self.exit = exit
        self.work = work
    }

    public static func run(_ helper: IsolatedHelper, prepare: () -> Void = {}, willServe: @escaping () -> Void = {},
                           work: @escaping IsolatedHelperHost.Work) -> Never {
        guard isSandboxed else { _exit(EXIT_FAILURE) }
        prepare()
        let service = XPCIsolatedHelper(helper, willServe: willServe, exit: { _exit(EXIT_SUCCESS) }) { request, isCancelled in
            xpc_transaction_begin()
            defer { xpc_transaction_end() }
            return work(request, isCancelled)
        }
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        _exit(EXIT_FAILURE)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let accepted = lock.withLock { () -> Bool in
            guard host == nil else { return false }
            host = IsolatedHelperHost(helper: helper, send: { [weak connection] frame in
                (connection?.remoteObjectProxy as? IsolatedAppXPC)?.receive(frame)
            }, exit: exit, work: work)
            return true
        }
        guard accepted else { return false }
        willServe()
        connection.exportedInterface = NSXPCInterface(with: IsolatedHelperXPC.self)
        connection.exportedObject = self
        connection.remoteObjectInterface = NSXPCInterface(with: IsolatedAppXPC.self)
        connection.interruptionHandler = exit
        connection.invalidationHandler = exit
        connection.resume()
        return true
    }

    private static var isSandboxed: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) as? Bool == true,
              ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil,
              let user = getpwuid(getuid()), let home = user.pointee.pw_dir else { return false }
        guard let directory = opendir(home) else { return true }
        closedir(directory)
        return false
    }

    func receive(_ frame: Data) { lock.withLock { host }?.receive(frame) }
    func stop() { exit() }
}

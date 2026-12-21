import PlatformMac
import Foundation
import Security
import WidgetRenderXPC

public final class WidgetRenderService: NSObject, NSXPCListenerDelegate {
    public static func prepareApplication() {
        MacPlatform.install()
        Platform.current.application.setActivationPolicy(.prohibited)
    }

    public var requiresSandbox = true
    private let connectionsLock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]

    func invalidateAll() {
        connectionsLock.lock()
        let all = Array(connections.values)
        connectionsLock.unlock()
        all.forEach { $0.invalidate() }
    }

    public override init() {
        super.init()
    }

    public var hasSessions: Bool {
        connectionsLock.lock()
        defer { connectionsLock.unlock() }
        return !connections.isEmpty
    }

    public func renderSession(for connection: NSXPCConnection) -> (session: NSObject & WidgetRenderServiceXPC, close: () -> Void) {
        let client = connection.remoteObjectProxyWithErrorHandler { _ in } as? WidgetRenderClientXPC
        let session = WidgetRenderSession(client: client, permitted: !requiresSandbox || WidgetRenderSandbox.isSandboxed)
        let key = ObjectIdentifier(connection)
        connectionsLock.lock()
        connections[key] = connection
        connectionsLock.unlock()
        return (session, { [weak self] in
            self?.connectionsLock.lock()
            self?.connections.removeValue(forKey: key)
            self?.connectionsLock.unlock()
            DispatchQueue.main.async {
                session.destroyOnMain()
            }
        })
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = WidgetRenderXPCInterface.service()
        connection.remoteObjectInterface = WidgetRenderXPCInterface.client()
        let made = renderSession(for: connection)
        connection.exportedObject = made.session
        connection.invalidationHandler = made.close
        connection.interruptionHandler = made.close
        connection.resume()
        return true
    }
}

enum WidgetRenderSandbox {
    static let isSandboxed: Bool = {
        return hasSandboxEntitlement && ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }()

    static var hasSandboxEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) else {
            return false
        }
        return (value as? Bool) == true
    }
}

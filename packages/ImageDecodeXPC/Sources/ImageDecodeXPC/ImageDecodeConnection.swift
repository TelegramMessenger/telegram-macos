import Foundation

public protocol ImageDecodeConnection: AnyObject {
    var processIdentifier: Int32 { get }
    func open(onClose: @escaping () -> Void)
    func service(blocking: Bool, onError: @escaping (Error) -> Void) -> ImageDecodeServiceXPC?
    func invalidate()
}

#if os(macOS)
extension NSXPCConnection: ImageDecodeConnection {
    public func open(onClose: @escaping () -> Void) {
        remoteObjectInterface = ImageDecodeLimits.interface()
        (interruptionHandler, invalidationHandler) = (onClose, onClose)
        resume()
    }

    public func service(blocking: Bool, onError: @escaping (Error) -> Void) -> ImageDecodeServiceXPC? {
        (blocking ? synchronousRemoteObjectProxyWithErrorHandler(onError) : remoteObjectProxyWithErrorHandler(onError)) as? ImageDecodeServiceXPC
    }
}
#endif

#if !os(macOS)
public extension ImageDecodeClient {
    static func inProcess(_ service: @escaping () -> ImageDecodeServiceXPC) -> ImageDecodeClient { ImageDecodeClient { ImageDecodeInProcessConnection(service()) } }
}
#endif

final class ImageDecodeInProcessConnection: ImageDecodeConnection {
    let processIdentifier = ProcessInfo.processInfo.processIdentifier
    private let target: ImageDecodeServiceTransport

    init(_ service: ImageDecodeServiceXPC) { target = ImageDecodeServiceTransport(service, inProcess: true) }

    func open(onClose _: @escaping () -> Void) {}
    func service(blocking _: Bool, onError _: @escaping (Error) -> Void) -> ImageDecodeServiceXPC? { target }
    func invalidate() { target.invalidate() }
}

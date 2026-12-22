import Foundation
import IOSurface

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

final class ImageDecodeInProcessConnection: ImageDecodeConnection, ImageDecodeServiceXPC {
    let processIdentifier = ProcessInfo.processInfo.processIdentifier
    private let queue = DispatchQueue(label: "org.telegram.ImageDecode.inProcess", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var target: ImageDecodeServiceTransport?

    init(_ service: ImageDecodeServiceXPC) { target = ImageDecodeServiceTransport(service) }

    func open(onClose _: @escaping () -> Void) {}
    func service(blocking _: Bool, onError _: @escaping (Error) -> Void) -> ImageDecodeServiceXPC? { self }
    func invalidate() { queue.async { self.target = nil } }
    private func send(_ call: @escaping (ImageDecodeServiceTransport) -> Void) { queue.async { self.target.map(call) } }

    func decodeMessage(_ header: Data, imageData: Data, slot: Int32, sequence: UInt64, reply: @escaping (IOSurface?, Data?, Data?) -> Void) {
        send { $0.decodeMessage(header, imageData: imageData, slot: slot, sequence: sequence, reply: reply) }
    }
    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        send { $0.decode(data, options: options, slot: slot, reply: reply) }
    }
    func skipSequence(_ sequence: UInt64, reply: @escaping () -> Void) { send { $0.skipSequence(sequence, reply: reply) } }
    func setVisibleConsumer(_ visible: Bool) { send { $0.setVisibleConsumer(visible) } }
    func ping(reply: @escaping (Bool) -> Void) { send { $0.ping(reply: reply) } }
    func pingProgress(reply: @escaping (Bool, UInt64) -> Void) { send { $0.pingProgress(reply: reply) } }
    func memory(reply: @escaping (UInt64) -> Void) { send { $0.memory(reply: reply) } }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { send { $0.loadedFrameworks(reply: reply) } }
    func attachBoard(_ board: IOSurface) { send { $0.attachBoard(board) } }
}

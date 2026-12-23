import Foundation
import ImageDecodeValidation
import IOSurface

public final class ImageDecodeServiceTransport: NSObject, ImageDecodeServiceXPC {
    private static let progressLock = NSLock()
    private static var completedWork: UInt64 = 0
    private let delivery: ImageDecodeDelivery<ImageDecodeServiceXPC>

    public init(_ service: ImageDecodeServiceXPC, inProcess: Bool = false) {
        delivery = ImageDecodeDelivery(service, inProcess: inProcess)
    }

    public func invalidate() { delivery.invalidate() }

    public func decode(_ data: Data, options: NSDictionary, slot: Int32, sequence: UInt64, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        delivery.decode(sequence, rejected: {
            Self.noteReply()
            reply(nil, nil, nil)
        }) { $0.decode(data, options: options, slot: slot, reply: Self.tracking(reply)) }
    }

    public func skipSequence(_ sequence: UInt64, reply: @escaping () -> Void) { delivery.skip(sequence, reply: reply) }
    public func ping(reply: @escaping (Bool) -> Void) { delivery.send { $0.ping(reply: reply) } }
    public func pingProgress(reply: @escaping (Bool, UInt64) -> Void) {
        delivery.send { service in
            service.ping { sandboxed in
                Self.progressLock.lock()
                let completed = Self.completedWork
                Self.progressLock.unlock()
                reply(sandboxed, completed)
            }
        }
    }

    private static func noteReply() {
        progressLock.lock()
        completedWork += 1
        progressLock.unlock()
    }

    private static func tracking(_ reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) -> (IOSurface?, Data?, NSDictionary?) -> Void {
        return { surface, pixels, metadata in
            noteReply()
            reply(surface, pixels, metadata)
        }
    }

    public func attachBoard(_ board: IOSurface) { delivery.send { $0.attachBoard(board) } }
    public func setVisibleConsumer(_ visible: Bool) { delivery.send { $0.setVisibleConsumer?(visible) } }
    public func memory(reply: @escaping (UInt64) -> Void) {
        delivery.send { $0.memory { Self.noteReply(); reply($0) } }
    }
    public func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) {
        delivery.send { $0.loadedFrameworks { Self.noteReply(); reply($0, $1) } }
    }
    public func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        delivery.send { $0.decode(data, options: options, slot: slot, reply: Self.tracking(reply)) }
    }
}

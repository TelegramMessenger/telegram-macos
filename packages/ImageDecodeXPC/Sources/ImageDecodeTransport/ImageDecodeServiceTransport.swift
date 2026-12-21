import Foundation
import IOSurface

public final class ImageDecodeServiceTransport: NSObject, ImageDecodeServiceXPC {
    private static let progressLock = NSLock()
    private static var completedWork: UInt64 = 0
    private let service: ImageDecodeServiceXPC
    private var nextSequence: UInt64 = 0
    private var pending: [UInt64: () -> Void] = [:]

    public init(_ service: ImageDecodeServiceXPC) { self.service = service }

    public func decode(_ data: Data, options: NSDictionary, slot: Int32, sequence: UInt64, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        guard sequence >= nextSequence, sequence - nextSequence < UInt64(ImageDecodeLimits.maximumPending), pending[sequence] == nil else {
            Self.noteReply()
            reply(nil, nil, nil)
            return
        }
        let service = self.service
        pending[sequence] = { service.decode(data, options: options, slot: slot, reply: Self.tracking(reply)) }
        while let send = pending.removeValue(forKey: nextSequence) {
            nextSequence &+= 1
            send()
        }
    }

    public func skipSequence(_ sequence: UInt64, reply: @escaping () -> Void) {
        guard sequence >= nextSequence, sequence - nextSequence < UInt64(ImageDecodeLimits.maximumPending), pending[sequence] == nil else {
            reply()
            return
        }
        pending[sequence] = {}
        while let send = pending.removeValue(forKey: nextSequence) {
            nextSequence &+= 1
            send()
        }
        reply()
    }

    public func ping(reply: @escaping (Bool) -> Void) { service.ping(reply: reply) }
    public func pingProgress(reply: @escaping (Bool, UInt64) -> Void) {
        service.ping { sandboxed in
            Self.progressLock.lock()
            let completed = Self.completedWork
            Self.progressLock.unlock()
            reply(sandboxed, completed)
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
    public func attachBoard(_ board: IOSurface) { service.attachBoard(board) }
    public func setVisibleConsumer(_ visible: Bool) { service.setVisibleConsumer?(visible) }
    public func memory(reply: @escaping (UInt64) -> Void) { service.memory { Self.noteReply(); reply($0) } }
    public func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { service.loadedFrameworks { Self.noteReply(); reply($0, $1) } }
    public func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        service.decode(data, options: options, slot: slot, reply: Self.tracking(reply))
    }
}

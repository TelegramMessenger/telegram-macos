import Foundation
import IOSurface

public final class ImageDecodeServiceTransport: NSObject, ImageDecodeServiceXPC {
    private static let progressLock = NSLock()
    private static var completedWork: UInt64 = 0
    private let service: ImageDecodeServiceXPC
    private var nextSequence: UInt64 = 0
    private var pending: [UInt64: () -> Void] = [:]

    public init(_ service: ImageDecodeServiceXPC) { self.service = service }

    public func decodeMessage(_ header: Data, imageData: Data, slot: Int32, sequence: UInt64, reply: @escaping (IOSurface?, Data?, Data?) -> Void) {
        guard sequence >= nextSequence, sequence - nextSequence < UInt64(ImageDecodeLimits.maximumPending), pending[sequence] == nil else {
            Self.noteReply()
            reply(nil, nil, nil)
            return
        }
        let service = self.service
        pending[sequence] = { Self.dispatchMessage(service: service, header: header, imageData: imageData, slot: slot, reply: Self.trackingMessage(reply)) }
        while let send = pending.removeValue(forKey: nextSequence) {
            nextSequence &+= 1
            send()
        }
    }

    public func decodeMessage(_ header: Data, imageData: Data, slot: Int32, reply: @escaping (IOSurface?, Data?, Data?) -> Void) {
        Self.dispatchMessage(service: service, header: header, imageData: imageData, slot: slot, reply: Self.trackingMessage(reply))
    }

    private static func dispatchMessage(service: ImageDecodeServiceXPC, header: Data, imageData: Data, slot: Int32, reply: @escaping (IOSurface?, Data?, Data?) -> Void) {
        if let handler = service as? ImageDecodeMessageHandler {
            handler.decodeMessage(header, imageData: imageData, slot: slot, reply: reply)
            return
        }
        guard let (requestId, wireOptions) = ImageDecodeWire.decodeRequestHeader(header, inputLength: imageData.count),
              wireOptions.isValid(forInputData: imageData),
              let options = ImageDecodeOptions(wireOptions) else {
            reply(nil, nil, nil)
            return
        }
        service.decode(imageData, options: options.dictionary, slot: slot) { surface, pixels, metadata in
            guard let metadata,
                  let wireReply = ImageDecodeReply(surface: surface, pixels: pixels, metadata: metadata, expectsPixels: wireOptions.operation == .decode, maximumPixelSize: wireOptions.maxPixelSize),
                  wireReply.matches(options: wireOptions, inputLength: imageData.count),
                  let encoded = ImageDecodeWire.encodeReplyHeader(wireReply, operation: wireOptions.operation, id: requestId) else {
                reply(nil, nil, ImageDecodeWire.encodeRejected(operation: wireOptions.operation, id: requestId))
                return
            }
            reply(surface, encoded.pixels, encoded.header)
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

    private static func trackingMessage(_ reply: @escaping (IOSurface?, Data?, Data?) -> Void) -> (IOSurface?, Data?, Data?) -> Void {
        return { surface, pixels, header in
            noteReply()
            reply(surface, pixels, header)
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

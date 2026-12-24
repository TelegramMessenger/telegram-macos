import Foundation
import PlatformServices

public struct DecodedImage: Equatable {
    public static let maximumEdge = 8192
    public static let maximumPixels = 16 << 20

    public let width: Int
    public let height: Int
    public let frameCount: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, pixels: [UInt8], frameCount: Int = 1) {
        guard (1 ... Self.maximumEdge).contains(width), (1 ... Self.maximumEdge).contains(height), width * height <= Self.maximumPixels,
              (1 ... ImageDecodeRequest.maximumFrames).contains(frameCount), pixels.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
        self.frameCount = frameCount
    }
}

public struct ImageDecodeRequest: Equatable {
    public enum Format: UInt32 {
        case automatic = 0, jpeg = 1, png = 2, webP = 3, gif = 4
    }

    public enum Frame: Equatable {
        case milliseconds(Int)
        case index(Int)
    }

    static let headerBytes = 20
    static let version: UInt32 = 0x494D4701
    public static let maximumFrames = 600
    public static let maximumInputBytes = 32 << 20
    public static let maximumEdge = 2048
    public static let maximumFrameMilliseconds = 300_000

    public let maximumEdge: Int
    public let format: Format
    public let frame: Frame
    public let input: Data

    public init?(input: Data, maximumEdge: Int, frameMilliseconds: Int = 0) {
        self.init(input: input, maximumEdge: maximumEdge, format: .automatic, frame: .milliseconds(frameMilliseconds))
    }

    public init?(input: Data, maximumEdge: Int, format: Format, frame: Frame) {
        guard !input.isEmpty, input.count <= Self.maximumInputBytes, (1 ... Self.maximumEdge).contains(maximumEdge) else { return nil }
        switch frame {
        case let .milliseconds(time):
            guard (0 ... Self.maximumFrameMilliseconds).contains(time) else { return nil }
        case let .index(index):
            guard (0 ..< Self.maximumFrames).contains(index) else { return nil }
        }
        self.maximumEdge = maximumEdge
        self.format = format
        self.frame = frame
        self.input = input
    }

    public func accepts(frameCount: Int) -> Bool {
        guard (1 ... Self.maximumFrames).contains(frameCount) else { return false }
        if format == .jpeg || format == .png, frameCount != 1 { return false }
        if case let .index(index) = frame { return index < frameCount }
        return true
    }

    public init?(_ body: Data) {
        var header = body.prefix(Self.headerBytes)
        guard header.take() == Self.version, let edge = header.take().flatMap(Int.init(exactly:)),
              let format = header.take().flatMap(Format.init(rawValue:)),
              let flags = header.take(), flags <= 1, let value = header.take().flatMap(Int.init(exactly:)) else { return nil }
        self.init(input: body.dropFirst(Self.headerBytes), maximumEdge: edge, format: format,
                  frame: flags == 1 ? .index(value) : .milliseconds(value))
    }

    public func encode() -> Data {
        var body = Data(capacity: Self.headerBytes + input.count)
        body.put(Self.version)
        body.put(UInt32(maximumEdge))
        body.put(format.rawValue)
        switch frame {
        case let .milliseconds(time):
            body.put(0)
            body.put(UInt32(time))
        case let .index(index):
            body.put(1)
            body.put(UInt32(index))
        }
        body.append(input)
        return body
    }
}

public enum ImageDecodeReply {
    static let headerBytes = 24
    static let maximumBytes = headerBytes + ImageDecodeRequest.maximumEdge * ImageDecodeRequest.maximumEdge * 4
    private static let premultipliedRGBA8: UInt32 = 1

    public static func encode(_ image: DecodedImage) -> Data {
        var body = Data(capacity: headerBytes + image.pixels.count)
        body.put(ImageDecodeRequest.version)
        body.put(UInt32(image.width))
        body.put(UInt32(image.height))
        body.put(UInt32(image.width * 4))
        body.put(premultipliedRGBA8)
        body.put(UInt32(image.frameCount))
        body.append(contentsOf: image.pixels)
        return body
    }

    static func size(_ body: Data, for request: ImageDecodeRequest) -> (width: Int, height: Int, frames: Int)? {
        var header = body.prefix(headerBytes)
        guard header.take() == ImageDecodeRequest.version, let width = header.take(), let height = header.take(),
              min(width, height) > 0, max(width, height) <= UInt32(request.maximumEdge),
              let stride = header.take(), stride == width * 4, header.take() == premultipliedRGBA8,
              let count = header.take().flatMap(Int.init(exactly:)), request.accepts(frameCount: count),
              body.count - headerBytes == Int(stride) * Int(height) else { return nil }
        return (Int(width), Int(height), count)
    }

    public static func decode(_ body: Data, for request: ImageDecodeRequest) -> DecodedImage? {
        size(body, for: request).flatMap {
            DecodedImage(width: $0.width, height: $0.height, pixels: Array(body.dropFirst(headerBytes)), frameCount: $0.frames)
        }
    }
}

public extension IsolatedOperationID {
    static let imageDecode = IsolatedOperationID(rawValue: 1)
}

public extension IsolatedOperation {
    static let imageDecode = IsolatedOperation(
        id: .imageDecode, maximumRequestBytes: ImageDecodeRequest.headerBytes + ImageDecodeRequest.maximumInputBytes,
        maximumReplyBytes: ImageDecodeReply.maximumBytes, timeLimit: 10,
        validateRequest: { ImageDecodeRequest($0) != nil },
        validateReply: { reply, request in ImageDecodeRequest(request).flatMap { ImageDecodeReply.size(reply, for: $0) } != nil })
}

public extension IsolatedHelper {
    static let imageDecode = IsolatedHelper(name: "ImageDecodeHelper", operations: [.imageDecode, .photoEncode, .qrCodes])
}

public final class ImageDecodeIsolatedClient {
    let service: () -> IsolatedService

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.imageDecode) }) {
        self.service = service
    }

    @discardableResult
    public func decode(_ input: Data, maximumEdge: Int, frameMilliseconds: Int = 0, timeout: TimeInterval = 10,
                       completion: @escaping (Result<DecodedImage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle? {
        decode(input, maximumEdge: maximumEdge, format: .automatic, frame: .milliseconds(frameMilliseconds), timeout: timeout, completion: completion)
    }

    @discardableResult
    public func decode(_ input: Data, maximumEdge: Int, format: ImageDecodeRequest.Format, frame: ImageDecodeRequest.Frame, timeout: TimeInterval = 10,
                       completion: @escaping (Result<DecodedImage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle? {
        guard let request = ImageDecodeRequest(input: input, maximumEdge: maximumEdge, format: format, frame: frame) else {
            completion(.failure(.invalidRequest))
            return nil
        }
        return service().submit(.imageDecode, payload: request.encode(), timeout: timeout) { result in
            completion(result.flatMap { ImageDecodeReply.decode($0, for: request).map { .success($0) } ?? .failure(.invalidReply) })
        }
    }
}

extension Data {
    mutating func put(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    mutating func take() -> UInt32? {
        guard count >= 4 else { return nil }
        let value = prefix(4).reduce(UInt32.zero) { ($0 << 8) | UInt32($1) }
        self = dropFirst(4)
        return value
    }
}

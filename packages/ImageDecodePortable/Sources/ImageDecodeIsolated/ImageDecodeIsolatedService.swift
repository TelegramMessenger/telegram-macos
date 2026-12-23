import Foundation
import PlatformServices

public struct DecodedImage: Equatable {
    public static let maximumEdge = 8192
    public static let maximumPixels = 16 << 20

    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, pixels: [UInt8]) {
        guard (1 ... Self.maximumEdge).contains(width), (1 ... Self.maximumEdge).contains(height), width * height <= Self.maximumPixels,
              pixels.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

public struct ImageDecodeRequest: Equatable {
    static let headerBytes = 8
    public static let maximumInputBytes = 32 << 20
    public static let maximumEdge = 2048
    public static let maximumFrameMilliseconds = 300_000

    public let maximumEdge: Int
    public let frameMilliseconds: Int
    public let input: Data

    public init?(input: Data, maximumEdge: Int, frameMilliseconds: Int = 0) {
        guard !input.isEmpty, input.count <= Self.maximumInputBytes, (1 ... Self.maximumEdge).contains(maximumEdge),
              (0 ... Self.maximumFrameMilliseconds).contains(frameMilliseconds) else { return nil }
        self.maximumEdge = maximumEdge
        self.frameMilliseconds = frameMilliseconds
        self.input = input
    }

    public init?(_ body: Data) {
        var header = body.prefix(Self.headerBytes)
        guard let edge: UInt32 = header.take(), let time: UInt32 = header.take() else { return nil }
        self.init(input: body.dropFirst(Self.headerBytes), maximumEdge: Int(edge), frameMilliseconds: Int(time))
    }

    public func encode() -> Data {
        var body = Data(capacity: Self.headerBytes + input.count)
        body.put(UInt32(maximumEdge))
        body.put(UInt32(frameMilliseconds))
        body.append(input)
        return body
    }
}

public enum ImageDecodeReply {
    static let headerBytes = 8
    static let maximumBytes = headerBytes + ImageDecodeRequest.maximumEdge * ImageDecodeRequest.maximumEdge * 4

    public static func encode(_ image: DecodedImage) -> Data {
        var body = Data(capacity: headerBytes + image.pixels.count)
        body.put(UInt32(image.width))
        body.put(UInt32(image.height))
        body.append(contentsOf: image.pixels)
        return body
    }

    static func size(_ body: Data, for request: ImageDecodeRequest) -> (width: Int, height: Int)? {
        var header = body.prefix(headerBytes)
        guard let width: UInt32 = header.take(), let height: UInt32 = header.take(), min(width, height) > 0,
              max(width, height) <= UInt32(request.maximumEdge), body.count == headerBytes + Int(width) * Int(height) * 4 else { return nil }
        return (Int(width), Int(height))
    }

    public static func decode(_ body: Data, for request: ImageDecodeRequest) -> DecodedImage? {
        size(body, for: request).flatMap { DecodedImage(width: $0.width, height: $0.height, pixels: Array(body.dropFirst(headerBytes))) }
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
    static let imageDecode = IsolatedHelper(name: "ImageDecodeHelper", operations: [.imageDecode, .photoEncode])
}

public final class ImageDecodeIsolatedClient {
    let service: () -> IsolatedService

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.imageDecode) }) {
        self.service = service
    }

    @discardableResult
    public func decode(_ input: Data, maximumEdge: Int, frameMilliseconds: Int = 0, timeout: TimeInterval = 10,
                       completion: @escaping (Result<DecodedImage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle? {
        guard let request = ImageDecodeRequest(input: input, maximumEdge: maximumEdge, frameMilliseconds: frameMilliseconds) else {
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

import Foundation
import PlatformServices

public struct PhotoRequest: Equatable {
    static let headerBytes = 4

    public let maximumEdge: Int
    public let input: Data

    public init?(input: Data, maximumEdge: Int) {
        guard !input.isEmpty, input.count <= ImageDecodeRequest.maximumInputBytes, (1 ... ImageDecodeRequest.maximumEdge).contains(maximumEdge) else { return nil }
        self.maximumEdge = maximumEdge
        self.input = input
    }

    public init?(_ body: Data) {
        var header = body.prefix(Self.headerBytes)
        guard let edge: UInt32 = header.take() else { return nil }
        self.init(input: Data(body.dropFirst(Self.headerBytes)), maximumEdge: Int(edge))
    }

    public func encode() -> Data {
        var body = Data(capacity: Self.headerBytes + input.count)
        body.put(UInt32(maximumEdge))
        body.append(input)
        return body
    }
}

public struct EncodedPhoto: Equatable {
    static let headerBytes = 8
    public static let maximumBytes = 8 << 20

    public let width: Int
    public let height: Int
    public let jpeg: Data

    public init?(width: Int, height: Int, jpeg: Data) {
        guard width > 0, height > 0, jpeg.count <= Self.maximumBytes, jpeg.starts(with: [0xFF, 0xD8, 0xFF]), jpeg.suffix(2).elementsEqual([0xFF, 0xD9]) else { return nil }
        self.width = width
        self.height = height
        self.jpeg = jpeg
    }

    public func encode() -> Data {
        var body = Data(capacity: Self.headerBytes + jpeg.count)
        body.put(UInt32(width))
        body.put(UInt32(height))
        body.append(jpeg)
        return body
    }

    public static func decode(_ body: Data, for request: PhotoRequest) -> EncodedPhoto? {
        var header = body.prefix(headerBytes)
        guard let width: UInt32 = header.take(), let height: UInt32 = header.take(), max(width, height) <= UInt32(request.maximumEdge) else { return nil }
        return EncodedPhoto(width: Int(width), height: Int(height), jpeg: Data(body.dropFirst(headerBytes)))
    }
}

public extension IsolatedOperationID {
    static let photoEncode = IsolatedOperationID(rawValue: 2)
}

public extension IsolatedOperation {
    static let photoEncode = IsolatedOperation(
        id: .photoEncode, maximumRequestBytes: PhotoRequest.headerBytes + ImageDecodeRequest.maximumInputBytes,
        maximumReplyBytes: EncodedPhoto.headerBytes + EncodedPhoto.maximumBytes, timeLimit: 10,
        validateRequest: { PhotoRequest($0) != nil },
        validateReply: { reply, request in PhotoRequest(request).flatMap { EncodedPhoto.decode(reply, for: $0) } != nil })
}

public extension ImageDecodeIsolatedClient {
    @discardableResult
    func photo(_ input: Data, maximumEdge: Int = 1280, timeout: TimeInterval = 20, completion: @escaping (Result<EncodedPhoto, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle? {
        guard let request = PhotoRequest(input: input, maximumEdge: maximumEdge) else {
            completion(.failure(.invalidRequest))
            return nil
        }
        return service().submit(.photoEncode, payload: request.encode(), timeout: timeout) { result in
            completion(result.flatMap { EncodedPhoto.decode($0, for: request).map { .success($0) } ?? .failure(.invalidReply) })
        }
    }
}

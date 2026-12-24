import Foundation
import PlatformServices

public enum QRCodeReply {
    public static let maximumCodes = 64
    static let maximumBytes = 4 + maximumCodes * (cornerWords * 4 + 2 * (4 + maximumPartBytes))
    private static let maximumPartBytes = 3 * 2953
    private static let cornerWords = 8
    private static let unit: UInt32 = 1 << 30

    public static func encode(_ codes: [PlatformQRCode]) -> Data {
        let codes = codes.filter { !$0.text.isEmpty && max($0.text.utf8.count, $0.bytes.count) <= maximumPartBytes }.prefix(maximumCodes)
        var body = Data()
        body.put(UInt32(codes.count))
        for code in codes {
            for corner in [code.topLeft, code.topRight, code.bottomLeft, code.bottomRight] {
                for value in [corner.x, corner.y] { body.put(UInt32(min(max(0, Double(value)), 1) * Double(unit))) }
            }
            for part in [Data(code.text.utf8), code.bytes] {
                body.put(UInt32(part.count))
                body.append(part)
            }
        }
        return body
    }

    public static func decode(_ body: Data) -> [PlatformQRCode]? {
        guard body.count <= maximumBytes else { return nil }
        var rest = body
        guard let count: UInt32 = rest.take(), count <= UInt32(maximumCodes) else { return nil }
        var codes: [PlatformQRCode] = []
        for _ in 0 ..< count {
            var corners: [CGPoint] = []
            for _ in 0 ..< cornerWords / 2 {
                guard let x: UInt32 = rest.take(), let y: UInt32 = rest.take(), max(x, y) <= unit else { return nil }
                corners.append(CGPoint(x: Double(x) / Double(unit), y: Double(y) / Double(unit)))
            }
            guard let text = part(&rest).flatMap({ String(data: $0, encoding: .utf8) }), !text.isEmpty, let bytes = part(&rest) else { return nil }
            codes.append(PlatformQRCode(text: text, bytes: bytes, topLeft: corners[0], topRight: corners[1], bottomLeft: corners[2], bottomRight: corners[3]))
        }
        return rest.isEmpty ? codes : nil
    }

    private static func part(_ rest: inout Data) -> Data? {
        guard let count: UInt32 = rest.take(), count <= UInt32(maximumPartBytes), rest.count >= Int(count) else { return nil }
        defer { rest = rest.dropFirst(Int(count)) }
        return Data(rest.prefix(Int(count)))
    }
}

public extension IsolatedOperationID {
    static let qrCodes = IsolatedOperationID(rawValue: 3)
}

public extension IsolatedOperation {
    static let qrCodes = IsolatedOperation(
        id: .qrCodes, maximumRequestBytes: ImageDecodeRequest.maximumInputBytes, maximumReplyBytes: QRCodeReply.maximumBytes, timeLimit: 10,
        validateRequest: { !$0.isEmpty }, validateReply: { reply, _ in QRCodeReply.decode(reply) != nil })
}

public extension ImageDecodeIsolatedClient {
    @discardableResult
    func qrCodes(in input: Data, timeout: TimeInterval = 10, completion: @escaping (Result<[PlatformQRCode], IsolatedServiceError>) -> Void) -> IsolatedRequestHandle? {
        service().submit(.qrCodes, payload: input, timeout: timeout) { result in
            completion(result.flatMap { QRCodeReply.decode($0).map { .success($0) } ?? .failure(.invalidReply) })
        }
    }
}

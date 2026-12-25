import Foundation

public enum IsolatedFrameError: Error, Equatable {
    case shortLength
    case excessLength
    case wrongMagic
    case unknownVersion(UInt16)
    case unknownKind(UInt8)
    case invalidHeader
    case unexpectedFrame
    case truncated
}

public struct IsolatedFrame: Equatable {
    public static let version: UInt16 = 1
    public static let maximumPayloadBytes = 64 << 20
    public static let maximumBytes = lengthBytes + headerBytes + maximumPayloadBytes
    static let magic: UInt32 = 0x5447_4953
    static let lengthBytes = 4
    static let headerBytes = 32
    static let progressScale: UInt32 = 1_000_000

    enum Kind: UInt8 {
        case start = 1, ready, request, reply, failure, cancel, progress, message
    }

    struct Header: Equatable {
        let kind: Kind
        let generation: UInt64
        var requestID: UInt64 = 0
        var operation = IsolatedOperationID(rawValue: 0)
        var detail: UInt32 = 0
        var payloadBytes = 0

        var isCanonical: Bool {
            let isAddressed = requestID != 0 && operation.rawValue != 0
            guard generation != 0 else { return false }
            switch kind {
            case .start, .ready: return requestID == 0 && operation.rawValue == 0 && detail == 0 && payloadBytes == 0
            case .request: return isAddressed && detail != 0
            case .reply: return isAddressed && detail == 0
            case .failure: return isAddressed && IsolatedFailureCode(rawValue: detail) != nil && payloadBytes == 0
            case .cancel: return isAddressed && detail == 0 && payloadBytes == 0
            case .progress: return isAddressed && detail <= IsolatedFrame.progressScale && payloadBytes == 0
            case .message: return requestID == 0 && operation.rawValue == 0 && detail == 0 && payloadBytes > 0
            }
        }
    }

    let header: Header
    let payload: Data
    var attachments = IsolatedAttachments()

    var message: IsolatedMessage { IsolatedMessage(payload, attachments: attachments) }

    init(_ header: Header, payload: Data = Data()) {
        var header = header
        header.payloadBytes = payload.count
        self.header = header
        self.payload = payload
    }

    var encoded: Data {
        let head = encodedHead
        var bytes = Data(capacity: head.count + payload.count)
        bytes.append(contentsOf: head)
        bytes.append(payload)
        return bytes
    }

    var encodedMessage: IsolatedMessage { IsolatedMessage(encoded, attachments: attachments) }

    var encodedHead: [UInt8] {
        var head: [UInt8] = []
        head.reserveCapacity(Self.lengthBytes + Self.headerBytes)
        head.append(bigEndian: UInt32(Self.headerBytes + payload.count))
        head.append(bigEndian: Self.magic)
        head.append(bigEndian: Self.version)
        head.append(header.kind.rawValue)
        head.append(0)
        head.append(bigEndian: header.generation)
        head.append(bigEndian: header.requestID)
        head.append(bigEndian: header.operation.rawValue)
        head.append(bigEndian: header.detail)
        return head
    }

    static func milliseconds(_ interval: TimeInterval) -> UInt32 {
        UInt32(min(max(1, (interval * 1000).rounded(.up)), IsolatedOperation.maximumTimeLimit * 1000))
    }
}

struct IsolatedFrameDecoder {
    private var buffer = Data()
    private var position = 0
    private var arriving: (header: IsolatedFrame.Header, payload: Data)?
    private var attachments = IsolatedAttachments()
    private var isMixed = false

    private var available: Int { buffer.count - position }

    mutating func append(_ message: IsolatedMessage) {
        isMixed = isMixed || !attachments.isEmpty || (!message.attachments.isEmpty && (available > 0 || arriving != nil))
        attachments = message.attachments
        append(message.data)
    }

    mutating func append(_ bytes: Data) {
        var bytes = bytes
        if let missing = arriving.map({ $0.header.payloadBytes - $0.payload.count }) {
            arriving?.payload.append(bytes.prefix(missing))
            bytes = bytes.dropFirst(missing)
        }
        if available == 0, bytes.startIndex == 0 {
            buffer = bytes
            position = 0
        } else {
            buffer.append(bytes)
        }
    }

    mutating func next(admit: (IsolatedFrame.Header) throws -> Void) throws -> IsolatedFrame? {
        if isMixed { throw IsolatedFrameError.unexpectedFrame }
        guard !attachments.isEmpty else { return try nextFrame(admit: admit) }
        guard var frame = try nextFrame(admit: admit) else { throw IsolatedFrameError.truncated }
        guard available == 0, [.request, .reply, .message].contains(frame.header.kind) else { throw IsolatedFrameError.unexpectedFrame }
        frame.attachments = attachments
        attachments = IsolatedAttachments()
        return frame
    }

    private mutating func nextFrame(admit: (IsolatedFrame.Header) throws -> Void) throws -> IsolatedFrame? {
        if let (header, payload) = arriving {
            guard payload.count == header.payloadBytes else { return nil }
            arriving = nil
            return IsolatedFrame(header, payload: payload)
        }
        guard available >= IsolatedFrame.lengthBytes else { return nil }
        let length = Int(read(0, as: UInt32.self))
        guard length >= IsolatedFrame.headerBytes else { throw IsolatedFrameError.shortLength }
        guard length <= IsolatedFrame.headerBytes + IsolatedFrame.maximumPayloadBytes else { throw IsolatedFrameError.excessLength }
        guard available >= IsolatedFrame.lengthBytes + IsolatedFrame.headerBytes else { return nil }
        let header = try readHeader(payloadBytes: length - IsolatedFrame.headerBytes)
        try admit(header)
        let start = position + IsolatedFrame.lengthBytes + IsolatedFrame.headerBytes
        position = min(start + header.payloadBytes, buffer.count)
        let isWhole = position - start == header.payloadBytes
        var payload = isWhole ? buffer.subdata(in: start..<position) : Data(capacity: header.payloadBytes)
        if !isWhole { payload.append(buffer[start..<position]) }
        if available == 0 {
            buffer = Data()
            position = 0
        } else if position > buffer.count / 2 {
            buffer = buffer.subdata(in: position..<buffer.count)
            position = 0
        }
        if isWhole { return IsolatedFrame(header, payload: payload) }
        arriving = (header, payload)
        return nil
    }

    func finish() throws {
        if available > 0 || arriving != nil { throw IsolatedFrameError.truncated }
    }

    private func readHeader(payloadBytes: Int) throws -> IsolatedFrame.Header {
        guard read(4, as: UInt32.self) == IsolatedFrame.magic else { throw IsolatedFrameError.wrongMagic }
        let version = read(8, as: UInt16.self)
        guard version == IsolatedFrame.version else { throw IsolatedFrameError.unknownVersion(version) }
        let rawKind = read(10, as: UInt8.self)
        guard let kind = IsolatedFrame.Kind(rawValue: rawKind) else { throw IsolatedFrameError.unknownKind(rawKind) }
        let header = IsolatedFrame.Header(kind: kind, generation: read(12, as: UInt64.self), requestID: read(20, as: UInt64.self),
                                          operation: IsolatedOperationID(rawValue: read(28, as: UInt32.self)),
                                          detail: read(32, as: UInt32.self), payloadBytes: payloadBytes)
        guard read(11, as: UInt8.self) == 0, header.isCanonical else { throw IsolatedFrameError.invalidHeader }
        return header
    }

    private func read<T: FixedWidthInteger & UnsignedInteger>(_ offset: Int, as type: T.Type) -> T {
        var value: T = 0
        for index in 0..<T.bitWidth / 8 { value = value << 8 | T(buffer[position + offset + index]) }
        return value
    }
}

private extension [UInt8] {
    mutating func append<T: FixedWidthInteger & UnsignedInteger>(bigEndian value: T) {
        for shift in stride(from: T.bitWidth - 8, through: 0, by: -8) { append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
}

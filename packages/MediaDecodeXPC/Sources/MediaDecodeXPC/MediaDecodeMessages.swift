import Foundation
import MediaDecodeValidation
import PlatformServices

public struct MediaDecodeNeed: Equatable {
    public static let maximumBytes = 512 * 1024
    public let offset: Int64
    public let count: Int

    public init(offset: Int64, count: Int) { (self.offset, self.count) = (offset, count) }
}

public enum MediaDecodeCommand: Equatable {
    public enum Kind: UInt32, CaseIterable {
        case warmUp = 1, open, read, supply, seek, release, close, firstFrame, timing, metadata, artwork, encode, write, finish

        public var id: IsolatedOperationID { IsolatedOperationID(rawValue: rawValue) }
        public init?(_ id: IsolatedOperationID) { self.init(rawValue: id.rawValue) }

        var takesFile: Bool { self == .timing || self == .metadata || self == .artwork }
    }

    public static let maximumReleasedFrames = 16
    static let maximumBytes = MediaDecodeNeed.maximumBytes + 32

    case warmUp
    case open(stream: Int64, size: Int64, audio: Bool, hardware: Bool, ignoreEditList: Bool, editPixels: Int32 = 0)
    case read(stream: Int64, released: [Int64])
    case supply(stream: Int64, offset: Int64, bytes: Data?)
    case seek(stream: Int64, value: Int64, timescale: Int32, released: [Int64])
    case release(stream: Int64, frames: [Int64])
    case close(stream: Int64)
    case firstFrame(stream: Int64, size: Int64, width: Int32, height: Int32)
    case timing(fragment: Bool)
    case metadata(fileExtension: String)
    case artwork
    case encode(stream: Int64, MediaEncodeFormat)
    case write(stream: Int64, time: Int64, bytes: Data)
    case finish(stream: Int64)

    public var kind: Kind {
        switch self {
        case .warmUp: return .warmUp
        case .open: return .open
        case .read: return .read
        case .supply: return .supply
        case .seek: return .seek
        case .release: return .release
        case .close: return .close
        case .firstFrame: return .firstFrame
        case .timing: return .timing
        case .metadata: return .metadata
        case .artwork: return .artwork
        case .encode: return .encode
        case .write: return .write
        case .finish: return .finish
        }
    }

    public var data: Data {
        var writer = IsolatedWriter()
        switch self {
        case .warmUp, .artwork: break
        case let .open(stream, size, audio, hardware, ignoreEditList, editPixels):
            writer.put(stream)
            writer.put(size)
            writer.put(audio)
            writer.put(hardware)
            writer.put(UInt8((ignoreEditList ? 1 : 0) | (editPixels == 0 ? 0 : 2)))
            if editPixels != 0 { writer.put(editPixels) }
        case let .read(stream, frames), let .release(stream, frames):
            writer.put(stream)
            writer.put(frames) { $0.put($1) }
        case let .supply(stream, offset, bytes):
            writer = IsolatedWriter(capacity: (bytes?.count ?? 0) + 32)
            writer.put(stream)
            writer.put(offset)
            writer.put(bytes) { $0.put($1) }
        case let .seek(stream, value, timescale, frames):
            writer.put(stream)
            writer.put(value)
            writer.put(timescale)
            writer.put(frames) { $0.put($1) }
        case let .close(stream), let .finish(stream): writer.put(stream)
        case let .encode(stream, format):
            writer.put(stream)
            format.write(to: &writer)
        case let .write(stream, time, bytes):
            writer = IsolatedWriter(capacity: bytes.count + 32)
            writer.put(stream)
            writer.put(time)
            writer.put(bytes)
        case let .firstFrame(stream, size, width, height):
            writer.put(stream)
            writer.put(size)
            writer.put(width)
            writer.put(height)
        case let .timing(fragment): writer.put(fragment)
        case let .metadata(fileExtension): writer.put(fileExtension)
        }
        return writer.data
    }

    public init?(_ kind: Kind, _ data: Data) {
        guard let command = IsolatedReader.read(data, { try Self.read(kind, &$0) }) else { return nil }
        self = command
    }

    private static func read(_ kind: Kind, _ reader: inout IsolatedReader) throws -> MediaDecodeCommand {
        func stream(_ reader: inout IsolatedReader) throws -> Int64 { try reader.integer(in: 1 ... Int64.max) }
        func size(_ reader: inout IsolatedReader) throws -> Int64 { try reader.integer(in: 1 ... MediaDecodeLimits.maximumInputBytes) }
        func frames(_ reader: inout IsolatedReader) throws -> [Int64] {
            try reader.array(maximum: maximumReleasedFrames) { try $0.integer(in: 1 ... Int64.max) }
        }
        switch kind {
        case .warmUp: return .warmUp
        case .open:
            let id = try stream(&reader), bytes = try size(&reader), audio = try reader.bool(), hardware = try reader.bool()
            let flags = try reader.integer(UInt8.self, in: 0 ... 3)
            return .open(stream: id, size: bytes, audio: audio, hardware: hardware, ignoreEditList: flags & 1 != 0,
                         editPixels: flags & 2 == 0 ? 0 : try reader.integer(in: 1 ... .max))
        case .read: return try .read(stream: stream(&reader), released: frames(&reader))
        case .supply:
            return try .supply(stream: stream(&reader), offset: reader.integer(in: 0 ... MediaDecodeLimits.maximumInputBytes),
                               bytes: reader.optional { try $0.slice(maximum: MediaDecodeNeed.maximumBytes) })
        case .seek:
            return try .seek(stream: stream(&reader), value: reader.integer(in: 0 ... Int64.max), timescale: reader.integer(in: 1 ... Int32.max), released: frames(&reader))
        case .release: return try .release(stream: stream(&reader), frames: frames(&reader))
        case .close: return try .close(stream: stream(&reader))
        case .firstFrame:
            return try .firstFrame(stream: stream(&reader), size: size(&reader), width: reader.integer(in: 1 ... MediaDecodeLimits.maximumPictureSide),
                                   height: reader.integer(in: 1 ... MediaDecodeLimits.maximumPictureSide))
        case .timing: return try .timing(fragment: reader.bool())
        case .metadata: return try .metadata(fileExtension: reader.string(maximum: 16))
        case .artwork: return .artwork
        case .encode: return try .encode(stream: stream(&reader), MediaEncodeFormat(&reader))
        case .write: return try .write(stream: stream(&reader), time: reader.integer(in: 0 ... Int64.max), bytes: reader.slice(maximum: MediaEncodeFormat.maximumBytes))
        case .finish: return try .finish(stream: stream(&reader))
        }
    }
}

public struct MediaDecodeReply {
    public enum Status: UInt8 {
        case done = 0, waiting, opened, frame, audio, ended, sought, picture, facts, rejected, busy, missingTrack, unknownStream, artwork, encoded
    }

    public static let infoWords = 17
    static let maximumInfoWords = infoWords + 2 * 32
    static func acceptsInfoCount(_ count: Int) -> Bool {
        count <= infoWords || count <= maximumInfoWords && (count - infoWords).isMultiple(of: 2)
    }
    public static let frameWords = 9
    static let maximumBytes = MediaDecodeLimits.audioCapacity + 512

    public var status: Status
    public var need: MediaDecodeNeed?
    public var info: [Int64]
    public var values: [Int64]
    public var bytes: Data
    public var title: String?
    public var performer: String?

    public init(_ status: Status, need: MediaDecodeNeed? = nil, info: [Int64] = [], values: [Int64] = [], bytes: Data = Data(), title: String? = nil, performer: String? = nil) {
        (self.status, self.need, self.info, self.values, self.bytes, self.title, self.performer) = (status, need, info, values, bytes, title, performer)
    }

    public init?(_ data: Data) {
        guard let reply = IsolatedReader.read(data, { reader -> MediaDecodeReply in
            guard let status = Status(rawValue: try reader.integer()) else { throw IsolatedFailureCode.malformedInput }
            let need = try reader.optional { reader in
                try MediaDecodeNeed(offset: reader.integer(in: 0 ... MediaDecodeLimits.maximumInputBytes), count: Int(reader.integer(in: 1 ... Int32(MediaDecodeNeed.maximumBytes))))
            }
            return try MediaDecodeReply(
                status, need: need,
                info: reader.array(maximum: Self.maximumInfoWords) { try $0.integer() },
                values: reader.array(maximum: Self.frameWords) { try $0.integer() },
                bytes: reader.slice(maximum: status == .artwork || status == .encoded ? MediaDecodeLimits.maximumArtworkBytes : MediaDecodeLimits.audioCapacity),
                title: reader.optional { try $0.string(maximum: MediaDecodeLimits.maximumMetadataStringBytes) },
                performer: reader.optional { try $0.string(maximum: MediaDecodeLimits.maximumMetadataStringBytes) }
            )
        }), Self.acceptsInfoCount(reply.info.count) else { return nil }
        self = reply
    }

    public var data: Data {
        var writer = IsolatedWriter(capacity: bytes.count + (title?.utf8.count ?? 0) + (performer?.utf8.count ?? 0) + 320)
        writer.put(status.rawValue)
        writer.put(need) { writer, need in
            writer.put(need.offset)
            writer.put(Int32(need.count))
        }
        writer.put(info) { $0.put($1) }
        writer.put(values) { $0.put($1) }
        writer.put(bytes)
        writer.put(title) { $0.put($1) }
        writer.put(performer) { $0.put($1) }
        return writer.data
    }

    public var needsRoom: Bool { status == .busy && !values.isEmpty }
    public var carriesSurface: Bool { status == .frame || status == .picture || (status == .opened && values.count == Self.frameWords) }

    private var isWellFormed: Bool {
        guard need == nil || status == .waiting || status == .audio else { return false }
        guard (title == nil && performer == nil) || status == .facts else { return false }
        guard (title?.utf8.count ?? 0) <= MediaDecodeLimits.maximumMetadataStringBytes,
              (performer?.utf8.count ?? 0) <= MediaDecodeLimits.maximumMetadataStringBytes else { return false }
        switch status {
        case .waiting: return need != nil && info.isEmpty && values.isEmpty && bytes.isEmpty
        case .opened:
            if info.count > Self.infoWords {
                return bytes.isEmpty && (values.isEmpty || values.count == Self.frameWords) && MediaDecodeInfo(values: info) != nil
            }
            guard info.count == 16 || info.count == Self.infoWords else { return false }
            switch values.count {
            case 0, Self.frameWords: return bytes.isEmpty
            case 2: return !bytes.isEmpty
            default: return false
            }
        case .frame: return info.isEmpty && values.count == Self.frameWords && bytes.isEmpty
        case .audio: return info.isEmpty && values.count == 2 && !bytes.isEmpty
        case .picture: return info.isEmpty && values.count == 3 && bytes.isEmpty
        case .facts: return info.isEmpty && !values.isEmpty && bytes.isEmpty
        case .artwork, .encoded: return info.isEmpty && values.isEmpty && !bytes.isEmpty
        case .busy: return info.isEmpty && (values.isEmpty || values == [1]) && bytes.isEmpty
        default: return info.isEmpty && values.isEmpty && bytes.isEmpty
        }
    }

    func answers(_ kind: MediaDecodeCommand.Kind, surfaces: Int) -> Bool {
        guard isWellFormed, surfaces == (carriesSurface ? 1 : 0) else { return false }
        switch kind {
        case .warmUp, .release, .close: return status == .done
        case .open: return [.waiting, .opened, .rejected, .busy, .missingTrack].contains(status)
        case .read: return [.waiting, .frame, .audio, .ended, .rejected, .busy, .unknownStream].contains(status)
        case .supply: return ![.done, .facts, .artwork, .encoded].contains(status)
        case .seek: return [.waiting, .sought, .rejected, .busy, .unknownStream].contains(status)
        case .firstFrame: return [.waiting, .picture, .rejected, .busy].contains(status)
        case .timing: return status == .rejected || status == .facts && values.count == 7 && title == nil && performer == nil
        case .metadata: return status == .rejected || status == .facts && values.count == 9
        case .artwork: return status == .rejected || status == .artwork
        case .encode, .write, .finish: return [.encoded, .rejected, .busy, .unknownStream].contains(status)
        }
    }
}

extension MediaDecodeCommand.Kind {
    fileprivate var isolated: IsolatedOperation {
        IsolatedOperation(id: id, maximumRequestBytes: self == .write ? MediaEncodeFormat.maximumBytes + 32 : MediaDecodeCommand.maximumBytes, maximumReplyBytes: MediaDecodeFrames.maximumReplyBytes, timeLimit: MediaDecodeLimits.watchdog,
                          requestAttachments: MediaDecodeFrames.requestAttachments(self), replyAttachments: MediaDecodeFrames.attachments(takesFile ? 0 : 1),
                          validateRequest: { MediaDecodeFrames.accepts(self, $0.data) },
                          validateReply: { reply, _ in MediaDecodeFrames(reply)?.answers(self, surfaces: MediaDecodeFrames.count(in: reply)) == true })
    }
}

public extension IsolatedHelper {
    static let mediaDecode = mediaDecode(named: "MediaDecodeService")
    static let mediaDecodeStandby = mediaDecode(named: "MediaDecodeStandbyService")

    private static func mediaDecode(named name: String) -> IsolatedHelper {
        var limits = IsolatedLimits()
        limits.maximumRequests = 1024
        return IsolatedHelper(name: name, operations: MediaDecodeCommand.Kind.allCases.map(\.isolated), maximumConcurrentRequests: IsolatedHelper.concurrentRequestCeiling,
                              limits: limits, blamesCrashes: true, completesInOrder: true)
    }
}

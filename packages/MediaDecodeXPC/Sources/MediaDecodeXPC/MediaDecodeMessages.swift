import Foundation
import MediaDecodeValidation
import PlatformServices
import TelegramRust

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
        let tag = Int64(kind.rawValue)
        let fields: [Int64]
        var payload: Data?
        switch self {
        case .warmUp, .artwork: return Data()
        case let .open(stream, size, audio, hardware, ignoreEditList, editPixels):
            fields = [tag, stream, size, audio ? 1 : 0, hardware ? 1 : 0, ignoreEditList ? 1 : 0, Int64(editPixels)]
        case let .read(stream, frames), let .release(stream, frames):
            fields = frames.isEmpty ? [tag, stream] : [tag, stream] + frames
        case let .supply(stream, offset, bytes):
            fields = [tag, stream, offset, Int64(bytes?.count ?? -1)]
            payload = bytes
        case let .seek(stream, value, timescale, frames): fields = [tag, stream, value, Int64(timescale)] + frames
        case let .close(stream), let .finish(stream): return IsolatedWriter.write { $0.put(stream) }
        case let .encode(stream, .pictures(f)):
            fields = [tag, stream, 1, Int64(f.width), Int64(f.height), Int64(f.thousandthsOfFrameRate),
                      Int64(f.keyFrameInterval), Int64(f.timescale), Int64(f.bitRate), f.isBT601 ? 1 : 0, f.isFullRange ? 1 : 0]
        case let .encode(stream, .sounds(f)):
            fields = [tag, stream, 0, Int64(f.inputRate), Int64(f.inputChannels), Int64(f.rate), Int64(f.channels), Int64(f.bitRate)]
        case let .write(stream, time, bytes):
            fields = [tag, stream, time, Int64(bytes.count)]
            payload = bytes
        case let .firstFrame(stream, size, width, height): fields = [tag, stream, size, Int64(width), Int64(height)]
        case let .timing(fragment): return IsolatedWriter.write { $0.put(fragment) }
        case let .metadata(fileExtension): return IsolatedWriter.write { $0.put(fileExtension) }
        }
        let capacity = fields.count * 8
        var header = [UInt8](repeating: 0, count: capacity + 4)
        guard telegram_media_valid_planes(11, fields, capacity, &header, capacity + 4) == TELEGRAM_RUST_DONE else { return Data() }
        let count = header.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard count <= capacity else { return Data() }
        var data = Data(capacity: count + (payload?.count ?? 0))
        data.append(contentsOf: header[4 ..< 4 + count])
        if let payload { data.append(payload) }
        return data
    }

    public init?(_ kind: Kind, _ data: Data) {
        guard case let .session(command)? = Self.read(kind, data, portable: false) else { return nil }
        self = command
    }

    static func read(_ kind: Kind, _ data: Data, portable: Bool) -> MediaDecodePortableCommand? {
        if kind == .close || kind == .finish {
            guard let stream = IsolatedReader.read(data, { try $0.integer(in: 1 ... Int64.max) }) else { return nil }
            return .session(kind == .close ? .close(stream: stream) : .finish(stream: stream))
        }
        guard let count = UInt32(exactly: data.count) else { return nil }
        let limit = min(data.count, kind == .supply ? 21 : kind == .write ? 20 : 24 + 8 * maximumReleasedFrames)
        var input = [UInt8](repeating: 0, count: limit + 8)
        data.copyBytes(to: &input, count: limit)
        MediaDecodeWire.writeLittleEndian(Int64(kind.rawValue) | Int64(count) << 32, to: &input, at: limit)
        var fields = [Int64](repeating: 0, count: 4 + maximumReleasedFrames)
        let size = fields.count * 8
        guard telegram_media_valid_planes(portable ? 10 : 9, input, input.count, &fields, size) == TELEGRAM_RUST_DONE else { return nil }
        let stream = fields[0], value = fields[1]
        func frames() -> [Int64] { fields[3] == 0 ? [] : Array(fields[4 ..< 4 + Int(fields[3])]) }
        func int(_ i: Int) -> Int32 { Int32(fields[i]) }
        let command: Self
        switch kind {
        case .warmUp: command = .warmUp
        case .open: command = .open(stream: stream, size: value, audio: fields[2] != 0, hardware: fields[3] != 0, ignoreEditList: fields[4] != 0, editPixels: int(5))
        case .read: command = .read(stream: stream, released: frames())
        case .supply: command = .supply(stream: stream, offset: value, bytes: fields[2] < 0 ? nil : data.suffix(Int(fields[2])))
        case .seek: command = .seek(stream: stream, value: value, timescale: int(2), released: frames())
        case .release: command = .release(stream: stream, frames: frames())
        case .close, .finish: return nil
        case .firstFrame: command = .firstFrame(stream: stream, size: value, width: int(2), height: int(3))
        case .timing: command = .timing(fragment: fields[2] != 0)
        case .metadata: command = .metadata(fileExtension: String(decoding: data.suffix(Int(fields[2])), as: UTF8.self))
        case .artwork: command = .artwork
        case .encode where value == 1:
            command = .encode(stream: stream, .pictures(.init(width: int(2), height: int(3), thousandthsOfFrameRate: int(4), keyFrameInterval: int(5),
                timescale: int(6), bitRate: int(7), isBT601: fields[8] != 0, isFullRange: fields[9] != 0)))
        case .encode:
            command = .encode(stream: stream, .sounds(.init(inputRate: int(2), inputChannels: int(3), rate: int(4), channels: int(5), bitRate: int(6))))
        case .write: command = .write(stream: stream, time: value, bytes: data.suffix(Int(fields[2])))
        }
        return portable && kind.takesFile ? .probe(stream: stream, size: value, command) : .session(command)
    }
}

public struct MediaDecodeReply {
    public enum Status: UInt8 {
        case done = 0, waiting, opened, frame, audio, ended, sought, picture, facts, rejected, busy, missingTrack, unknownStream, artwork, encoded
    }

    public static let infoWords = 16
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
                info: reader.array(maximum: Self.infoWords) { try $0.integer() },
                values: reader.array(maximum: Self.infoWords) { try $0.integer() },
                bytes: reader.slice(maximum: status == .artwork || status == .encoded ? MediaDecodeLimits.maximumArtworkBytes : MediaDecodeLimits.audioCapacity),
                title: reader.optional { try $0.string(maximum: MediaDecodeLimits.maximumMetadataStringBytes) },
                performer: reader.optional { try $0.string(maximum: MediaDecodeLimits.maximumMetadataStringBytes) }
            )
        }) else { return nil }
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

    func answers(_ kind: MediaDecodeCommand.Kind, surfaces: Int, portable: Bool = false) -> Bool {
        var fields = (Int64(kind.rawValue), Int64(status.rawValue), need == nil ? Int64(0) : 1,
                      Int64(info.count), Int64(values.count), values.first ?? 0, Int64(bytes.count),
                      Int64(title?.utf8.count ?? -1), Int64(performer?.utf8.count ?? -1), Int64(surfaces))
        var ok: UInt8 = 0
        return telegram_media_valid_planes(portable ? 7 : 6, &fields, 80, &ok, 1) == TELEGRAM_RUST_DONE && ok != 0
    }
}

extension MediaDecodeCommand.Kind {
    fileprivate var isolated: IsolatedOperation {
        IsolatedOperation(id: id, maximumRequestBytes: self == .write ? MediaEncodeFormat.maximumBytes + 32 : MediaDecodeCommand.maximumBytes, maximumReplyBytes: MediaDecodeFrames.maximumReplyBytes, timeLimit: MediaDecodeLimits.watchdog,
                          requestAttachments: MediaDecodeFrames.requestAttachments(self), replyAttachments: MediaDecodeFrames.attachments(takesFile ? 0 : 1),
                          validateRequest: { MediaDecodeFrames.accepts(self, $0.data) },
                          validateReply: { reply, _ in MediaDecodeFrames(reply).map { $0.answers(self, surfaces: $0.surfaceCount) } == true })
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

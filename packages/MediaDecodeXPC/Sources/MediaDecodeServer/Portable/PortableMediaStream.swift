import BoundedMemory
import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

final class PortableMediaStream {
    private static let contexts = CallbackContexts<PortableMediaStream>()
    private let lane = MediaDecodeParkingLane<MediaDecodePortableReply>()
    private let budget: MediaDecodeSurfaceBudget
    private let owner = UUID()
    private let size: Int64
    enum Kind {
        case playback(audio: Bool)
        case picture(Int, Int)
        case probe(timing: Bool)
    }

    let kind: Kind
    private var audio: Bool {
        if case .playback(audio: true) = kind { return true }
        return false
    }
    private var picture: (width: Int, height: Int)? {
        if case let .picture(width, height) = kind { return (width, height) }
        return nil
    }
    private var token: UInt = 0
    private var session: OpaquePointer?
    private var need: MediaDecodeNeed?
    private var refused = false
    private var minimumWorking: Int64 = 0
    private var webMBytes: Int?
    private var nextFrame = Int64.random(in: 1 ... Int64.max / 2)
    private var frames = Set<Int64>()
    var isOpen: Bool { session != nil && picture == nil }

    init(size: Int64, kind: Kind, budget: MediaDecodeSurfaceBudget) {
        self.size = size
        self.kind = kind
        self.budget = budget
        token = Self.contexts.register(self)
    }

    func close() {
        lane.cancel()
        MDSessionClose(session)
        session = nil
        Self.contexts.remove(token)
        budget.releaseWorking(owner: owner)
        frames.removeAll()
    }

    func open(ignoreEditList: Bool) -> MediaDecodePortableReply {
        guard budget.reserveWorking(owner: owner, bytes: 4 << 20) else { return .init(.busy) }
        return answer(lane.start { self.start(ignoreEditList) })
    }

    func read() -> MediaDecodePortableReply {
        guard frames.count < MediaDecodeCommand.maximumReleasedFrames else { return .init(.busy) }
        return answer(lane.start(next))
    }

    func seek(_ value: Int64, timescale: Int32) -> MediaDecodePortableReply {
        answer(lane.start {
            guard let session = self.session, MDSessionSeek(session, value, timescale) else { return .init(.rejected) }
            return .init(.sought)
        })
    }

    func release(_ ids: [Int64]) -> Bool {
        guard Set(ids).count == ids.count, ids.allSatisfy(frames.contains) else { return false }
        frames.subtract(ids)
        return true
    }

    func supply(offset: Int64, bytes: Data?) -> MediaDecodePortableReply {
        guard let bytes, let need, need.offset == offset, bytes.count <= need.count,
              MediaDecodeNeed(offset: offset, count: bytes.count).fits(size) else { return .init(.rejected) }
        return answer(lane.supply(offset: offset, bytes: bytes))
    }

    private func answer(_ step: MediaDecodeParkingLane<MediaDecodePortableReply>.Step?) -> MediaDecodePortableReply {
        need = nil
        switch step {
        case let .finished(result): return result
        case let .parked(range, _):
            need = range
            return .init(MediaDecodeReply(.waiting, need: range))
        case nil: return .init(.rejected)
        }
    }

    private func input(_ offset: Int64, _ count: Int32) -> Data? {
        let range = MediaDecodeNeed(offset: offset, count: Int(count))
        guard range.fits(size), Int(count) <= (webMBytes ?? Int.max),
              let bytes = lane.input(range, partial: nil) else { return nil }
        if let remaining = webMBytes { webMBytes = remaining - bytes.count }
        return bytes
    }

    private func reserve(_ bytes: Int64) -> Bool {
        guard bytes > 0, bytes <= 432 << 20, budget.resizeWorking(owner: owner, bytes: Int(max(minimumWorking, bytes)), outputHeadroom: Int(MDDecoderReservingOutputBytes())) else {
            refused = true
            return false
        }
        budget.materializeWorking(owner: owner)
        return true
    }

    private func start(_ ignoreEditList: Bool) -> MediaDecodePortableReply {
        var options = MDSessionOptions()
        options.video = !audio
        options.ignoreEditList = ignoreEditList
        options.workingContext = MDSessionContext(token)
        options.reserveWorking = { context, bytes in
            PortableMediaStream.contexts.value(MDSessionToken(context))?.reserve(bytes) == true
        }
        let read: MDInputRead = { context, offset, sink, count in
            guard let bytes = PortableMediaStream.contexts.value(MDSessionToken(context))?.input(offset, count) else { return -1 }
            return MDInputSinkWriteBytes(sink, Array(bytes), Int64(bytes.count), 0, Int32(bytes.count))
        }
        if case let .probe(timing) = kind {
            guard reserve(32 << 20) else { return .init(.busy) }
            return Self.probe(token, size, read, timing)
        }
        if picture != nil {
            var signature = Data()
            while signature.count < 4 {
                guard let bytes = input(Int64(signature.count), Int32(4 - signature.count)), !bytes.isEmpty else { return .init(.rejected) }
                signature.append(bytes)
            }
            options.webMThumbnail = signature.elementsEqual([0x1a, 0x45, 0xdf, 0xa3])
        }
        if picture != nil && !options.webMThumbnail {
            session = MDSessionOpenThumbnailInput(MDSessionContext(token), size, read, { context, bytes in
                guard let stream = PortableMediaStream.contexts.value(MDSessionToken(context)) else { return false }
                stream.minimumWorking = bytes
                return stream.reserve(bytes)
            }, &options)
        } else {
            if options.webMThumbnail { webMBytes = 16 << 20 }
            session = MDSessionOpenInput(MDSessionContext(token), size, read, &options)
        }
        guard let session else {
            if refused { return .init(.busy) }
            return .init(MDDecoderLastOpenHadNoTrack() && picture == nil ? .missingTrack : .rejected)
        }
        budget.materializeWorking(owner: owner)
        if picture != nil { return next() }
        let words = metadata(session)
        guard MediaDecodeInfo(wire: MediaDecodeWire.encode(words)) != nil else { return .init(.rejected) }
        return .init(MediaDecodeReply(.opened, info: words))
    }

    private func metadata(_ session: OpaquePointer) -> [Int64] {
        let info = MDSessionGetInfo(session)
        let words = [Int64(info.width), Int64(info.height), Int64(info.sampleRate), Int64(info.channels), info.duration, Int64(info.durationTimescale)]
            + [info.rotationRadians, info.sampleAspectRatio, info.transformA, info.transformB, info.transformC, info.transformD, info.transformTX, info.transformTY].map(MediaDecodeWire.word)
            + [1, MediaDecodeWire.word(info.frameRate)]
        return words
    }

    private func next() -> MediaDecodePortableReply {
        guard let session else { return .init(.rejected) }
        var frame = MDSessionFrame()
        let status = MDSessionRead(session, &frame)
        defer { MDSessionReleaseOutput(session) }
        guard Int(status) == MDDecodeFrame else { return .init(Int(status) == MDDecodeEnd && picture == nil ? .ended : .rejected) }
        guard MediaDecodeLimits.acceptsTime(value: frame.pts, timescale: Int64(frame.timescale)),
              frame.duration >= 0, MediaDecodeLimits.acceptsTime(value: frame.duration, timescale: Int64(frame.timescale)) else { return .init(.rejected) }
        if audio { return sound(session, frame) }
        guard let color = MediaDecodePlanes.Color(matrix: Int64(frame.colorMatrix), primaries: Int64(frame.colorPrimaries),
                                                  transfer: Int64(frame.transferFunction), fullRange: frame.fullRange),
              let pixels = MediaDecodePlanes(width: Int(frame.width), height: Int(frame.height), alpha: frame.layout.alpha,
                                             tenBit: frame.layout.tenBit, color: color, copy: { index, plane in
            var bytes = [UInt8](repeating: 0, count: plane.bytesPerRow * plane.height)
            guard MDSessionCopyPlane(session, Int32(index), &bytes, plane.bytesPerRow, bytes.count) else { return nil }
            return Data(bytes)
        }) else { return .init(.rejected) }
        if let picture {
            guard let info = MediaDecodeInfo(wire: MediaDecodeWire.encode(metadata(session))) else { return .init(.rejected) }
            return pixels.thumbnail(info, maximum: picture) ?? .init(.rejected)
        }
        guard nextFrame < Int64.max else { return .init(.rejected) }
        let values: [Int64] = [frame.pts, frame.duration, Int64(frame.timescale), nextFrame, color.matrix, color.primaries,
                              color.transfer, color.fullRange ? 1 : 0, 0]
        frames.insert(nextFrame)
        nextFrame += 1
        return .init(MediaDecodeReply(.frame, values: values), pixels: pixels)
    }

    private func sound(_ session: OpaquePointer, _ frame: MDSessionFrame) -> MediaDecodePortableReply {
        let info = MDSessionGetInfo(session)
        guard MediaDecodeAudioFormat.accepts(sampleRate: frame.sampleRate, channels: frame.channels, expectedRate: info.sampleRate, expectedChannels: info.channels),
              frame.audioByteCount > 0, frame.audioByteCount <= MediaDecodeLimits.audioCapacity - MediaDecodeAudioBatch.headerSize else { return .init(.rejected) }
        var bytes = [UInt8](repeating: 0, count: Int(frame.audioByteCount))
        guard MDSessionCopyAudio(session, &bytes, bytes.count) else { return .init(.rejected) }
        let packet = MediaDecodeAudioBatch.Packet(data: Data(bytes), sampleCount: Int(frame.sampleCount), ptsValue: frame.pts, ptsTimescale: frame.timescale)
        guard let data = MediaDecodeAudioBatch.encodePackets([packet], channels: Int(info.channels)) else { return .init(.rejected) }
        return .init(MediaDecodeReply(.audio, values: [1, 0], bytes: data))
    }
}

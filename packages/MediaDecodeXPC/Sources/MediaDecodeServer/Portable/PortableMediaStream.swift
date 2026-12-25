import BoundedMemory
import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

struct MediaDecodeAnswer {
    let reply: MediaDecodeReply
    let surface: MediaPlaneBuffer?

    init(_ reply: MediaDecodeReply, surface: MediaPlaneBuffer? = nil) { (self.reply, self.surface) = (reply, surface) }
    init(_ status: MediaDecodeReply.Status) { self.init(MediaDecodeReply(status)) }
}

final class PortableMediaStream {
    private static let contexts = CallbackContexts<PortableMediaStream>()
    private let lane = MediaDecodeParkingLane<MediaDecodeAnswer>()
    private let budget: MediaDecodeSurfaceBudget
    private let size: Int64
    enum Kind {
        case playback(audio: Bool)
        case picture(Int, Int)
        case probe(MediaDecodeCommand)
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
    private(set) var isOpen = false
    private var token: UInt = 0
    private var owner: UUID {
        func byte(_ index: UInt) -> UInt8 { UInt8(truncatingIfNeeded: token >> (8 * index)) }
        return UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, byte(7), byte(6), byte(5), byte(4), byte(3), byte(2), byte(1), byte(0)))
    }
    private var session: OpaquePointer?
    private var (refused, mayFitLater) = (false, false)
    private var minimumWorking: Int64 = 0
    private var webMBytes: Int?
    private let framesLock = NSLock()
    private var frames = Set<Int64>()
    private var lastFrame: Int64 = 0
    private var pixels: [UInt8] = []

    init(size: Int64, kind: Kind, budget: MediaDecodeSurfaceBudget) {
        self.size = size
        self.kind = kind
        self.budget = budget
    }

    func close() {
        lane.cancel()
        MDSessionClose(session)
        session = nil
        pixels = []
        Self.contexts.remove(token)
        budget.releaseWorking(owner: owner)
    }

    func open(ignoreEditList: Bool) -> MediaDecodeAnswer {
        token = Self.contexts.register(self)
        guard budget.reserveWorking(owner: owner, bytes: 4 << 20) else { return .init(.busy) }
        return answer(lane.start { self.start(ignoreEditList) })
    }

    func read() -> MediaDecodeAnswer {
        guard framesLock.withLock({ frames.count }) < MediaDecodeCommand.maximumReleasedFrames else { return .init(.busy) }
        return answer(lane.start(next))
    }

    func seek(_ value: Int64, timescale: Int32) -> MediaDecodeAnswer {
        answer(lane.start {
            guard let session = self.session, MDSessionSeek(session, value, timescale) else { return .init(.rejected) }
            return .init(.sought)
        })
    }

    func release(_ released: [Int64]) { framesLock.withLock { frames.subtract(released) } }

    func supply(offset: Int64, bytes: Data?) -> MediaDecodeAnswer { answer(lane.supply(offset: offset, bytes: bytes)) }

    private func answer(_ step: MediaDecodeParkingLane<MediaDecodeAnswer>.Step?) -> MediaDecodeAnswer {
        switch step {
        case let .finished(answer): return answer
        case let .parked(need, _): return .init(MediaDecodeReply(.waiting, need: need))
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
        guard bytes > 0 else {
            pixels = []
            budget.releaseWorking(owner: owner)
            return true
        }
        let working = Int(max(minimumWorking, bytes)), headroom = Int(MDDecoderReservingOutputBytes())
        guard bytes <= 432 << 20, budget.resizeWorking(owner: owner, bytes: working, outputHeadroom: headroom) || budget.reserveWorking(owner: owner, bytes: working, outputHeadroom: headroom) else {
            (refused, mayFitLater) = (true, bytes + MDDecoderReservingOutputBytes() <= 432 << 20)
            return false
        }
        budget.materializeWorking(owner: owner)
        return true
    }

    private func start(_ ignoreEditList: Bool) -> MediaDecodeAnswer {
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
        if case let .probe(command) = kind {
            if command == .artwork {
                guard reserve(min(size, Int64(MediaDecodeLimits.maximumArtworkBytes)) + (32 << 20)) else { return .init(.busy) }
                return Self.artwork(token, size, read)
            }
            if command == .timing(fragment: true) && size <= 64 << 20 {
                guard reserve(size + (32 << 20)) else { return .init(.busy) }
                var data = Data(capacity: Int(size))
                while data.count < size {
                    let count = min(MediaDecodeNeed.maximumBytes, Int(size) - data.count)
                    guard let part = input(Int64(data.count), Int32(count)), !part.isEmpty else { return .init(.rejected) }
                    data.append(part)
                }
                if let result = Self.fragmentTiming(data) { return result }
            }
            guard reserve(32 << 20) else { return .init(.busy) }
            return Self.probe(token, size, read, command.kind == .timing)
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
        isOpen = true
        return .init(MediaDecodeReply(.opened, info: words))
    }

    private func metadata(_ session: OpaquePointer) -> [Int64] {
        let info = MDSessionGetInfo(session)
        let words = [Int64(info.width), Int64(info.height), Int64(info.sampleRate), Int64(info.channels), info.duration, Int64(info.durationTimescale)]
            + [info.rotationRadians, info.sampleAspectRatio, info.transformA, info.transformB, info.transformC, info.transformD, info.transformTX, info.transformTY].map(MediaDecodeWire.word)
            + [1, MediaDecodeWire.word(info.frameRate)]
        return words
    }

    private func next() -> MediaDecodeAnswer {
        guard let session else { return .init(.rejected) }
        var frame = MDSessionFrame()
        let status = MDSessionRead(session, &frame)
        defer { MDSessionReleaseOutput(session) }
        guard Int(status) == MDDecodeFrame else { return .init(Int(status) == MDDecodeBackpressure && mayFitLater ? .busy : Int(status) == MDDecodeEnd && picture == nil ? .ended : .rejected) }
        guard MediaDecodeLimits.acceptsTime(value: frame.pts, timescale: Int64(frame.timescale)),
              frame.duration >= 0, MediaDecodeLimits.acceptsTime(value: frame.duration, timescale: Int64(frame.timescale)) else { return .init(.rejected) }
        if audio { return sound(session, frame) }
        guard let surface = surface(session, frame) else { return .init(.rejected) }
        if let picture {
            guard let info = MediaDecodeInfo(wire: MediaDecodeWire.encode(metadata(session))) else { return .init(.rejected) }
            return surface.thumbnail(info, maximum: CGSize(width: picture.width, height: picture.height)) ?? .init(.rejected)
        }
        lastFrame += 1
        framesLock.withLock { _ = frames.insert(lastFrame) }
        return .init(MediaDecodeReply(.frame, values: [frame.pts, frame.duration, Int64(frame.timescale), lastFrame, Int64(frame.colorMatrix),
                                                       Int64(frame.colorPrimaries), Int64(frame.transferFunction), frame.fullRange ? 1 : 0, 0]), surface: surface)
    }

    private func surface(_ session: OpaquePointer, _ frame: MDSessionFrame) -> MediaPlaneBuffer? {
        let width = Int(frame.width), height = Int(frame.height), layout = frame.layout, sample = layout.tenBit ? 2 : 1
        guard MediaDecodeLimits.validDimensions(width: width, height: height) else { return nil }
        let format = layout.alpha ? MediaPlaneBuffer.Format.videoRangeAlpha : frame.fullRange ? .fullRange : .videoRange
        let count = MediaPlaneBuffer.byteCount(format, width: width, height: height)
        if !layout.tenBit, pixels.count != count { pixels = [UInt8](repeating: 0, count: count) }
        var bytes: [UInt8] = [], end = 0
        for plane in 0 ..< Int(layout.planeCount) {
            let row = (plane == 1 ? (width + 1) / 2 * 2 : width) * sample, rows = plane == 1 ? (height + 1) / 2 : height
            let start = end
            end += row / sample * rows
            guard end <= count else { return nil }
            if start == 0, !layout.tenBit {
                guard MDSessionCopyPlane(session, Int32(plane), &pixels, row, end) else { return nil }
                continue
            }
            var part = [UInt8](repeating: 0, count: row * rows)
            guard MDSessionCopyPlane(session, Int32(plane), &part, row, part.count) else { return nil }
            if layout.tenBit {
                bytes += Self.eightBits(part)
            } else {
                pixels.replaceSubrange(start ..< end, with: part)
            }
        }
        guard end == count else { return nil }
        let surface = MediaPlaneBuffer(format: format, width: width, height: height, bytes: layout.tenBit ? bytes : pixels)
        surface?.color = MediaPlaneBuffer.Color(matrix: Int64(frame.colorMatrix), primaries: Int64(frame.colorPrimaries), transfer: Int64(frame.transferFunction))
        return surface
    }

    static func eightBits(_ samples: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: samples.count / 2)
        for index in bytes.indices {
            bytes[index] = UInt8(truncatingIfNeeded: min(UInt16(samples[index &* 2 &+ 1]) &+ UInt16(samples[index &* 2] >> 7), 255))
        }
        return bytes
    }

    private func sound(_ session: OpaquePointer, _ frame: MDSessionFrame) -> MediaDecodeAnswer {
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

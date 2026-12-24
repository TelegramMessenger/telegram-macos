import BoundedMemory
import Foundation
import MacVideoPixels
import MediaDecodeFFmpeg
import MediaDecodeXPC

struct MediaDecodeAnswer {
    var reply: MediaDecodeReply
    var surface: IOSurface?

    init(_ reply: MediaDecodeReply, surface: IOSurface? = nil) { (self.reply, self.surface) = (reply, surface) }
    init(_ status: MediaDecodeReply.Status) { self.init(MediaDecodeReply(status)) }
}

final class MediaDecodeHelperStream {
    private final class Context {
        weak var stream: MediaDecodeHelperStream?
        init(_ stream: MediaDecodeHelperStream) { self.stream = stream }
    }

    private static let contexts = CallbackContexts<Context>()
    private static let maximumFrames = 16
    private static let completeInputBytes = 64 * 1024

    enum Kind { case audio, video, picture }

    let kind: Kind
    private(set) var isOpen = false
    private let size: Int64
    private let budget: MediaDecodeSurfaceBudget
    private let owner = UUID()
    private let lane = MediaDecodeParkingLane<MediaDecodeAnswer>()
    private let framesLock = NSLock()
    private var frames: [Int64: CVPixelBuffer] = [:]
    private var lastFrame: Int64 = 0
    private var token: UInt = 0
    private var decoder: OpaquePointer?
    private var isRefusedMemory = false
    private var isMaterialized = false
    private var pictureBytes = 0
    private var completeInput: Data?
    private var pendingVideo: MDDecodedFrame?
    private var pendingAudio: MediaDecodeAudioBatch.Packet?
    private var records: [MediaDecodeAudioBatch.Packet]?
    private var audioEnd: Int32?
    private var hasStartedAudio = false

    init(_ kind: Kind, size: Int64, budget: MediaDecodeSurfaceBudget) {
        self.kind = kind
        self.size = size
        self.budget = budget
        token = Self.contexts.register(Context(self))
    }

    deinit { Self.contexts.remove(token) }

    func open(hardware: Bool, ignoreEditList: Bool) -> MediaDecodeAnswer {
        guard budget.reserveWorking(owner: owner, bytes: 4 * 1024 * 1024) else { return MediaDecodeAnswer(.busy) }
        return answer(lane.start { self.opened(hardware: hardware, ignoreEditList: ignoreEditList) })
    }

    func picture(width: Int32, height: Int32) -> MediaDecodeAnswer {
        pictureBytes = Int(width) * Int(height) * 8
        return answer(lane.start { self.firstFrame(maximumSize: CGSize(width: Int(width), height: Int(height))) })
    }

    func read() -> MediaDecodeAnswer { answer(lane.start(next)) }

    func supply(offset: Int64, bytes: Data?) -> MediaDecodeAnswer { answer(lane.supply(offset: offset, bytes: bytes)) }

    func seek(value: Int64, timescale: Int32) -> MediaDecodeAnswer {
        answer(lane.start {
            self.dropPendingVideo()
            guard let decoder = self.decoder, MDDecoderSeek(decoder, value, timescale) else { return MediaDecodeAnswer(.rejected) }
            self.pendingAudio = nil
            self.audioEnd = nil
            self.hasStartedAudio = false
            return MediaDecodeAnswer(.sought)
        })
    }

    func release(_ released: [Int64]) {
        for frame in released {
            guard let buffer = framesLock.withLock({ frames.removeValue(forKey: frame) }), let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { continue }
            budget.release(owner: owner, surface: IOSurfaceGetID(surface))
        }
    }

    func close() {
        lane.cancel()
        framesLock.withLock { frames.removeAll() }
        dropPendingVideo()
        if let decoder { MDDecoderClose(decoder) }
        decoder = nil
        budget.release(owner: owner)
        budget.releaseWorking(owner: owner)
    }

    private func answer(_ step: MediaDecodeParkingLane<MediaDecodeAnswer>.Step?) -> MediaDecodeAnswer {
        switch step {
        case let .finished(answer): return answer
        case let .parked(need, partial):
            var answer = partial ?? MediaDecodeAnswer(.waiting)
            answer.reply.need = need
            return answer
        case nil: return MediaDecodeAnswer(.rejected)
        }
    }

    private func dropPendingVideo() {
        if var frame = pendingVideo { MDDecodedFrameRelease(&frame) }
        pendingVideo = nil
    }

    private func input(offset: Int64, count: Int32) -> Data? {
        guard offset >= 0, offset <= size, count > 0, count <= MediaDecodeNeed.maximumBytes, !lane.isCancelled else { return nil }
        if let completeInput { return completeInput.dropFirst(Int(offset)).prefix(Int(count)) }
        var partial: MediaDecodeAnswer?
        if let ready = records, !ready.isEmpty {
            partial = audioAnswer(ready)
            records = []
        }
        let bytes = lane.input(MediaDecodeNeed(offset: offset, count: Int(count)), partial: partial)
        if offset == 0, let bytes, bytes.count == size, size <= Self.completeInputBytes { completeInput = Data(bytes) }
        return bytes
    }

    private func opened(hardware: Bool, ignoreEditList: Bool) -> MediaDecodeAnswer {
        decoder = MDDecoderOpenInputWithBudget(BMContextFromToken(token), size, { context, offset, sink, count in
            guard let sink, let bytes = MediaDecodeHelperStream.contexts.value(BMContextToken(context))?.stream?.input(offset: offset, count: count) else { return -1 }
            return MDInputSinkWrite(sink, bytes as CFData, 0, Int32(bytes.count))
        }, kind != .audio, hardware, ignoreEditList, BMContextFromToken(token), { context, bytes in
            bytes > 0 && MediaDecodeHelperStream.contexts.value(BMContextToken(context))?.stream?.resizeWorking(Int(bytes)) == true
        })
        guard let decoder else { return MediaDecodeAnswer(isRefusedMemory ? .busy : MDDecoderLastOpenHadNoTrack() ? .missingTrack : .rejected) }
        MDDecoderSetOutputBudget(decoder, BMContextFromToken(token), { context, surface, bytes in
            guard bytes > 0, bytes <= MediaDecodeLimits.maximumSurfaceBytes else { return false }
            return MediaDecodeHelperStream.contexts.value(BMContextToken(context))?.stream?.reserveOutput(surface, bytes: Int(bytes)) == true
        }, { context, surface in
            MediaDecodeHelperStream.contexts.value(BMContextToken(context))?.stream?.releaseOutput(surface)
        })
        let first = next()
        guard first.reply.status != .rejected, kind != .audio || first.reply.status != .busy else { return MediaDecodeAnswer(.rejected) }
        budget.materializeWorking(owner: owner)
        let info = MDDecoderGetInfo(decoder)
        let words = [Int64(info.width), Int64(info.height), Int64(info.sampleRate), Int64(info.channels), info.duration, Int64(info.durationTimescale)]
            + [info.rotationRadians, info.sampleAspectRatio, info.transformA, info.transformB, info.transformC, info.transformD, info.transformTX, info.transformTY].map(MediaDecodeWire.word)
            + [1, kind == .audio ? 0 : MediaDecodeWire.word(info.frameRate)]
        guard MediaDecodeInfo(wire: MediaDecodeWire.encode(words)) != nil else { return MediaDecodeAnswer(.rejected) }
        isOpen = true
        return MediaDecodeAnswer(MediaDecodeReply(.opened, info: words, values: first.reply.values, bytes: first.reply.bytes), surface: first.surface)
    }

    private func resizeWorking(_ bytes: Int) -> Bool {
        guard budget.resizeWorking(owner: owner, bytes: bytes, outputHeadroom: Int(MDDecoderReservingOutputBytes())) else {
            isRefusedMemory = true
            return false
        }
        budget.materializeWorking(owner: owner)
        isMaterialized = true
        return true
    }

    private func reserveOutput(_ surface: UInt32, bytes: Int) -> Bool {
        if !isMaterialized {
            isMaterialized = true
            budget.materializeWorking(owner: owner)
        }
        return surface == 0 ? budget.reserveAllocation(owner: owner, bytes: bytes) : budget.reserve(owner: owner, surface: surface, bytes: bytes)
    }

    private func releaseOutput(_ surface: UInt32) {
        surface == 0 ? budget.releaseAllocation(owner: owner) : budget.release(owner: owner, surface: surface)
    }

    private func next() -> MediaDecodeAnswer { kind == .audio ? nextAudio() : nextVideo() }

    private func nextVideo() -> MediaDecodeAnswer {
        guard let decoder else { return MediaDecodeAnswer(.rejected) }
        guard framesLock.withLock({ frames.count }) < Self.maximumFrames else { return MediaDecodeAnswer(.busy) }
        var frame = pendingVideo ?? MDDecodedFrame()
        let status = pendingVideo == nil ? MDDecoderRead(decoder, &frame) : Int32(MDDecodeFrame)
        pendingVideo = nil
        defer { MDDecodedFrameRelease(&frame) }
        guard status == MDDecodeFrame else { return MediaDecodeAnswer(status == MDDecodeEnd ? .ended : status == MDDecodeBackpressure ? .busy : .rejected) }
        guard let buffer = frame.pixelBuffer?.takeUnretainedValue(), let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue(),
              MediaDecodeLimits.validSurface(surface) else { return MediaDecodeAnswer(.rejected) }
        guard budget.reserve(owner: owner, surface: IOSurfaceGetID(surface), bytes: IOSurfaceGetAllocSize(surface)) else {
            pendingVideo = frame
            frame = MDDecodedFrame()
            return MediaDecodeAnswer(.busy)
        }
        lastFrame += 1
        framesLock.withLock { frames[lastFrame] = buffer }
        return MediaDecodeAnswer(MediaDecodeReply(.frame, values: [
            frame.pts, frame.duration, Int64(frame.timescale), lastFrame, Int64(frame.colorMatrix), Int64(frame.colorPrimaries), Int64(frame.transferFunction),
            frame.fullRange ? 1 : 0, frame.hardwareAccelerated ? 1 : 0
        ]), surface: surface)
    }

    private func nextAudio() -> MediaDecodeAnswer {
        guard let decoder else { return MediaDecodeAnswer(.rejected) }
        let info = MDDecoderGetInfo(decoder)
        records = hasStartedAudio ? [] : nil
        var first: [MediaDecodeAudioBatch.Packet] = []
        var status = Int32(MDDecodeFrame)
        while let record = nextRecord(decoder, info: info, status: &status) {
            guard records != nil else {
                first = [record]
                break
            }
            let ready = records ?? []
            let bytes = (ready + [record]).reduce(0) { $0 + $1.data.count + MediaDecodeAudioBatch.headerSize }
            guard bytes <= MediaDecodeLimits.audioCapacity else {
                pendingAudio = record
                break
            }
            records?.append(record)
            if ready.count + 1 == MediaDecodeAudioBatch.maximumCount { break }
        }
        let ready = records ?? first
        records = nil
        hasStartedAudio = true
        guard ready.isEmpty else { return audioAnswer(ready) }
        return MediaDecodeAnswer(status == MDDecodeEnd ? .ended : status == MDDecodeBackpressure ? .busy : .rejected)
    }

    private func nextRecord(_ decoder: OpaquePointer, info: MDMediaInfo, status: inout Int32) -> MediaDecodeAudioBatch.Packet? {
        if let pendingAudio {
            self.pendingAudio = nil
            return pendingAudio
        }
        if let audioEnd {
            status = audioEnd
            return nil
        }
        var frame = MDDecodedFrame()
        status = MDDecoderRead(decoder, &frame)
        defer { MDDecodedFrameRelease(&frame) }
        guard status == MDDecodeFrame else {
            if status != MDDecodeBackpressure { audioEnd = status }
            return nil
        }
        guard frame.pixelBuffer == nil, MDDecodedFrameHasAudio(&frame), frame.timescale > 0, frame.sampleCount > 0, frame.audioByteCount > 0,
              frame.audioByteCount <= MediaDecodeLimits.audioCapacity - MediaDecodeAudioBatch.headerSize,
              Int(frame.audioByteCount) == Int(frame.sampleCount) * Int(info.channels) * 2,
              MediaDecodeAudioFormat.accepts(sampleRate: frame.sampleRate, channels: frame.channels, expectedRate: info.sampleRate, expectedChannels: info.channels),
              let audio = MDDecodedFrameCopyAudio(&frame) as Data? else {
            status = Int32(MDDecodeError)
            audioEnd = status
            return nil
        }
        return MediaDecodeAudioBatch.Packet(data: audio, sampleCount: Int(frame.sampleCount), ptsValue: frame.pts, ptsTimescale: frame.timescale)
    }

    private func audioAnswer(_ records: [MediaDecodeAudioBatch.Packet]) -> MediaDecodeAnswer {
        guard let decoder, let data = MediaDecodeAudioBatch.encodePackets(records, channels: Int(MDDecoderGetInfo(decoder).channels)) else {
            audioEnd = Int32(MDDecodeError)
            return MediaDecodeAnswer(.rejected)
        }
        return MediaDecodeAnswer(MediaDecodeReply(.audio, values: [Int64(records.count), audioEnd == Int32(MDDecodeEnd) ? 1 : 0], bytes: data))
    }

    private func firstFrame(maximumSize: CGSize) -> MediaDecodeAnswer {
        guard reservePicture(4 * 1024 * 1024) else { return MediaDecodeAnswer(isRefusedMemory ? .busy : .rejected) }
        guard let decoder = MDDecoderOpenThumbnailInputWithBudget(BMContextFromToken(token), size, { context, offset, sink, count in
            guard let sink, let bytes = MediaDecodeHelperStream.contexts.value(BMContextToken(context))?.stream?.input(offset: offset, count: count) else { return -1 }
            return MDInputSinkWrite(sink, bytes as CFData, 0, Int32(bytes.count))
        }, { context, bytes in
            MediaDecodeHelperStream.contexts.value(BMContextToken(context))?.stream?.materializePicture(Int(bytes)) == true
        }) else { return MediaDecodeAnswer(isRefusedMemory ? .busy : .rejected) }
        var values: [Int64] = []
        guard let surface = MediaDecodeThumbnail.renderFirstFrame(decoder: decoder, maximumSize: maximumSize, colorSpace: { colorSpace, sourceSize in
            values = [MacVideoImages.thumbnailColorSpaceID(colorSpace) ?? -1, MediaDecodeWire.word(Double(sourceSize.width)), MediaDecodeWire.word(Double(sourceSize.height))]
        }), values.count == 3 else { return MediaDecodeAnswer(isRefusedMemory ? .busy : .rejected) }
        return MediaDecodeAnswer(MediaDecodeReply(.picture, values: values), surface: surface)
    }

    private func reservePicture(_ bytes: Int) -> Bool {
        guard budget.waitForWorking(owner: owner, bytes: bytes, cancelled: { self.lane.isCancelled }) else {
            isRefusedMemory = !lane.isCancelled
            return false
        }
        return true
    }

    private func materializePicture(_ bytes: Int) -> Bool {
        guard reservePicture(bytes + pictureBytes) else { return false }
        budget.materializeWorking(owner: owner)
        return true
    }
}

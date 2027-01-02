import BoundedMemory
import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

extension MediaDecodeReply.Status {
    init(decoded status: Int32, fitsLater: Bool = true) {
        switch Int(status) {
        case MDDecodeFrame: self = .frame
        case MDDecodeEnd: self = .ended
        default: self = Int(status) == MDDecodeBackpressure && fitsLater ? .busy : .rejected
        }
    }
}

final class MediaDecodeHelperStream: MediaDecodeManagedStream {
    private final class Context {
        weak var stream: MediaDecodeHelperStream?
        init(_ stream: MediaDecodeHelperStream) { self.stream = stream }
    }

    private static let contexts = CallbackContexts<Context>()
    private static let completeInputBytes = 64 * 1024

    static let read: MDInputRead = { context, offset, sink, count in
        guard let sink, let bytes = MediaDecodeHelperStream.of(MDSessionToken(context))?.input(offset: offset, count: count) else { return -1 }
        return MediaDecodeServerDecoder.write(bytes, to: sink)
    }

    let kind: MediaDecodeStreamKind
    let size: Int64
    let budget: MediaDecodeSurfaceBudget
    let decoder = MediaDecodeServerDecoder()
    private(set) var token: UInt = 0
    private(set) var isOpen = false
    var isRefusedMemory = false
    var needsRoom = false
    var remainingInput = Int.max
    let lane = MediaDecodeParkingLane<MediaDecodeAnswer>()
    private let framesLock = NSLock()
    private var frames: [Int64: () -> Void] = [:]
    private var lastFrame: Int64 = 0
    private var completeInput: Data?
    private var pendingAudio: MediaDecodeAudioBatch.Packet?
    private var records: [MediaDecodeAudioBatch.Packet] = []
    private var audioEnd: MediaDecodeReply.Status?
    private var hasStartedAudio = false

    var owner: UUID { .mediaDecodeOwner(UInt64(token)) }
    var refusal: MediaDecodeAnswer { MediaDecodeAnswer(isRefusedMemory ? .busy : .rejected) }

    init(size: Int64, kind: MediaDecodeStreamKind, budget: MediaDecodeSurfaceBudget) {
        self.kind = kind
        self.size = size
        self.budget = budget
        token = Self.contexts.register(Context(self))
    }

    deinit { Self.contexts.remove(token) }

    static func of(_ token: UInt) -> MediaDecodeHelperStream? { contexts.value(token)?.stream }

    func open(hardware: Bool = false, ignoreEditList: Bool, editPixels: Int32 = 0) -> MediaDecodeAnswer {
        if case .picture = kind {
            return MediaDecodeAnswer(lane.start { self.reservePicture(4 << 20) ? self.decoder.answer(self) ?? self.refusal : self.refusal })
        }
        guard budget.reserveWorking(owner: owner, bytes: 4 << 20) else {
            if case .probe = kind { budget.requestRoom(forExport: nil) } else if !kind.isAudio { budget.requestRoom(forExport: editPixels != 0) }
            return MediaDecodeAnswer(.busy)
        }
        return MediaDecodeAnswer(lane.start { self.decoder.answer(self) ?? self.opened(hardware: hardware, ignoreEditList: ignoreEditList, editPixels: editPixels) })
    }

    func read() -> MediaDecodeAnswer { MediaDecodeAnswer(lane.start(next)) }

    func supply(offset: Int64, bytes: Data?) -> MediaDecodeAnswer { MediaDecodeAnswer(lane.supply(offset: offset, bytes: bytes)) }

    func seek(_ value: Int64, timescale: Int32) -> MediaDecodeAnswer {
        MediaDecodeAnswer(lane.start {
            guard self.decoder.seek(value, timescale) else { return MediaDecodeAnswer(.rejected) }
            self.pendingAudio = nil
            self.audioEnd = nil
            self.hasStartedAudio = false
            return MediaDecodeAnswer(.sought)
        })
    }

    func release(_ released: [Int64]) {
        for frame in released { framesLock.withLock { frames.removeValue(forKey: frame) }?() }
    }

    func close() {
        lane.cancel()
        framesLock.withLock { frames.removeAll() }
        decoder.close()
        budget.release(owner: owner)
        budget.releaseWorking(owner: owner)
    }

    func input(offset: Int64, count: Int32) -> Data? {
        guard offset >= 0, offset <= size, count > 0, count <= MediaDecodeNeed.maximumBytes, count <= remainingInput, !lane.isCancelled else { return nil }
        if let completeInput { return completeInput.dropFirst(Int(offset)).prefix(Int(count)) }
        var partial: MediaDecodeAnswer?
        if !records.isEmpty {
            partial = audioAnswer(records)
            records = []
        }
        let bytes = lane.input(MediaDecodeNeed(offset: offset, count: Int(count)), partial: partial)
        if offset == 0, let bytes, bytes.count == size, size <= Self.completeInputBytes { completeInput = Data(bytes) }
        remainingInput -= bytes?.count ?? 0
        return bytes
    }

    func reservePicture(_ bytes: Int) -> Bool {
        guard budget.waitForWorking(owner: owner, bytes: bytes, cancelled: { self.lane.isCancelled }) else {
            isRefusedMemory = !lane.isCancelled
            return false
        }
        return true
    }

    private func opened(hardware: Bool, ignoreEditList: Bool, editPixels: Int32) -> MediaDecodeAnswer {
        guard decoder.open(self, hardware: hardware, ignoreEditList: ignoreEditList, editPixels: editPixels) else {
            return isRefusedMemory || !MDDecoderLastOpenHadNoTrack() ? refusal : MediaDecodeAnswer(.missingTrack)
        }
        let first = MediaDecodeServerDecoder.opensWithFirstFrame ? next() : MediaDecodeAnswer(.opened)
        guard first.reply.status != .rejected, !kind.isAudio || first.reply.status != .busy else { return MediaDecodeAnswer(.rejected) }
        budget.materializeWorking(owner: owner)
        let words = decoder.info.words
        guard MediaDecodeInfo(values: words) != nil else { return MediaDecodeAnswer(.rejected) }
        isOpen = true
        return MediaDecodeAnswer(MediaDecodeReply(.opened, info: words, values: first.reply.values, bytes: first.reply.bytes), surface: first.surface)
    }

    private func next() -> MediaDecodeAnswer { kind.isAudio ? nextAudio() : nextVideo() }

    private func nextVideo() -> MediaDecodeAnswer {
        guard framesLock.withLock({ frames.count }) < MediaDecodeCommand.maximumReleasedFrames else { return MediaDecodeAnswer(.busy) }
        let status = decoder.read(self)
        defer { decoder.endFrame() }
        guard status == .frame, let (surface, release) = decoder.picture else { return MediaDecodeAnswer(MediaDecodeReply(status == .frame ? .rejected : status, values: needsRoom ? [1] : [])) }
        lastFrame += 1
        framesLock.withLock { frames[lastFrame] = release }
        let frame = decoder.frame
        return MediaDecodeAnswer(MediaDecodeReply(.frame, values: [
            frame.pts, frame.duration, Int64(frame.timescale), lastFrame, Int64(frame.colorMatrix), Int64(frame.colorPrimaries), Int64(frame.transferFunction),
            frame.fullRange ? 1 : 0, frame.hardwareAccelerated ? 1 : 0
        ]), surface: surface)
    }

    private func nextAudio() -> MediaDecodeAnswer {
        let info = decoder.info
        var status = MediaDecodeReply.Status.frame
        if !hasStartedAudio {
            defer { hasStartedAudio = true }
            guard let first = nextRecord(info, status: &status) else { return MediaDecodeAnswer(status) }
            return audioAnswer([first])
        }
        var bytes = 0
        while let record = nextRecord(info, status: &status) {
            if records.isEmpty { bytes = 0 }
            bytes += record.data.count + MediaDecodeAudioBatch.headerSize
            guard bytes <= MediaDecodeLimits.audioCapacity else {
                pendingAudio = record
                break
            }
            records.append(record)
            if records.count == MediaDecodeAudioBatch.maximumCount { break }
        }
        defer { records = [] }
        return records.isEmpty ? MediaDecodeAnswer(status) : audioAnswer(records)
    }

    private func nextRecord(_ info: MDMediaInfo, status: inout MediaDecodeReply.Status) -> MediaDecodeAudioBatch.Packet? {
        if let pendingAudio {
            self.pendingAudio = nil
            return pendingAudio
        }
        if let audioEnd {
            status = audioEnd
            return nil
        }
        status = decoder.read(self)
        defer { decoder.endFrame() }
        guard status == .frame else {
            if status != .busy { audioEnd = status }
            return nil
        }
        let frame = decoder.frame
        guard frame.timescale > 0, frame.sampleCount > 0, frame.audioByteCount > 0,
              frame.audioByteCount <= MediaDecodeLimits.audioCapacity - MediaDecodeAudioBatch.headerSize,
              Int(frame.audioByteCount) == Int(frame.sampleCount) * Int(info.channels) * 2,
              MediaDecodeAudioFormat.accepts(sampleRate: frame.sampleRate, channels: frame.channels, expectedRate: info.sampleRate, expectedChannels: info.channels),
              let audio = decoder.sound() else {
            status = .rejected
            audioEnd = status
            return nil
        }
        return MediaDecodeAudioBatch.Packet(data: audio, sampleCount: Int(frame.sampleCount), ptsValue: frame.pts, ptsTimescale: frame.timescale)
    }

    private func audioAnswer(_ records: [MediaDecodeAudioBatch.Packet]) -> MediaDecodeAnswer {
        guard let data = MediaDecodeAudioBatch.encodePackets(records, channels: Int(decoder.info.channels)) else {
            audioEnd = .rejected
            return MediaDecodeAnswer(.rejected)
        }
        return MediaDecodeAnswer(MediaDecodeReply(.audio, values: [Int64(records.count), audioEnd == .ended ? 1 : 0], bytes: data))
    }
}

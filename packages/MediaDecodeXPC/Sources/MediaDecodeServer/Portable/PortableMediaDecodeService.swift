import Foundation
import HLSPlayback
import IsolatedProcess
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC
import PlatformServices

typealias MediaDecodeServerDecoder = PortableMediaDecoder

extension MediaDecodeHelperCore {
    static func residentBytes() -> Int { 0 }

    func reclaimMemory() {}

    func run() -> Never { ProcessIsolatedHelper.run(.mediaDecode, work: answer) }

    func answer(_ request: IsolatedHelperRequest, isCancelled _: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodePortableCommand(kind, request.payload) else { return .failure(.malformedInput) }
        let answer: MediaDecodeAnswer
        switch command {
        case let .session(command): answer = perform(command)
        case let .probe(id, size, command): answer = start(id, size: size, .probe(command))
        }
        return .success(MediaDecodeFrames.message(answer.reply, answer.surface).data)
    }

    func facts(_: MediaDecodeCommand, file _: FileHandle) -> MediaDecodeAnswer? { nil }
}

extension MDSessionFrame: MediaDecodeServerFrame {}

final class PortableMediaDecoder {
    static let opensWithFirstFrame = false

    private(set) var frame = MDSessionFrame()
    private(set) var picture: (surface: MediaDecodeSurface, release: () -> Void)?
    private var session: OpaquePointer?
    private var mayFitLater = false
    private var minimumWorking: Int64 = 0
    private var pixels: [UInt8] = []

    var info: MDMediaInfo { MDSessionGetInfo(session) }

    static func write(_ bytes: Data, to sink: OpaquePointer) -> Int32 { MDInputSinkWriteBytes(sink, Array(bytes), Int64(bytes.count), 0, Int32(bytes.count)) }

    func open(_ stream: MediaDecodeHelperStream, hardware: Bool, ignoreEditList: Bool) -> Bool {
        var options = self.options(stream)
        options.hardware = hardware
        options.ignoreEditList = ignoreEditList
        session = MDSessionOpenInput(MDSessionContext(stream.token), stream.size, MediaDecodeHelperStream.read, &options)
        return session != nil
    }

    private func options(_ stream: MediaDecodeHelperStream) -> MDSessionOptions {
        var options = MDSessionOptions()
        options.video = !stream.kind.isAudio
        options.workingContext = MDSessionContext(stream.token)
        options.reserveWorking = { context, bytes in
            guard let stream = MediaDecodeHelperStream.of(MDSessionToken(context)) else { return false }
            return stream.decoder.reserve(bytes, stream)
        }
        return options
    }

    func answer(_ stream: MediaDecodeHelperStream) -> MediaDecodeAnswer? {
        switch stream.kind {
        case .playback: return nil
        case let .picture(width, height): return firstFrame(stream, CGSize(width: width, height: height))
        case .probe(.artwork):
            guard reserve(min(stream.size, Int64(MediaDecodeLimits.maximumArtworkBytes)) + (32 << 20), stream) else { return MediaDecodeAnswer(.busy) }
            return MediaDecodeServerProbe.artwork(stream)
        case let .probe(command):
            if command == .timing(fragment: true) && stream.size <= 64 << 20 {
                guard reserve(stream.size + (32 << 20), stream) else { return MediaDecodeAnswer(.busy) }
                guard let data = Self.start(stream, Int(stream.size)) else { return MediaDecodeAnswer(.rejected) }
                if let timing = HLSFragmentTiming.parse(data) { return MediaDecodeAnswer(facts: MediaDecodeTimingProbe.values(timing)) }
            }
            guard reserve(32 << 20, stream) else { return MediaDecodeAnswer(.busy) }
            return command.kind == .timing ? MediaDecodeServerProbe.timing(stream) : MediaDecodeServerProbe.metadata(stream)
        }
    }

    private static func start(_ stream: MediaDecodeHelperStream, _ size: Int) -> Data? {
        var data = Data(capacity: size)
        while data.count < size {
            guard let part = stream.input(offset: Int64(data.count), count: Int32(min(MediaDecodeNeed.maximumBytes, size - data.count))), !part.isEmpty else { return nil }
            data.append(part)
        }
        return data
    }

    private func firstFrame(_ stream: MediaDecodeHelperStream, _ maximum: CGSize) -> MediaDecodeAnswer? {
        guard let signature = Self.start(stream, 4) else { return MediaDecodeAnswer(.rejected) }
        var options = self.options(stream)
        options.webMThumbnail = signature.elementsEqual([0x1a, 0x45, 0xdf, 0xa3])
        if options.webMThumbnail {
            stream.remainingInput = 16 << 20
            session = MDSessionOpenInput(MDSessionContext(stream.token), stream.size, MediaDecodeHelperStream.read, &options)
        } else {
            session = MDSessionOpenThumbnailInput(MDSessionContext(stream.token), stream.size, MediaDecodeHelperStream.read, { context, bytes in
                guard let stream = MediaDecodeHelperStream.of(MDSessionToken(context)) else { return false }
                stream.decoder.minimumWorking = bytes
                return stream.decoder.reserve(bytes, stream)
            }, &options)
        }
        guard session != nil else { return nil }
        stream.budget.materializeWorking(owner: stream.owner)
        let status = read(stream)
        defer { endFrame() }
        guard status == .frame, let info = MediaDecodeInfo(wire: MediaDecodeWire.encode(self.info.words)) else { return MediaDecodeAnswer(status == .busy ? .busy : .rejected) }
        return picture?.surface.thumbnail(info, maximum: maximum) ?? MediaDecodeAnswer(.rejected)
    }

    func read(_ stream: MediaDecodeHelperStream) -> MediaDecodeReply.Status {
        let status = MediaDecodeReply.Status(decoded: MDSessionRead(session, &frame), fitsLater: mayFitLater)
        guard status == .frame else { return status }
        guard MediaDecodeLimits.acceptsTime(value: frame.pts, timescale: Int64(frame.timescale)),
              frame.duration >= 0, MediaDecodeLimits.acceptsTime(value: frame.duration, timescale: Int64(frame.timescale)) else { return .rejected }
        if !stream.kind.isAudio { picture = surface().map { ($0, {}) } }
        return .frame
    }

    func sound() -> Data? {
        var bytes = [UInt8](repeating: 0, count: Int(frame.audioByteCount))
        return MDSessionCopyAudio(session, &bytes, bytes.count) ? Data(bytes) : nil
    }

    func endFrame() {
        picture = nil
        MDSessionReleaseOutput(session)
    }

    func seek(_ value: Int64, _ timescale: Int32) -> Bool { MDSessionSeek(session, value, timescale) }

    func close() {
        MDSessionClose(session)
        session = nil
        pixels = []
    }

    private func reserve(_ bytes: Int64, _ stream: MediaDecodeHelperStream) -> Bool {
        let budget = stream.budget, owner = stream.owner
        guard bytes > 0 else {
            pixels = []
            budget.releaseWorking(owner: owner)
            return true
        }
        let working = Int(max(minimumWorking, bytes)), headroom = Int(MDDecoderReservingOutputBytes())
        guard bytes <= 432 << 20, budget.resizeWorking(owner: owner, bytes: working, outputHeadroom: headroom) || budget.reserveWorking(owner: owner, bytes: working, outputHeadroom: headroom) else {
            (stream.isRefusedMemory, mayFitLater) = (true, bytes + MDDecoderReservingOutputBytes() <= 432 << 20)
            return false
        }
        budget.materializeWorking(owner: owner)
        stream.isRefusedMemory = false
        return true
    }

    private func surface() -> MediaPlaneBuffer? {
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
}

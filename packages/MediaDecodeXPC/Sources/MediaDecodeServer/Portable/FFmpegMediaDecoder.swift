import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

extension PortableMediaStream {
    func makeDecoder() -> PortableMediaDecoder { FFmpegMediaDecoder(self) }
}

final class FFmpegMediaDecoder: PortableMediaDecoder {
    private unowned let stream: PortableMediaStream
    private var session: OpaquePointer?
    private var minimumWorking: Int64 = 0
    private var webMBytes: Int?
    private var pixels: [UInt8] = []

    init(_ stream: PortableMediaStream) { self.stream = stream }

    func close() {
        MDSessionClose(session)
        session = nil
        pixels = []
    }

    func seek(_ value: Int64, timescale: Int32) -> Bool { session.map { MDSessionSeek($0, value, timescale) } ?? false }

    private static func decoder(_ context: UnsafeMutableRawPointer?) -> FFmpegMediaDecoder? {
        PortableMediaStream.contexts.value(MDSessionToken(context))?.decoder as? FFmpegMediaDecoder
    }

    private func input(_ offset: Int64, _ count: Int32) -> Data? {
        guard Int(count) <= (webMBytes ?? Int.max), let bytes = stream.input(offset, Int(count)) else { return nil }
        if let remaining = webMBytes { webMBytes = remaining - bytes.count }
        return bytes
    }

    private func reserve(_ bytes: Int64) -> Bool { stream.reserve(bytes, atLeast: minimumWorking, output: MDDecoderReservingOutputBytes()) }

    func start(ignoreEditList: Bool) -> MediaDecodeAnswer {
        let (token, size, picture) = (stream.token, stream.size, stream.picture)
        var options = MDSessionOptions()
        options.video = !stream.audio
        options.ignoreEditList = ignoreEditList
        options.workingContext = MDSessionContext(token)
        options.reserveWorking = { context, bytes in
            FFmpegMediaDecoder.decoder(context)?.reserve(bytes) == true
        }
        let read: MDInputRead = { context, offset, sink, count in
            guard let bytes = FFmpegMediaDecoder.decoder(context)?.input(offset, count) else { return -1 }
            return MDInputSinkWriteBytes(sink, Array(bytes), Int64(bytes.count), 0, Int32(bytes.count))
        }
        if case let .probe(timing, fragment) = stream.kind {
            if fragment && timing && size <= 64 << 20 {
                guard reserve(size + (32 << 20)) else { return .init(.busy) }
                var data = Data(capacity: Int(size))
                while data.count < size {
                    let count = min(MediaDecodeNeed.maximumBytes, Int(size) - data.count)
                    guard let part = input(Int64(data.count), Int32(count)), !part.isEmpty else { return .init(.rejected) }
                    data.append(part)
                }
                if let result = PortableMediaStream.fragmentTiming(data) { return result }
            }
            guard reserve(32 << 20) else { return .init(.busy) }
            return PortableMediaStream.probe(token, size, read, timing)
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
                guard let decoder = FFmpegMediaDecoder.decoder(context) else { return false }
                decoder.minimumWorking = bytes
                return decoder.reserve(bytes)
            }, &options)
        } else {
            if options.webMThumbnail { webMBytes = 16 << 20 }
            session = MDSessionOpenInput(MDSessionContext(token), size, read, &options)
        }
        guard let session else {
            if stream.refused { return .init(.busy) }
            return .init(MDDecoderLastOpenHadNoTrack() && picture == nil ? .missingTrack : .rejected)
        }
        stream.materialize()
        return picture == nil ? stream.opened(metadata(session)) : next()
    }

    private func metadata(_ session: OpaquePointer) -> [Int64] {
        let info = MDSessionGetInfo(session)
        let words = [Int64(info.width), Int64(info.height), Int64(info.sampleRate), Int64(info.channels), info.duration, Int64(info.durationTimescale)]
            + [info.rotationRadians, info.sampleAspectRatio, info.transformA, info.transformB, info.transformC, info.transformD, info.transformTX, info.transformTY].map(MediaDecodeWire.word)
            + [1, MediaDecodeWire.word(info.frameRate)]
        return words
    }

    func next() -> MediaDecodeAnswer {
        guard let session else { return .init(.rejected) }
        var frame = MDSessionFrame()
        let status = Int(MDSessionRead(session, &frame))
        defer { MDSessionReleaseOutput(session) }
        guard status == MDDecodeFrame else {
            return .init(status == MDDecodeBackpressure && stream.mayFitLater ? .busy : status == MDDecodeEnd && stream.picture == nil ? .ended : .rejected)
        }
        if stream.audio { return PortableMediaStream.accepts(frame.pts, frame.duration, frame.timescale) ? sound(session, frame) : .init(.rejected) }
        guard let surface = surface(session, frame) else { return .init(.rejected) }
        return stream.show(surface, isFullRange: frame.fullRange, info: metadata(session), pts: frame.pts, duration: frame.duration, timescale: frame.timescale)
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
                bytes += stride(from: 0, to: part.count, by: 2).map { UInt8(min(255, Int(part[$0 + 1]) + Int(part[$0] >> 7))) }
            } else {
                pixels.replaceSubrange(start ..< end, with: part)
            }
        }
        guard end == count else { return nil }
        let surface = MediaPlaneBuffer(format: format, width: width, height: height, bytes: layout.tenBit ? bytes : pixels)
        surface?.color = MediaPlaneBuffer.Color(matrix: Int64(frame.colorMatrix), primaries: Int64(frame.colorPrimaries), transfer: Int64(frame.transferFunction))
        return surface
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

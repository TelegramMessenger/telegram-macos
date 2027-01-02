import AVFoundation
import CoreVideo
import IOSurface
import FuzzDriver
import MediaDecodeFFmpeg
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

let temporaryDirectory = NSTemporaryDirectory() + "media-fuzz-\(getpid())"

func withFile<T>(_ data: Data, _ body: (FileHandle) -> T) -> T? {
    try? FileManager.default.createDirectory(atPath: temporaryDirectory, withIntermediateDirectories: true)
    let path = temporaryDirectory + "/input.bin"
    guard FileManager.default.createFile(atPath: path, contents: data), let handle = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? handle.close() }
    return body(handle)
}

final class MemorySource {
    let data: Data
    init(_ data: Data) { self.data = data }
}

let memoryRead: MDInputRead = { context, offset, sink, count in
    let source = Unmanaged<MemorySource>.fromOpaque(context!).takeUnretainedValue()
    guard let sink, offset >= 0, count >= 0 else { return -1 }
    if offset >= Int64(source.data.count) { return 0 }
    let available = min(Int(count), source.data.count - Int(offset))
    return MDInputSinkWrite(sink, source.data as CFData, offset, Int32(available))
}

func drain(_ decoder: OpaquePointer, frames: Int) {
    _ = MDDecoderGetInfo(decoder)
    for _ in 0 ..< frames {
        var frame = MDDecodedFrame()
        let status = MDDecoderRead(decoder, &frame)
        if status == MDDecodeFrame { MDDecodedFrameRelease(&frame) }
        if status != MDDecodeFrame && status != MDDecodeBackpressure { break }
    }
    _ = MDDecoderSeek(decoder, 0, 1000)
    var frame = MDDecodedFrame()
    if MDDecoderRead(decoder, &frame) == MDDecodeFrame { MDDecodedFrameRelease(&frame) }
}

func int64s(_ data: Data, count: Int) -> [Int64] {
    var padded = data
    if padded.count < count * 8 { padded.append(Data(count: count * 8 - padded.count)) }
    return MediaDecodeWire.decode(Data(padded.prefix(count * 8)), count: count) ?? []
}

let surfaceFormats: [UInt32] = [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, 0x76306138, 0x78343230, 0x78663230]

func target(_ pointer: UnsafePointer<UInt8>?, _ count: Int) -> Int32 {
    guard let pointer, count >= 2 else { return 0 }
    let bytes = UnsafeBufferPointer(start: pointer, count: count)
    let selector = Int(bytes[0]) % 14
    let argument = Int(bytes[1])
    let payload = Data(bytes.dropFirst(2))
    autoreleasepool {
        switch selector {
        case 0:
            for size in [64, 120, 128] where payload.count >= size { _ = MediaDecodeInfo(wire: Data(payload.prefix(size))) }
            _ = MediaDecodeInfo(wire: payload)
        case 1:
            _ = MediaDecodeTiming(values: int64s(payload, count: 7))
            _ = MediaDecodeMetadata(values: int64s(payload, count: 9))
        case 2: _ = MediaDecodeWire.decode(payload, count: argument)
        case 3: _ = MediaDecodeAudioBatch.decode(payload, count: argument % 70, sampleRate: 8000 + (argument * 977) % 190000, channels: 1 + argument % 3)
        case 4:
            for kind in MediaDecodeCommand.Kind.allCases {
                _ = MediaDecodeCommand(kind, payload)
                _ = MediaDecodeReply(payload)?.answers(kind, surfaces: argument & 1)
            }
        case 5, 6:
            let format = surfaceFormats[argument % surfaceFormats.count]
            let width = 1 + Int(payload.first ?? 0) * (selector == 6 ? 40 : 1), height = 1 + Int(payload.dropFirst().first ?? 0) * (selector == 6 ? 40 : 1)
            var properties: [IOSurfacePropertyKey: Any] = [.width: width, .height: height, .pixelFormat: format]
            if format == kCVPixelFormatType_32BGRA {
                properties[.bytesPerElement] = 4
                properties[.bytesPerRow] = (width * 4 + Int(payload.dropFirst(2).first ?? 0)) & ~3
            } else {
                let chroma = format == 0x78343230 || format == 0x78663230 ? 2 : 1
                var planes: [[IOSurfacePropertyKey: Any]] = [
                    [.planeWidth: width, .planeHeight: height, .planeBytesPerRow: width * chroma + Int(payload.dropFirst(2).first ?? 0) % 64, .planeBytesPerElement: chroma],
                    [.planeWidth: (width + 1) / 2, .planeHeight: (height + 1) / 2, .planeBytesPerRow: (width + 1) * chroma, .planeBytesPerElement: chroma * 2],
                ]
                if format == 0x76306138 { planes.append([.planeWidth: width, .planeHeight: height, .planeBytesPerRow: width, .planeBytesPerElement: 1]) }
                properties[.planeInfo] = planes
            }
            if let surface = IOSurface(properties: properties) { _ = MediaDecodeLimits.pixelBuffer(surface) }
        case 7:
            let core = MediaDecodeHelperCore(), audio = argument & 1 == 0
            var command = argument & 2 == 0 ? MediaDecodeCommand.open(stream: 1, size: Int64(max(1, payload.count)), audio: audio, hardware: false, ignoreEditList: false)
                : .firstFrame(stream: 1, size: Int64(max(1, payload.count)), width: 64, height: 64)
            for step in 0 ..< 64 {
                let reply = core.perform(command, file: nil).reply
                if let need = reply.need { command = .supply(stream: 1, offset: need.offset, bytes: need.offset < payload.count ? payload.dropFirst(Int(need.offset)).prefix(need.count) : Data()) }
                else if step == 20 { command = .seek(stream: 1, value: Int64(argument), timescale: 1000, released: []) }
                else if [.opened, .frame, .audio, .sought].contains(reply.status) { command = .read(stream: 1, released: reply.status == .frame ? [reply.values[3]] : []) }
                else { break }
            }
            _ = core.perform(.close(stream: 1), file: nil)
        case 8:
            _ = withFile(payload) { MediaDecodeTimingProbe.read(file: $0, fragment: argument & 1 != 0) }
        case 9:
            _ = MediaDecodeTimingProbe.values(ofFragment: payload, size: Int64(payload.count))
        case 10, 11:
            _ = withFile(payload) { file -> Int in
                if let decoder = MDDecoderOpenWithOptions(file.fileDescriptor, selector == 10, false, argument & 1 != 0) { drain(decoder, frames: 6); MDDecoderClose(decoder) }
                return 0
            }
        case 12:
            let source = MemorySource(payload)
            let context = Unmanaged.passUnretained(source).toOpaque()
            for video in [true, false] {
                if let decoder = MDDecoderOpenInput(context, Int64(payload.count), memoryRead, video, false) { drain(decoder, frames: 6); MDDecoderClose(decoder) }
            }
            withExtendedLifetime(source) {}
        default:
            _ = withFile(payload) { MediaDecodeMetadataProbe.read(file: $0, fileExtension: "mp4") }
        }
    }
    return 0
}

func emit(_ selector: UInt8, _ argument: UInt8, _ payload: Data, directory: String, name: String) {
    FileManager.default.createFile(atPath: directory + "/" + name, contents: Data([selector, argument]) + payload)
}

func makeVideo(at path: String, fileType: AVFileType) {
    try? FileManager.default.removeItem(atPath: path)
    guard let writer = try? AVAssetWriter(url: URL(fileURLWithPath: path), fileType: fileType) else { return }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 48])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for index in 0 ..< 12 {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { continue }
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(index * 20), CVPixelBufferGetBytesPerRow(buffer) * 48)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        while !input.isReadyForMoreMediaData { usleep(1000) }
        adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 12))
    }
    input.markAsFinished()
    let group = DispatchSemaphore(value: 0)
    writer.finishWriting { group.signal() }
    group.wait()
}

func makeSeeds(_ directory: String, assets: String) {
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: assets, withIntermediateDirectories: true)
    makeVideo(at: assets + "/video.mp4", fileType: .mp4)
    makeVideo(at: assets + "/video.mov", fileType: .mov)
    for name in (try? FileManager.default.contentsOfDirectory(atPath: assets)) ?? [] {
        guard let data = FileManager.default.contents(atPath: assets + "/" + name), data.count < 400_000 else { continue }
        emit(8, 0, data, directory: directory, name: "timing-" + name)
        emit(8, 1, data, directory: directory, name: "fragment-" + name)
        emit(9, 0, data, directory: directory, name: "hls-" + name)
        emit(10, 0, data, directory: directory, name: "fileVideo-" + name)
        emit(11, 0, data, directory: directory, name: "fileAudio-" + name)
        emit(12, 0, data, directory: directory, name: "memory-" + name)
        for argument in 0 ..< UInt8(4) { emit(7, argument, data, directory: directory, name: "steps-\(argument)-" + name) }
        if name.hasPrefix("video") { emit(13, 32, data, directory: directory, name: "thumb-" + name) }
    }
    var info = [Int64](repeating: 0, count: 8)
    info[0] = 64; info[1] = 48; info[4] = 1000; info[5] = 1000; info[6] = Int64(bitPattern: UInt64(0.0.bitPattern)); info[7] = Int64(bitPattern: UInt64(1.0.bitPattern))
    emit(0, 0, MediaDecodeWire.encode(info), directory: directory, name: "info-64")
    emit(0, 0, MediaDecodeWire.encode(info + [Int64](repeating: 0, count: 8)), directory: directory, name: "info-128")
    emit(1, 0, MediaDecodeWire.encode([1, Int64(bitPattern: UInt64(0.0.bitPattern)), Int64(bitPattern: UInt64(1.5.bitPattern)), 1, 0, Int64(bitPattern: UInt64(2.0.bitPattern)), 2]), directory: directory, name: "timing")
    let packets = [MediaDecodeAudioBatch.Packet(data: Data(repeating: 1, count: 400), sampleCount: 100, ptsValue: 0, ptsTimescale: 48000)]
    if let batch = MediaDecodeAudioBatch.encodePackets(packets, channels: 2) { emit(3, 5, batch, directory: directory, name: "audio-batch") }
    emit(4, 0, MediaDecodeReply(.opened, info: info + [Int64](repeating: 0, count: 8), values: [1, 0], bytes: Data([1])).data, directory: directory, name: "open-reply")
    emit(4, 0, MediaDecodeCommand.supply(stream: 1, offset: 2, bytes: Data([3])).data, directory: directory, name: "supply")
    emit(5, 0, Data([32, 16, 0]), directory: directory, name: "surface-bgra")
    emit(5, 1, Data([32, 16, 0]), directory: directory, name: "surface-420")
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--make-seeds"), index + 2 < arguments.count {
    makeSeeds(arguments[index + 1], assets: arguments[index + 2])
    exit(0)
}

var cArguments: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
exit(FuzzMain(Int32(arguments.count), &cArguments, { pointer, count in target(pointer, count) }))

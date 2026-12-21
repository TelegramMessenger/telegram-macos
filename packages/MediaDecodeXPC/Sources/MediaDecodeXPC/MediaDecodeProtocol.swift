import Foundation
import IOSurface
import CoreMedia
import CoreVideo
import MediaDecodeTransport
import BoundedMemory

public final class MediaDecodeRequest {
    private let lock = NSLock()
    private var cancelled = false
    private var cancellation: (() -> Void)?

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let action = cancellation
        cancellation = nil
        lock.unlock()
        action?()
    }

    func onCancel(_ action: @escaping () -> Void) {
        lock.lock()
        if cancelled { lock.unlock(); action(); return }
        cancellation = action
        lock.unlock()
    }

    func finish() {
        lock.lock(); cancellation = nil; lock.unlock()
    }
}

@objc public protocol MediaDecodeInputXPC {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void)
}

public protocol MediaDecodeInputLifecycle: AnyObject {
    func cancelPendingReads()
}

enum MediaDecodeInputRecovery {
    static func cancelPendingReads(_ inputs: [MediaDecodeInputXPC]) {
        var cancelled = Set<ObjectIdentifier>()
        for input in inputs {
            guard let lifecycle = input as? MediaDecodeInputLifecycle,
                  cancelled.insert(ObjectIdentifier(lifecycle)).inserted else { continue }
            lifecycle.cancelPendingReads()
        }
    }
}

@objc public protocol MediaDecodeServiceXPC {
    func openAsset(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, options: Data, fileExtension: String, ring: IOSurface?, reply: @escaping (Int64) -> Void)
    func openInput(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void)
    func ping(reply: @escaping (Bool) -> Void)
    func open(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void)
    func read(_ id: Int64, reply: @escaping (Int32, IOSurface?) -> Void)
    func read(_ id: Int64, releasingFrame: Int64, reply: @escaping (Int32, IOSurface?) -> Void)
    func releaseFrame(_ id: Int64, frame: Int64)
    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void)
    func close(_ id: Int64, reply: @escaping () -> Void)
    func timing(_ file: FileHandle, board: IOSurface, slot: Int32, fragment: Bool, reply: @escaping (Bool) -> Void)
    func metadata(_ file: FileHandle, board: IOSurface, slot: Int32, fileExtension: String, reply: @escaping (Bool, String?, String?, IOSurface?) -> Void)
    func firstFrame(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, width: Int32, height: Int32, reply: @escaping (Int32, IOSurface?) -> Void)
    func thumbnail(_ file: FileHandle, board: IOSurface, slot: Int32, maximumSide: Int32, reply: @escaping (IOSurface?) -> Void)
}

public enum MediaDecodeLimits {
    public static let bundleName = "MediaDecodeService.xpc"
    public static let missingTrack: Int64 = -3
    public static let busy: Int64 = -2
    public static let maximumStreams = 64
    public static let audioReservedStreams = 4

    public static func admits(audio: Bool, streams: Int, audioStreams: Int, maximum: Int = maximumStreams, reservedForAudio: Int = audioReservedStreams) -> Bool {
        streams < maximum && (audio || streams - audioStreams < maximum - reservedForAudio)
    }
    public static let maximumSide = 8192
    public static let maximumPixels = 4096 * 4096
    public static let maximumSurfaceBytes = 128 * 1024 * 1024
    public static let audioCapacity = 1024 * 1024
    public static let maximumTimeSeconds = Int64(Int32.max)
    public static func acceptsTime(value: Int64, timescale: Int64) -> Bool {
        guard timescale > 0, timescale <= Int32.max else { return false }
        let bound = maximumTimeSeconds * timescale
        return value >= -bound && value <= bound
    }

    public static let watchdog: TimeInterval = 8
    public static let boardStride = 256
    public static let metadataOffset = 16
    public static let metadataCapacity = 128

    public static func interface() -> NSXPCInterface {
        let interface = NSXPCInterface(with: MediaDecodeServiceXPC.self)
        interface.setInterface(NSXPCInterface(with: MediaDecodeInputXPC.self), for: #selector(MediaDecodeServiceXPC.openInput(_:size:board:slot:audio:hardware:ignoreEditList:ring:reply:)), argumentIndex: 0, ofReply: false)
        interface.setInterface(NSXPCInterface(with: MediaDecodeInputXPC.self), for: #selector(MediaDecodeServiceXPC.firstFrame(_:size:board:slot:width:height:reply:)), argumentIndex: 0, ofReply: false)
        return interface
    }

    public static func makeBytes(_ count: Int) -> IOSurface? {
        guard count > 0, count <= maximumSurfaceBytes else { return nil }
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, 1024)
        let height = (count + row - 1) / row
        guard let surface = IOSurface(properties: [.width: row / 4, .height: height, .bytesPerElement: 4, .bytesPerRow: row, .pixelFormat: kCVPixelFormatType_32BGRA]), surface.allocationSize >= count else { return nil }
        return surface
    }

    public struct Marker: Equatable {
        fileprivate let board: IOSurface
        let offset: Int
        private let stateWord: BoardWord
        private let cancelledWord: BoardWord

        fileprivate init?(board: IOSurface, offset: Int) {
            guard let stateWord = BoardWord(board, offset: offset), let cancelledWord = BoardWord(board, offset: offset + 4) else { return nil }
            self.board = board
            self.offset = offset
            self.stateWord = stateWord
            self.cancelledWord = cancelledWord
        }

        public var state: UInt32 {
            get { stateWord.value }
            nonmutating set { stateWord.value = newValue }
        }

        public var cancelled: Bool {
            get { cancelledWord.value != 0 }
            nonmutating set { cancelledWord.value = newValue ? 1 : 0 }
        }

        public func withCrashAttribution<T>(_ body: () -> T) -> T {
            let previous = MDCrashEnter(board, offset)
            defer {
                MDCrashLeave(previous)
                withExtendedLifetime(board) {}
            }
            return body()
        }
    }

    public static func marker(_ board: IOSurface, slot: Int32) -> Marker? {
        guard slot >= 0, slot < maximumStreams, board.planeCount == 0, board.allocationSize == maximumStreams * boardStride else { return nil }
        return Marker(board: board, offset: Int(slot) * boardStride)
    }

    static func readAudio(_ ring: IOSurface, count: Int) -> Data? {
        guard count > 0, count <= audioCapacity, ring.planeCount == 0, ring.allocationSize >= MDRingSize(audioCapacity) else { return nil }
        return MDRingRead(ring, audioCapacity, count) as Data?
    }

    public static func makeBoard() -> IOSurface? {
        guard let board = makeBytes(maximumStreams * boardStride), board.allocationSize == maximumStreams * boardStride, SurfaceBytes.zero(board) else { return nil }
        return board
    }

    public static func writeMetadata(_ values: [Int64], board: IOSurface, slot: Int32) -> Bool {
        guard !values.isEmpty, values.count <= metadataCapacity / 8, let marker = marker(board, slot: slot) else { return false }
        let bytes = MediaDecodeWire.encode(values)
        let target = marker.offset + metadataOffset
        return SurfaceBytes.write(bytes, to: board, at: target) && SurfaceBytes.zero(board, offset: target + bytes.count, count: metadataCapacity - bytes.count)
    }

    public static func readMetadata(board: IOSurface, slot: Int32, count: Int) -> Data? {
        guard count > 0, count <= metadataCapacity / 8, let marker = marker(board, slot: slot) else { return nil }
        return SurfaceBytes.copy(board, offset: marker.offset + metadataOffset, count: count * 8)
    }

    static func validPlane(width: Int, height: Int, bytesPerRow: Int, bytesPerElement: Int, offset: Int, allocationSize: Int) -> Bool {
        guard width > 0, width <= maximumSide, height > 0, height <= maximumSide,
              bytesPerElement > 0, bytesPerElement <= 4, bytesPerRow > 0,
              allocationSize > 0, allocationSize <= maximumSurfaceBytes, offset >= 0, offset < allocationSize else { return false }
        let minimumRow = width.multipliedReportingOverflow(by: bytesPerElement)
        let length = bytesPerRow.multipliedReportingOverflow(by: height)
        return !minimumRow.overflow && !length.overflow && bytesPerRow >= minimumRow.partialValue && length.partialValue <= allocationSize - offset
    }

    public static func pixelBuffer(_ surface: IOSurface) -> CVPixelBuffer? {
        guard surface.width > 0, surface.height > 0, surface.width <= maximumSide, surface.height <= maximumSide,
              surface.width <= maximumPixels / surface.height, surface.allocationSize > 0, surface.allocationSize <= maximumSurfaceBytes else { return nil }
        switch surface.pixelFormat {
        case kCVPixelFormatType_32BGRA:
            guard surface.planeCount == 0, surface.bytesPerElement == 4, surface.elementWidth == 1, surface.elementHeight == 1,
                  validPlane(width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, bytesPerElement: 4, offset: 0, allocationSize: surface.allocationSize) else { return nil }
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, 0x76306138, 0x78343230, 0x78663230:
            let alpha = surface.pixelFormat == 0x76306138
            let elementBytes = surface.pixelFormat == 0x78343230 || surface.pixelFormat == 0x78663230 ? 2 : 1
            guard surface.planeCount == (alpha ? 3 : 2) else { return nil }
            var ranges: [Range<Int>] = []
            for index in 0 ..< surface.planeCount {
                let chroma = index == 1
                let width = chroma ? (surface.width + 1) / 2 : surface.width
                let height = chroma ? (surface.height + 1) / 2 : surface.height
                let bytesPerElement = chroma ? elementBytes * 2 : elementBytes
                let planeOffset = MDSurfacePlaneOffset(surface, index)
                guard planeOffset >= 0, planeOffset < Int64(surface.allocationSize) else { return nil }
                let offset = Int(planeOffset)
                let row = surface.bytesPerRowOfPlane(at: index)
                guard surface.widthOfPlane(at: index) == width, surface.heightOfPlane(at: index) == height,
                      surface.bytesPerElementOfPlane(at: index) == bytesPerElement,
                      surface.elementWidthOfPlane(at: index) == 1, surface.elementHeightOfPlane(at: index) == 1,
                      validPlane(width: width, height: height, bytesPerRow: row, bytesPerElement: bytesPerElement, offset: offset, allocationSize: surface.allocationSize) else { return nil }
                let range = offset ..< offset + row * height
                guard ranges.allSatisfy({ !$0.overlaps(range) }) else { return nil }
                ranges.append(range)
            }
        default:
            return nil
        }
        IOSurfaceRemoveAllValues(surface)
        return SurfaceBytes.pixelBuffer(surface)
    }
}

public enum MediaDecodeWire {
    public static func encode(_ values: [Int64]) -> Data {
        let words = values.map(\.littleEndian)
        return Data(bytes: words, count: words.count * MemoryLayout<Int64>.size)
    }

    public static func decode(_ data: Data, count: Int) -> [Int64]? {
        guard count > 0, count <= 16, data.count == count * MemoryLayout<Int64>.size else { return nil }
        var words = [Int64](repeating: 0, count: count)
        (data as NSData).getBytes(&words, length: data.count)
        return words.map { Int64(littleEndian: $0) }
    }
}

public struct MediaDecodeInfo {
    public let width: Int
    public let height: Int
    public let sampleRate: Int
    public let channels: Int
    public let duration: CMTime
    public let rotationRadians: Double
    public let sampleAspectRatio: Double
    public let displayTransform: CGAffineTransform
    public let frameRate: Double

    public init?(wire: Data) {
        guard wire.count == 64 || wire.count == 120 || wire.count == 128, let values = MediaDecodeWire.decode(wire, count: wire.count / 8), values[4] >= 0, MediaDecodeLimits.acceptsTime(value: values[4], timescale: values[5]) else { return nil }
        let video = values[0] > 0 && values[1] > 0 && values[0] <= MediaDecodeLimits.maximumSide && values[1] <= MediaDecodeLimits.maximumSide && values[0] <= Int64(MediaDecodeLimits.maximumPixels) / values[1] && values[2] == 0 && values[3] == 0
        let audio = values[0] == 0 && values[1] == 0 && (8000 ... 192000).contains(values[2]) && (1 ... 2).contains(values[3])
        let rotation = Double(bitPattern: UInt64(bitPattern: values[6]))
        let aspect = Double(bitPattern: UInt64(bitPattern: values[7]))
        guard (video || audio), rotation.isFinite, aspect.isFinite, aspect > 0, aspect <= 100 else { return nil }
        let rate = video && values.count == 16 ? Double(bitPattern: UInt64(bitPattern: values[15])) : 0
        guard rate.isFinite, (0 ... 1000).contains(rate) else { return nil }
        frameRate = rate
        width = Int(values[0]); height = Int(values[1]); sampleRate = Int(values[2]); channels = Int(values[3])
        duration = CMTime(value: values[4], timescale: Int32(values[5]))
        rotationRadians = rotation; sampleAspectRatio = aspect
        if values.count >= 15 && values[14] == 1 {
            let transform = values[8 ..< 14].map { Double(bitPattern: UInt64(bitPattern: $0)) }
            guard transform.allSatisfy({ $0.isFinite && abs($0) <= 32768 }), abs(transform[0] * transform[3] - transform[1] * transform[2]) > 0.000000000001 else { return nil }
            displayTransform = CGAffineTransform(a: transform[0], b: transform[1], c: transform[2], d: transform[3], tx: transform[4], ty: transform[5])
        } else {
            guard values.count == 8 || values[8 ... 14].allSatisfy({ $0 == 0 }) else { return nil }
            displayTransform = CGAffineTransform(rotationAngle: rotation)
        }
    }
}

public enum MediaDecodeStreamState {
    case ready, recovering, failed(MediaDecodeError)
}

public enum MediaDecodeError: Error, Equatable, CustomStringConvertible {
    case unavailable, rejected, interrupted, poisoned, invalidReply, busy, closed, missingTrack

    public var description: String {
        switch self {
        case .unavailable: return "unavailable"
        case .rejected: return "rejected"
        case .interrupted: return "interrupted"
        case .poisoned: return "poisoned"
        case .invalidReply: return "invalidReply"
        case .busy: return "busy"
        case .closed: return "closed"
        case .missingTrack: return "missingTrack"
        }
    }
}

public struct MediaDecodeVideoFrame {
    public let pixelBuffer: CVPixelBuffer
    public let pts: CMTime
    public let duration: CMTime

    public init(pixelBuffer: CVPixelBuffer, pts: CMTime, duration: CMTime) {
        self.pixelBuffer = pixelBuffer
        self.pts = pts
        self.duration = duration
    }
}

public enum MediaDecodePCMFormat: Int32 {
    case int16 = 0
    case float32 = 1
    case planarInt16 = 2
    case planarFloat32 = 3

    public var bytesPerSample: Int { self == .int16 || self == .planarInt16 ? 2 : 4 }

    public init?(description: AudioStreamBasicDescription) {
        guard description.mFormatID == kAudioFormatLinearPCM,
              description.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              description.mFormatFlags & kAudioFormatFlagIsPacked != 0 else { return nil }
        let floating = description.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let planar = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        guard description.mBitsPerChannel == (floating ? 32 : 16),
              floating || description.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0 else { return nil }
        self = floating ? (planar ? .planarFloat32 : .float32) : (planar ? .planarInt16 : .int16)
    }
}

public struct MediaDecodeAudioFrame {
    public let data: Data
    public let sampleCount: Int
    public let sampleRate: Int
    public let channels: Int
    public let pts: CMTime
    public let duration: CMTime
    public let format: MediaDecodePCMFormat

    public init(data: Data, sampleCount: Int, sampleRate: Int, channels: Int, pts: CMTime, duration: CMTime, format: MediaDecodePCMFormat = .int16) {
        self.data = data; self.sampleCount = sampleCount; self.sampleRate = sampleRate; self.channels = channels
        self.pts = pts; self.duration = duration; self.format = format
    }
}

public enum MediaDecodeOutput {
    case video(MediaDecodeVideoFrame)
    case audio(MediaDecodeAudioFrame)
}

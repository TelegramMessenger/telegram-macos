import Foundation

final class IOSurface {
    let id: UInt32
    let allocationSize = 4
    init(_ id: UInt32) { self.id = id }
}
typealias CVPixelBuffer = IOSurface
func CVPixelBufferGetIOSurface(_ buffer: CVPixelBuffer) -> Unmanaged<IOSurface>? { .passUnretained(buffer) }
func IOSurfaceGetID(_ surface: IOSurface) -> UInt32 { surface.id }
func IOSurfaceGetAllocSize(_ surface: IOSurface) -> Int { surface.allocationSize }
let MDDecodeFrame = 1
let MDDecodeBackpressure = -2
var nativePressure = false
var releases = 0
var nativeReads = 0
var framePTS: [Int64] = []
struct MDDecodedFrame {
    var pixelBuffer: Unmanaged<CVPixelBuffer>?
    var pts: Int64 = 0, duration: Int64 = 1
    var timescale: Int32 = 30
    var sampleCount: Int64 = 0, audioByteCount: Int64 = 0
    var audioBytes: UnsafeRawPointer?
    var colorMatrix: Int32 = 0, colorPrimaries: Int32 = 0, transferFunction: Int32 = 0
    var fullRange = false, hardwareAccelerated = false, explicitDuration = false
    var audioFormat: Int32 = 0, durationTimescale: Int32 = 0, durationFlags: Int32 = 0
    var sampleRate: Int32 = 0, channels: Int32 = 0
}
func MDDecodedFrameRelease(_ frame: inout MDDecodedFrame) {
    if let buffer = frame.pixelBuffer { releases += 1; buffer.release() }
    frame = MDDecodedFrame()
}
struct MDMediaInfo { var sampleRate: Int32 = 0, channels: Int32 = 0 }
func MDDecoderGetInfo(_ decoder: Int) -> MDMediaInfo { MDMediaInfo() }
func MDDecoderSeek(_ decoder: Int, _ value: Int64, _ timescale: Int32) -> Bool { true }
func MDDecoderClose(_ decoder: Int) {}
func MDDecoderReclaimMemory() {}
final class AssetReader { let info = MDMediaInfo(); func read(_ frame: inout MDDecodedFrame) -> Int32 { -1 } }
final class Ring { var baseAddress: UnsafeMutableRawPointer?; var allocationSize = 4 }
func MDRingWrite(_ pointer: UnsafeMutableRawPointer?, _ size: Int, _ capacity: Int, _ data: UnsafeRawPointer, _ length: Int) -> Int64 { Int64(length) }
enum MediaDecodeLimits {
    static let busy: Int64 = -2
    static var validSurface = true
    static let audioCapacity = 4
    static func pixelBuffer(_ surface: IOSurface) -> CVPixelBuffer? { validSurface ? surface : nil }
    static func writeMetadata(_ values: [Int64], board: Int, slot: Int32) -> Bool { framePTS.append(values[0]); return true }
}
enum MediaDecodeWire { static func encode(_ values: [Int64]) -> Data { Data() } }
final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog()
    func guarded<T>(marker: Int, _ body: () -> T) -> T { body() }
}
final class Lane {
    func perform(_ rejected: () -> Void, _ body: () -> Void) { body() }
    func cleanup(key: MediaDecodeCleanupKey? = nil, _ body: () -> Void) { body() }
}
final class Input { var isBuffered = false }
final class Entry {
    let reservation = UUID()
    let lane = Lane()
    let marker = 0, board = 0
    let slot: Int32 = 0
    var decoder: Int? = 1
    var assetReader: AssetReader?
    var ring: Ring?
    var input: Input?
    var frames: [Int64: CVPixelBuffer] = [:]
    var nextFrame: Int64 = 1
    var released = false
    var audioStarted = false
    var audioEnd: Int32?
    var preparedAudio: Int?, pendingAudio: Int?
    var pendingVideo: MDDecodedFrame?
    lazy var readAhead = MediaDecodeReadAhead<MDDecodedFrame>(read: {
        if nativePressure { return (-2, MDDecodedFrame()) }
        nativeReads += 1
        var frame = MDDecodedFrame()
        frame.pts = Int64(nativeReads)
        frame.pixelBuffer = .passRetained(CVPixelBuffer(UInt32(nativeReads + 1)))
        return (1, frame)
    }, release: { value in var frame = value; MDDecodedFrameRelease(&frame) })
    ENTRY_METHODS
}
final class Session {
    static let surfaceBudget = MediaDecodeSurfaceBudget(maximumBytes: 4, maximumSurfaceBytes: 4)
    static let streamBudget = MediaDecodeStreamBudget(maximum: 64)
    let value = Entry()
    var removed = false
    func entry(_ id: Int64) -> Entry? { removed ? nil : value }
    func remove(_ id: Int64) { removed = true }
    func readAudioBatch(_ entry: Entry, decoder: Int, prefetch: Bool = false, reply: (Int32, IOSurface?) -> Void) {}
    READ_METHOD
    RELEASE_METHODS
    SEEK_METHOD
    DESTROY_METHOD
    func bootstrap(reply: (Int64, IOSurface?, Data?) -> Void) {
        let entry = value
        let id: Int64 = 1
        OPEN_FRAME
        reply(id, initialSurface, initialFrame)
    }
    func finish() { destroy(value) }
}
let scenario = CommandLine.arguments[1]
let session = Session()
let other = UUID()
precondition(Session.surfaceBudget.reserve(owner: other, surface: 1, bytes: 4))
if scenario == "native-open" {
    nativePressure = true
    session.bootstrap { id, surface, _ in precondition(id == 1 && surface == nil, "Native allocation pressure must retain the opened decoder") }
    precondition(!session.removed && !session.value.released)
    nativePressure = false
    Session.surfaceBudget.release(owner: other)
    session.read(1) { status, surface in precondition(status == 1 && surface?.id == 2) }
    precondition(framePTS == [1])
    session.releaseFrame(1, frame: 1)
    session.finish()
    precondition(releases == nativeReads)
    exit(0)
}
if scenario == "invalid" { MediaDecodeLimits.validSurface = false }
if scenario == "open" {
    session.bootstrap { id, surface, _ in precondition(id == 1 && surface == nil, "Budget pressure must defer the opening frame") }
} else {
    session.read(1) { status, surface in precondition(status == (scenario == "invalid" ? -1 : -2) && surface == nil, "Surface pressure must return busy instead of terminal rejection") }
}
if scenario == "invalid" {
    precondition(session.removed && session.value.released)
} else {
    precondition(!session.removed && !session.value.released, "Healthy decoder destroyed under budget pressure")
    precondition(nativeReads == 1 && releases == 0, "Backpressure dropped the decoded frame")
    session.read(1) { status, _ in precondition(status == -2) }
    precondition(nativeReads == 1 && releases == 0, "Retry must retain the exact frame")
    if scenario == "seek" {
        session.seek(1, value: 0, timescale: 1) { precondition($0) }
        precondition(releases == 1, "Seek must release the deferred frame once")
    } else if scenario == "close" {
        session.finish()
        precondition(releases == 1, "Close must release the deferred frame once")
    } else {
        Session.surfaceBudget.release(owner: other)
        session.read(1) { status, surface in precondition(status == 1 && surface?.id == 2, "Released capacity must deliver the original frame") }
        precondition(framePTS == [1], "Backpressure skipped or duplicated a timestamp")
        session.releaseFrame(1, frame: 1)
        precondition(Session.surfaceBudget.reservedBytes == 0)
    }
}
session.finish()
precondition(releases == nativeReads, "Native frames leaked or double released")

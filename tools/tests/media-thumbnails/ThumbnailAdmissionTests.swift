func MDDecoderReclaimMemory() {}
import Foundation
import CoreGraphics
final class IOSurface {}
protocol MediaDecodeInputXPC {}
final class Input: MediaDecodeInputXPC {}
final class MediaDecodeInputReader {
    var reserveThumbnailMemory: ((Int64) -> Bool)?
    let isCancelled = false
    init(input: MediaDecodeInputXPC, marker: UnsafeMutableRawPointer, size: Int64) {}
    func cancel() {}
    func read(offset: Int64, destination: UnsafeMutablePointer<UInt8>, count: Int32) -> Int32 { 0 }
}
enum MediaDecodeLimits {
    static func marker(_ board: IOSurface, slot: Int32) -> UnsafeMutableRawPointer? { UnsafeMutableRawPointer(bitPattern: 1) }
    static func writeMetadata(_ values: [Int64], board: IOSurface, slot: Int32) -> Bool { true }
}
enum MediaDecodeImages { static func thumbnailColorSpaceID(_ colorSpace: CGColorSpace) -> Int64? { 1 } }
final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog()
    func suspend(marker: UnsafeMutableRawPointer) {}
    func resume(marker: UnsafeMutableRawPointer) {}
    func guarded<T>(marker: UnsafeMutableRawPointer, _ body: () -> T) -> T { body() }
}
let decoderLock = NSLock()
var decoders = 0
var peak = 0
var busyCount = 0
var activeThreads = Set<ObjectIdentifier>()
func MDDecoderOpenThumbnailInputWithBudget(_ context: UnsafeMutableRawPointer, _ size: Int64, _ read: (UnsafeMutableRawPointer?, Int64, UnsafeMutablePointer<UInt8>?, Int32) -> Int32, _ reserve: (UnsafeMutableRawPointer?, Int64) -> Bool) -> OpaquePointer? {
    guard reserve(context, 80 * 1024 * 1024) else { return nil }
    decoderLock.lock(); defer { decoderLock.unlock() }
    precondition(activeThreads.insert(ObjectIdentifier(Thread.current)).inserted)
    decoders += 1
    peak = max(peak, decoders)
    return OpaquePointer(bitPattern: 1)
}
func MDDecoderClose(_ decoder: OpaquePointer) {
    decoderLock.lock()
    precondition(activeThreads.remove(ObjectIdentifier(Thread.current)) != nil)
    decoders -= 1
    decoderLock.unlock()
}
enum MediaDecodeThumbnail {
    static func renderFirstFrame(decoder: OpaquePointer, maximumSize: CGSize, colorSpace: (CGColorSpace, CGSize) -> Void) -> IOSurface? {
        Thread.sleep(forTimeInterval: 0.001)
        MDDecoderClose(decoder)
        return IOSurface()
    }
}
final class Session {
    let lock = NSLock()
    var invalidated = false
    let sandboxed = true
    let activity = NSObject()
    var thumbnailInputs: [UUID: MediaDecodeInputReader] = [:]
    static let surfaceBudget = MediaDecodeSurfaceBudget(maximumBytes: 256 * 1024 * 1024, maximumSurfaceBytes: 16 * 1024 * 1024)
    ADMISSION
    FIRST_FRAME
}
let session = Session()
let group = DispatchGroup()
let input = Input()
for _ in 0 ..< 64 {
    group.enter()
    func request() {
        session.firstFrame(input, size: 100, board: IOSurface(), slot: 0, width: 800, height: 800) { status, surface in
            if status == -2 {
                decoderLock.lock(); busyCount += 1; decoderLock.unlock()
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.001) { request() }
            } else {
                decoderLock.lock()
                precondition(!activeThreads.contains(ObjectIdentifier(Thread.current)))
                decoderLock.unlock()
                precondition(status == 1 && surface != nil)
                group.leave()
            }
        }
    }
    DispatchQueue.global().async { request() }
}
precondition(group.wait(timeout: .now() + 10) == .success)
precondition(peak > 1 && peak <= 3 && decoders == 0, "Working bytes must limit concurrency below eight decoder slots")
precondition(busyCount == 0, "64 requests must queue without XPC rejection and retry delays")
let releaseDeadline = DispatchTime.now() + 1
while Session.surfaceBudget.reservedBytes != 0 && DispatchTime.now() < releaseDeadline { Thread.sleep(forTimeInterval: 0.001) }
precondition(Session.surfaceBudget.reservedBytes == 0)
print("64 requests, peak at most three 80-MiB decoders, zero retained decoders at reply, busy retries passed")

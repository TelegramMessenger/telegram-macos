import Foundation
import CoreMedia

var clock = 0.0
var sleeps = 0
var readinessReads = 0
var readinessCallbacks = 0
var rendererDelay = 0.0
var transactionPublication = false
var checkSetupTransactions = false
final class DispatchQueue {
    static let main = DispatchQueue(label: "main")
    init(label: String) {}
    func async(_ body: () -> Void) {
        if checkSetupTransactions { precondition(CATransaction.pending.isEmpty, "Worker layer setup must be committed before main takes ownership") }
        body()
    }
}
enum CATransaction {
    static var depth = 0
    static var pending: [() -> Void] = []
    static func begin() { depth += 1 }
    static func setDisableActions(_ disabled: Bool) {}
    static func commit() {
        precondition(depth > 0)
        depth -= 1
        if depth == 0 { flush() }
    }
    static func flush() {
        let actions = pending
        pending.removeAll()
        actions.forEach { $0() }
    }
}
func mediaLabNow() -> Double { clock * 1000 }
enum Thread {
    static func sleep(forTimeInterval interval: Double) { clock += max(interval, 0.000000001); sleeps += 1 }
}
struct CMSampleBuffer {
    let pts: Double
    let duration = 1.0 / 30.0
}
func CMSampleBufferGetPresentationTimeStamp(_ sample: CMSampleBuffer) -> CMTime { CMTime(seconds: sample.pts, preferredTimescale: 1_000_000) }
func CMSampleBufferGetDuration(_ sample: CMSampleBuffer) -> CMTime { CMTime(seconds: sample.duration, preferredTimescale: 1_000_000) }
func CMSampleBufferGetNumSamples(_ sample: CMSampleBuffer) -> Int { 1024 }
func CMSampleBufferGetSampleAttachmentsArray(_ sample: CMSampleBuffer, createIfNecessary: Bool) -> Any? { nil }
let kCMSampleAttachmentKey_DisplayImmediately = "immediate"
func CMTimebaseGetTime(_ value: Synchronizer) -> CMTime { value.currentTime() }
final class Synchronizer {
    var timebase: Synchronizer { self }
    var delaysRateChangeUntilHasSufficientMediaData = true
    func addRenderer(_ renderer: Renderer) { if checkSetupTransactions { CATransaction.pending.append {} } }
    func setRate(_ rate: Float, time: CMTime) { clock = time.seconds }
    func currentTime() -> CMTime { CMTime(seconds: clock, preferredTimescale: 1_000_000) }
}
final class Renderer {
    init() { if checkSetupTransactions { CATransaction.pending.append {} } }
    var volume = 1.0
    var frame = CGRect.zero
    func addSublayer(_ layer: Renderer) { if checkSetupTransactions { CATransaction.pending.append {} } }
    var blocked = false
    var error: Error?
    var enqueued = 0
    var published = 0
    var isReadyForMoreMediaData: Bool {
        readinessReads += 1
        return !blocked || clock >= 0.4
    }
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        readinessCallbacks += 1
        clock += rendererDelay
        blocked = false
        block()
    }
    func stopRequestingMediaData() {}
    func enqueue(_ sample: CMSampleBuffer) {
        enqueued += 1
        if transactionPublication {
            CATransaction.pending.append { self.published += 1 }
        } else {
            published += 1
        }
    }
}
final class MediaLabReply<T> {
    var value: T?
    func finish(_ value: T) {
        if checkSetupTransactions { precondition(CATransaction.pending.isEmpty, "Layer attachment must be committed before playback is released") }
        self.value = value
    }
    func wait() throws -> T {
        if checkSetupTransactions { precondition(CATransaction.depth == 0, "No transaction may span a blocking worker wait") }
        return value!
    }
}
typealias AVSampleBufferDisplayLayer = Renderer
typealias NSRect = CGRect
final class NSTextField {
    init(labelWithString: String) {}
    var frame = CGRect.zero
}
final class NSWindow {
    enum Style { case titled }
    enum Backing { case buffered }
    final class View {
        var wantsLayer = false
        var layer: Renderer? = Renderer()
        func addSubview(_ label: NSTextField) {}
    }
    init(contentRect: CGRect, styleMask: [Style], backing: Backing, defer: Bool) {}
    var title = ""
    var isReleasedWhenClosed = true
    var contentView: View? = View()
    func orderFront(_ sender: Any?) {}
}
final class InitializationPlayback {
    let synchronizer = Synchronizer()
    let audio = Renderer()
    let videos: [Renderer]
    var window: NSWindow?
PRODUCTION_INITIALIZATION
}
enum MediaLabFailure: Error { case message(String) }
final class Playback {
    let synchronizer = Synchronizer()
    let audio = Renderer()
    let videos = (0 ..< 30).map { _ in Renderer() }
    let readinessQueue = DispatchQueue(label: "readiness")
    let lock = NSLock()
    var started = true
    var end = 0.0
    var audioEnd: Double?
    var videoEnd: [Int: Double] = [:]
    var audioUnderruns = 0
    var videoStalls = 0
    var lateness: [Double] = []
    var audioSamples = 0
    var videoFrames = 0
    var syncErrors: [Double] = []
    var pacingWaits: [Double] = []
    var rendererWaits: [Double] = []
    var inputLateness: [Double] = []
    var lateFrames: [[String: Double]] = []
PRODUCTION_ENQUEUE
}
let playback = Playback()
switch CommandLine.arguments[1] {
case "pacing":
    try playback.enqueue(CMSampleBuffer(pts: 0.5), track: 0, audio: false)
    precondition(sleeps <= 2, "Thirty animation tracks must not poll every millisecond while waiting for a known frame deadline")
    precondition(clock >= 0.25 && clock < 0.251 && playback.videoStalls == 0)
case "backpressure":
    playback.videos[0].blocked = true
    try playback.enqueue(CMSampleBuffer(pts: 0), track: 0, audio: false)
    precondition(readinessCallbacks == 1 && readinessReads <= 3 && sleeps == 0, "Display backpressure must wake on renderer readiness")
    precondition(playback.videoStalls == 0)
case "late-input":
    clock = 0.2
    try playback.enqueue(CMSampleBuffer(pts: 0), track: 0, audio: false)
    precondition(playback.videoStalls == 1 && playback.lateness[0] >= 199)
case "late-renderer":
    rendererDelay = 0.4
    playback.videos[0].blocked = true
    try playback.enqueue(CMSampleBuffer(pts: 0), track: 0, audio: false)
    precondition(playback.videoStalls == 1 && playback.lateness[0] >= 399)
case "audio":
    playback.audioEnd = -0.01
    try playback.enqueue(CMSampleBuffer(pts: 0), track: 0, audio: true)
    precondition(playback.audioSamples == 1024 && playback.audioUnderruns == 1 && playback.audio.enqueued == 1)
case "cached-grid", "cached-emoji":
    transactionPublication = true
    let count = CommandLine.arguments[1] == "cached-grid" ? 30 : 20
    for frame in 0 ..< 24 {
        for track in 0 ..< count {
            try playback.enqueue(CMSampleBuffer(pts: Double(frame) / 30), track: track, audio: false)
            precondition(playback.videos[track].published == frame + 1, "Cached frame publication must not wait for an implicit transaction on a worker without a run loop")
        }
    }
    precondition(playback.videoFrames == count * 24 && playback.videoStalls == 0)
    precondition(CATransaction.pending.isEmpty && CATransaction.depth == 0)
case "initialization":
    checkSetupTransactions = true
    for (count, audio, emoji) in [(30, false, false), (20, false, true), (1, true, false)] {
        _ = try InitializationPlayback(videoCount: count, hasAudio: audio, emoji: emoji)
        precondition(CATransaction.pending.isEmpty && CATransaction.depth == 0)
    }
default: fatalError("Unknown scenario")
}

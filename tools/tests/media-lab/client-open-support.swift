import Foundation
import CoreMedia
import CoreGraphics

WIRE_TYPES
AUDIO_FRAME
AUDIO_BUFFER
OPEN_REPLY
OPERATION

public enum MediaDecodePCMFormat { case int16 }
final class IOSurface {
    let allocationSize = 1024 * 1024
    let baseAddress = UnsafeMutableRawPointer.allocate(byteCount: 1024 * 1024, alignment: 8)
    var metadata = Data()
    var metadataReads = 0
    deinit { baseAddress.deallocate() }
}
enum MediaDecodeLimits {
    LIMITS
    static func marker(_ board: IOSurface, slot: Int32) -> UnsafeMutableRawPointer? { board.baseAddress }
    static func readMetadata(board: IOSurface, slot: Int32, count: Int) -> Data? {
        board.metadataReads += 1
        return board.metadata
    }
}
var ringReads = 0
func MDAtomicStore32(_ pointer: UnsafeMutableRawPointer, _ value: UInt32) { pointer.storeBytes(of: value, as: UInt32.self) }
func MDRingInitialize(_ pointer: UnsafeMutableRawPointer, _ size: Int, _ capacity: Int) -> Bool { true }
func MDRingRead(_ pointer: UnsafeMutableRawPointer, _ size: Int, _ capacity: Int, _ output: UnsafeMutableRawPointer?, _ count: Int) -> Int {
    ringReads += 1
    output?.copyMemory(from: pointer, byteCount: count)
    return count
}
final class Queue {
    func async(_ body: @escaping () -> Void) { body() }
    func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) {}
}
struct Policy { func contains(_ key: String) -> Bool { false } }
final class ReadAhead { func start() {} }
final class Entry {
    enum Input { case remote, file }
    let key = "webm"
    let slot: Int32 = 0
    let input = Input.remote
    var audio = false
    var ring: IOSurface?
    var id: Int64 = 0
    var remoteGeneration: UInt64 = 1
    var openingRemote = false
    var recovering = false
    var closing = false
    var initialVideo: Int?
    var pendingAction: ((UUID) -> Void)?
    var state = MediaDecodeStreamState.ready
    var info: MediaDecodeInfo?
    var resumeTime = CMTime.zero
    var discardBefore = CMTime.zero
    var readAhead: ReadAhead?
    let lifecycle = MediaDecodeOperation()
    let bufferedAudio = MediaDecodeAudioReadBuffer()
    func setState(_ state: MediaDecodeStreamState) { self.state = state }
}
final class MediaDecodeStream {
    let info: MediaDecodeInfo
    let readAhead: ReadAhead? = nil
    init(client: Client, token: UUID, info: MediaDecodeInfo, replyQueue: DispatchQueue?, audioBuffer: MediaDecodeAudioReadBuffer?, prefetchVideo: Bool) { self.info = info }
}
final class Remote {
    var closes: [Int64] = []
    var seeks: [CMTime] = []
    func close(_ id: Int64, reply: @escaping () -> Void) { closes.append(id); reply() }
    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void) {
        seeks.append(CMTime(value: value, timescale: timescale))
        reply(true)
    }
}
final class Client {
    let queue = Queue()
    var entries: [UUID: Entry] = [:]
    var board: IOSurface? = IOSurface()
    let policy = Policy()
    var generation: UInt64 = 1
    var timeout = 10.0
    let remote = Remote()
    func proxy() -> Remote? { remote }
    func sendOpen(_ entry: Entry, board: IOSurface, completion: @escaping (Int64, IOSurface?, Data?) -> Void) { completion(17, nil, nil) }
    func remove(_ token: UUID) { entries.removeValue(forKey: token) }
    func close(_ token: UUID) { if let entry = entries[token] { closeRemote(token, entry: entry) } }
    func closeRemote(_ token: UUID, entry: Entry) { entry.closing = true; remote.close(entry.id) {} }
    func disconnect(_ expected: UInt64, error: MediaDecodeError) { fatalError("Unexpected disconnect") }
    func receiveInitialVideo(_ entry: Entry, token: UUID, surface: IOSurface?, wire: Data?) -> Bool { surface == nil && wire == nil }
    func armTimeout(_ token: UUID, operation: UUID) {}
    func begin(_ token: UUID, failure: @escaping (MediaDecodeError) -> Void) -> (Entry, UUID)? {
        guard let entry = entries[token], let operation = entry.lifecycle.begin(failure) else { return nil }
        return (entry, operation)
    }
    func finish(_ token: UUID, _ operation: UUID) -> Entry? {
        guard let entry = entries[token], entry.lifecycle.finish(operation) else { return nil }
        return entry
    }
    OPEN_METHOD
    AUDIO_METHOD
    RECOVERY_METHODS
    func start(_ token: UUID, _ entry: Entry) -> Result<MediaDecodeStream, MediaDecodeError>? {
        entries[token] = entry
        var result: Result<MediaDecodeStream, MediaDecodeError>?
        openPrepared(token, replyQueue: nil) { result = $0 }
        return result
    }
    func recover(_ token: UUID, _ entry: Entry) {
        entries[token] = entry
        entry.recovering = true
        entry.setState(.recovering)
        reopen(token, entry: entry)
    }
}
func check(_ accepted: Bool, _ message: String) {
    if !accepted {
        print(message)
        exit(1)
    }
}
func metadata(audio: Bool, word: Int64) -> Data {
    MediaDecodeWire.encode([audio ? 0 : 2, audio ? 0 : 2, audio ? 44100 : 0, audio ? 2 : 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern), 0, 0, 0, 0, 0, 0, 0, word])
}
let scenario = CommandLine.arguments[1]
let rate = Double(CommandLine.arguments[2])!
let audio = scenario.hasPrefix("audio-")
let invalid = scenario.contains("invalid")
let changed = scenario.contains("changed")
let seeking = scenario.contains("seek")
let recovering = scenario.contains("reopen") || changed || seeking
let packet = MediaDecodeAudioRecord(data: Data(repeating: 7, count: 40), pts: .zero, sampleCount: 10)
let bytes = MediaDecodeAudioBatch.encode([packet], channels: 2)!
let client = Client()
let token = UUID()
let entry = Entry()
entry.audio = audio
if audio {
    entry.ring = IOSurface()
    bytes.copyBytes(to: entry.ring!.baseAddress.assumingMemoryBound(to: UInt8.self), count: bytes.count)
}
let word = audio ? (invalid ? Int64(MediaDecodeLimits.audioCapacity + 1) : Int64(bytes.count)) : Int64(bitPattern: rate.bitPattern)
client.board!.metadata = metadata(audio: audio, word: word)
if recovering {
    entry.info = MediaDecodeInfo(wire: metadata(audio: audio, word: audio ? 0 : Int64(bitPattern: (changed ? rate + 1 : rate).bitPattern)))
    if seeking { entry.resumeTime = CMTime(value: 1, timescale: 2) }
    client.recover(token, entry)
    if invalid || changed {
        if case let .failed(error) = entry.state {
            check(error == (changed ? .rejected : .invalidReply), "Wrong recovery failure: \(error)")
        } else { check(false, "Invalid metadata survived recovery") }
        check(client.remote.closes == [17], "Rejected recovery did not tear down the remote stream")
        exit(0)
    }
    if case .ready = entry.state {} else { check(false, "Valid \(audio ? "audio" : "video") reopen failed: \(entry.state)") }
    check(!entry.recovering && !entry.closing, "Reopen did not restore the stream")
    check(entry.discardBefore == entry.resumeTime, "Reopen lost its discard position")
    check(client.remote.seeks == (seeking ? [entry.resumeTime] : []), "Reopen lost its resume seek")
} else {
    let result = client.start(token, entry)
    if invalid {
        if case let .failure(error) = result {
            check(error == (audio ? .invalidReply : .rejected), "Wrong open failure: \(error)")
        } else { check(false, "Invalid metadata survived open") }
        check(client.remote.closes == [17], "Rejected open did not tear down the remote stream")
        exit(0)
    }
    if case let .success(stream) = result {
        check(stream.info.frameRate == (audio ? 0 : rate), "Open lost stream FPS")
    } else { check(false, "Valid \(audio ? "audio" : "video") open failed: \(String(describing: result))") }
}
check(client.remote.closes.isEmpty, "Valid stream was closed")
check(ringReads == (audio ? 1 : 0), "Video metadata was consumed as audio")
check(client.board!.metadataReads == (audio ? 2 : 1), "Video open performed redundant audio metadata validation")
let initial = entry.bufferedAudio.take()
if audio && !seeking {
    check(initial?.data == packet.data && initial?.pts == packet.pts && initial?.sampleCount == packet.sampleCount, "Audio bootstrap changed")
} else { check(initial == nil, "Unexpected audio bootstrap") }
check(entry.bufferedAudio.take() == nil, "Duplicate audio bootstrap")

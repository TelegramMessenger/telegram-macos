import Foundation
import CoreMedia

enum MediaDecodeError { case closed, interrupted, poisoned, rejected, unavailable, invalidReply }
enum State { case ready, recovering, failed(MediaDecodeError) }
final class Queue {
    var timers: [() -> Void] = []
    func async(_ body: @escaping () -> Void) { body() }
    func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) { timers.append(execute) }
}
final class Lifecycle {
    var isClosed = false
    var current: UUID?
    func close(_ error: MediaDecodeError) { isClosed = true; current = nil }
}
final class Buffer { func close() {}; func reset() {} }
final class Board {
    let baseAddress = UnsafeMutableRawPointer.allocate(byteCount: 4, alignment: 4)
    var allocationSize = 4
    deinit { baseAddress.deallocate() }
}
func MDAtomicStore32(_ pointer: UnsafeMutableRawPointer, _ value: UInt32) { pointer.storeBytes(of: value, as: UInt32.self) }
func MDRingInitialize(_ pointer: UnsafeMutableRawPointer, _ size: Int, _ capacity: Int) -> Bool { true }
struct MediaDecodeInfo {
    var frameRate = 30.0
    var width = 2, height = 2, sampleRate = 0, channels = 0
    init?(wire: Data) { if wire.isEmpty { return nil } }
}
enum MediaDecodeLimits {
    static let audioCapacity = 1
    static var validInfo = true
    static func marker(_ board: Board, slot: Int32) -> UnsafeMutableRawPointer? { board.baseAddress }
    static func readMetadata(board: Board, slot: Int32, count: Int) -> Data? { validInfo ? Data([1]) : Data() }
}
struct Policy { func contains(_ key: String) -> Bool { false } }
final class Entry {
    enum Input { case remote, file }
    let key = "culprit"
    let slot: Int32 = 0
    let input = Input.remote
    var ring: Board?
    var id: Int64 = 0
    var remoteGeneration: UInt64 = 1
    var openingRemote = false
    var closingRemote = false
    var recovering = true
    var closing = false
    var initialVideo: Int?
    var pendingAction: ((UUID) -> Void)?
    var stateHandler: (() -> Void)?
    var state = State.recovering
    var info = MediaDecodeInfo(wire: Data([1]))
    var resumeTime = CMTime.zero
    var discardBefore = CMTime.zero
    let lifecycle = Lifecycle()
    let bufferedAudio = Buffer()
    func setState(_ state: State) { self.state = state }
}
final class Remote {
    var closes: [(Int64, () -> Void)] = []
    var seeks: [(Bool) -> Void] = []
    func close(_ id: Int64, reply: @escaping () -> Void) { closes.append((id, reply)) }
    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void) { seeks.append(reply) }
}
final class Client {
    let queue = Queue()
    var entries: [UUID: Entry] = [:]
    var board: Board? = Board()
    let policy = Policy()
    var generation: UInt64 = 1
    var ready = true
    var timeout = 10.0
    var disconnected = false
    let remote = Remote()
    var opens: [(Int64, Int?, Data?) -> Void] = []
    func proxy() -> Remote? { remote }
    func sendOpen(_ entry: Entry, board: Board, completion: @escaping (Int64, Int?, Data?) -> Void) { opens.append(completion) }
    func remove(_ token: UUID, recycleRing: Bool = false) { entries.removeValue(forKey: token); MDAtomicStore32(board!.baseAddress, 0) }
    func disconnect(_ expected: UInt64, error: MediaDecodeError) { if generation == expected { disconnected = true } }
    func receiveInitialVideo(_ entry: Entry, token: UUID, surface: Int?, wire: Data?) -> Bool { true }
    func receiveInitialAudio(_ entry: Entry, board: Board, info: MediaDecodeInfo) -> Bool { true }
    func armTimeout(_ token: UUID, operation: UUID) {}
    RECOVERY_METHODS
    CLOSE_METHODS
    func start(_ token: UUID, _ entry: Entry) { entries[token] = entry; reopen(token, entry: entry) }
    func fail(_ token: UUID) { failRecovery(token, error: .invalidReply) }
}
let scenario = CommandLine.arguments[1]
let client = Client()
let token = UUID()
if scenario == "lifetime" {
    var retained: Entry? = Entry()
    weak var released = retained
    client.start(token, retained!)
    client.opens.removeFirst()(17, nil, nil)
    client.close(token)
    client.remote.closes.removeFirst().1()
    retained = nil
    precondition(released == nil, "Acknowledged teardown retained input until timeout")
    exit(0)
}
let entry = Entry()
if scenario == "seek" { entry.resumeTime = CMTime(value: 1, timescale: 2) }
client.start(token, entry)
if scenario != "open" {
    if scenario == "invalid" { MediaDecodeLimits.validInfo = false }
    client.opens.removeFirst()(17, nil, nil)
}
if scenario == "failed" { client.fail(token) }
client.close(token)
client.close(token)
precondition(client.entries[token] === entry, "Recovery cancellation released live attribution")
MDAtomicStore32(client.board!.baseAddress, 2)
precondition(client.entries[token]?.key == "culprit", "Native fault lost its payload")
if scenario == "open" {
    precondition(client.remote.closes.isEmpty)
    client.opens.removeFirst()(17, nil, nil)
}
precondition(entry.id == 17, "Teardown lost its remote ID before acknowledgement")
precondition(client.remote.closes.count == 1, "Teardown must be sent exactly once")
if scenario == "seek" {
    client.remote.seeks.removeFirst()(false)
    precondition(client.remote.closes.count == 1, "Late seek response duplicated teardown")
}
precondition(client.board!.baseAddress.load(as: UInt32.self) == 2, "Native crash marker cleared before teardown")
if scenario == "timeout" {
    client.queue.timers.forEach { $0() }
    precondition(client.disconnected, "Missing teardown acknowledgement must disconnect")
} else {
    client.remote.closes.removeFirst().1()
    precondition(client.entries.isEmpty, "Acknowledged cancellation leaked its admission")
    precondition(client.board!.baseAddress.load(as: UInt32.self) == 0)
    client.queue.timers.forEach { $0() }
    precondition(!client.disconnected, "Completed teardown disconnected a replacement")
}

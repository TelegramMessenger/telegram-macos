import Foundation

final class Queue {
    var work: [() -> Void] = []
    var timers: [() -> Void] = []
    func async(_ body: @escaping () -> Void) { work.append(body) }
    func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) { timers.append(execute) }
    func drain() { while !work.isEmpty { work.removeFirst()() } }
    func expire() { let current = timers; timers.removeAll(); current.forEach { $0() }; drain() }
}
final class IOSurface {}
enum MediaDecodeLimits {
    static let maximumStreams = 64
    static func makeBoard() -> IOSurface? { IOSurface() }
    static func interface() -> Int { 1 }
}
protocol MediaDecodeServiceXPC { func ping(reply: @escaping (Bool) -> Void) }
final class Connection: MediaDecodeServiceXPC {
    var invalidationHandler: (() -> Void)?
    var interruptionHandler: (() -> Void)?
    var remoteObjectInterface: Int?
    var resumed = 0
    var invalidated = 0
    var pings: [(Bool) -> Void] = []
    func resume() { resumed += 1 }
    func invalidate() { invalidated += 1; invalidationHandler?() }
    func remoteObjectProxyWithErrorHandler(_ error: @escaping (Error) -> Void) -> Any { self }
    func ping(reply: @escaping (Bool) -> Void) { pings.append(reply) }
}
STANDBY_IMPLEMENTATION
enum MediaDecodeError { case interrupted, rejected, unavailable }
final class Client {
    let queue: Queue
    var makeConnection: () -> Connection?
    var standby: MediaDecodeStandby?
    var connection: Connection?
    var board: IOSurface?
    var ready = false
    var generation: UInt64 = 0
    var starters: [(Bool) -> Void] = []
    var timeout = 10.0
    init(queue: Queue, primary: @escaping () -> Connection?, secondary: @escaping () -> Connection?) {
        self.queue = queue
        makeConnection = primary
        standby = MediaDecodeStandby(queue: queue, makeConnection: secondary)
    }
    func disconnect(_ expected: UInt64, error: MediaDecodeError) {
        guard generation == expected else { return }
        generation += 1
        connection?.invalidationHandler = nil
        connection?.interruptionHandler = nil
        connection?.invalidate()
        connection = nil
        board = nil
        ready = false
    }
    func proxy() -> Connection? { connection }
    CONNECT_IMPLEMENTATION
    func open(_ completion: @escaping (Bool) -> Void) { connect(completion) }
}
let queue = Queue()
var connections: [Connection] = []
let scenario = CommandLine.arguments[1]
if scenario == "connection" {
    var primary: [Connection] = []
    var secondary: [Connection] = []
    let client = Client(queue: queue, primary: { let value = Connection(); primary.append(value); return value }, secondary: { let value = Connection(); secondary.append(value); return value })
    var ready = 0
    client.open { precondition($0); ready += 1 }
    precondition(ready == 0 && primary.count == 1 && secondary.isEmpty)
    primary[0].pings.removeFirst()(true)
    queue.drain()
    precondition(ready == 1 && secondary.count == 1)
    secondary[0].pings.removeFirst()(true)
    queue.drain()
    let originalBoard = client.board
    let obsoleteInvalidation = primary[0].invalidationHandler!
    client.disconnect(client.generation, error: .interrupted)
    client.open { precondition($0); ready += 1 }
    precondition(ready == 2, "Warm handoff waited for another service launch or handshake")
    precondition(client.connection === secondary[0] && client.board !== originalBoard)
    precondition(secondary[0].pings.isEmpty && secondary[0].resumed == 1 && primary.count == 2)
    obsoleteInvalidation()
    queue.drain()
    precondition(client.ready && client.connection === secondary[0])
    primary[1].pings.removeFirst()(true)
    queue.drain()
    client.disconnect(client.generation, error: .interrupted)
    client.open { precondition($0); ready += 1 }
    precondition(ready == 3 && client.connection === primary[1] && secondary.count == 2)
    precondition(primary[1].pings.isEmpty && primary[1].resumed == 1)
    exit(0)
}
var standby: MediaDecodeStandby? = MediaDecodeStandby(queue: queue) {
    if scenario == "missing" { return nil }
    let connection = Connection()
    connections.append(connection)
    return connection
}
weak var weakStandby = standby
var results: [Bool] = []
standby!.prepare(timeout: 10) { results.append($0) }
if scenario == "missing" {
    precondition(results == [false])
    precondition(standby!.take() == nil)
    precondition(queue.timers.isEmpty)
    exit(0)
}
let original = connections[0]
let invalidation = original.invalidationHandler!
precondition(original.resumed == 1 && original.pings.count == 1)
precondition(!standby!.isReady && standby!.take() == nil && results.isEmpty)
switch scenario {
case "handoff", "late":
    standby!.prepare(timeout: 10) { results.append($0) }
    precondition(connections.count == 1 && original.pings.count == 1)
    original.pings.removeFirst()(true)
    queue.drain()
    precondition(results == [true, true] && standby!.isReady)
    if scenario == "late" { invalidation() }
    let adopted = standby!.take()!
    precondition(adopted.0 === original && standby!.take() == nil)
    precondition(adopted.0.resumed == 1)
    invalidation()
    queue.drain()
    standby = nil
    precondition(weakStandby == nil)
    queue.expire()
    precondition(original.invalidated == 0 && results == [true, true])
case "timeout":
    queue.expire()
    precondition(results == [false] && original.invalidated == 1)
    standby!.prepare(timeout: 10) { results.append($0) }
    precondition(connections.count == 2)
    original.pings.removeFirst()(true)
    invalidation()
    queue.drain()
    precondition(!standby!.isReady && results == [false])
    connections[1].pings.removeFirst()(true)
    queue.drain()
    precondition(results == [false, true] && standby!.take()!.0 === connections[1])
case "crash":
    original.pings.removeFirst()(true)
    queue.drain()
    invalidation()
    queue.drain()
    precondition(!standby!.isReady && standby!.take() == nil)
    precondition(results == [true] && original.invalidated == 1)
case "lifetime":
    standby = nil
    precondition(weakStandby == nil && results == [false] && original.invalidated == 1)
    original.pings.removeFirst()(true)
    queue.expire()
    precondition(results == [false])
case "bounded":
    for _ in 0 ..< MediaDecodeLimits.maximumStreams { standby!.prepare(timeout: 10) { results.append($0) } }
    precondition(results == [false] && connections.count == 1 && original.pings.count == 1)
    original.pings.removeFirst()(true)
    queue.drain()
    precondition(results.count == MediaDecodeLimits.maximumStreams + 1 && results.filter { $0 }.count == MediaDecodeLimits.maximumStreams)
default: preconditionFailure("Unknown scenario")
}

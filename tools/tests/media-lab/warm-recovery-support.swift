import Foundation

final class Queue {
    var timers: [() -> Void] = []
    func asyncAfter(deadline: DispatchTime, execute: @escaping () -> Void) { timers.append(execute) }
}
final class Standby { var isReady = true }
struct Budget {
    var deadline = Double.infinity
    func expired(at time: Double) -> Bool { time >= deadline }
}
final class Entry {
    var recovering = true
    var recovery = Budget()
}
enum Error { case unavailable }
final class Client {
    let queue = Queue()
    var standby: Standby? = Standby()
    var entries: [UUID: Entry] = [UUID(): Entry(), UUID(): Entry()]
    var generation: UInt64 = 1
    var recoveryScheduled = false
    var reopened = 0
    var failures = 0
    func connect(_ completion: @escaping (Bool) -> Void) { completion(true) }
    func reopen(_ token: UUID, entry: Entry) { reopened += 1; entry.recovering = false }
    func failRecovery(_ token: UUID, error: Error) { failures += 1; entries.removeValue(forKey: token) }
    RECOVERY_METHOD
    func start() { scheduleRecovery() }
}
let client = Client()
switch CommandLine.arguments[1] {
case "warm":
    client.start()
    precondition(client.reopened == 2, "Healthy streams waited for a relaunch timer despite a ready standby")
    precondition(client.queue.timers.isEmpty)
    precondition(!client.recoveryScheduled)
case "cold":
    client.standby = nil
    client.start()
    client.start()
    precondition(client.reopened == 0)
    precondition(client.queue.timers.count == 1)
    client.queue.timers.removeFirst()()
    precondition(client.reopened == 2)
case "expired":
    client.entries.values.forEach { $0.recovery.deadline = 0 }
    client.start()
    precondition(client.reopened == 0)
    precondition(client.failures == 2)
    precondition(client.queue.timers.isEmpty)
default: preconditionFailure("Unknown scenario")
}

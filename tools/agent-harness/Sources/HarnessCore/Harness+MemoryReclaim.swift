import Foundation

extension Harness {
    var reclaimBlocked: Bool {
        stateLock.lock()
        let restarting = pendingRestart != nil
        stateLock.unlock()
        return restarting || phase != .ready || !isIdle
    }

    func reclaimMemoryWhileIdle(_ link: AgentLink, settings: VMMemoryReclaim.Settings = .standard) {
        Thread.detachNewThread { [weak self] in
            var lastBusy = Date()
            var lastReclaim: Date?
            while true {
                Thread.sleep(forTimeInterval: settings.tick)
                guard let self, self.isCurrent(link) else {
                    return
                }
                let now = Date()
                if self.reclaimBlocked {
                    lastBusy = now
                    continue
                }
                guard VMMemoryReclaim.shouldReclaim(idleFor: now.timeIntervalSince(lastBusy), sinceLast: lastReclaim.map { now.timeIntervalSince($0) }, settings: settings) else {
                    continue
                }
                lastReclaim = now
                autoreleasepool { self.reclaimOnce(link, settings: settings) }
            }
        }
    }

    private func reclaimOnce(_ link: AgentLink, settings: VMMemoryReclaim.Settings) {
        stateLock.lock()
        let machine = currentMachine
        stateLock.unlock()
        guard let machine, case let .success(stats) = vmStats(), stats.memoryTotal > 0 else {
            return
        }
        let configured = machine.configuredMemoryMB
        let availableMB = UInt64(max(0, stats.memoryAvailable)) / 1_048_576
        let usedMB = UInt64(max(0, stats.memoryTotal - stats.memoryAvailable)) / 1_048_576
        guard let target = VMMemoryReclaim.target(configuredMB: configured, availableMB: availableMB, settings: settings), !reclaimBlocked, isCurrent(link) else {
            return
        }
        journal.log("vm", "memory: idle, giving about \(configured - target) MB back to macOS (guest uses \(usedMB) of \(configured) MB)")
        machine.setMemoryTarget(megabytes: target)
        var interrupted = false
        for _ in 0..<max(1, Int(settings.hold)) {
            Thread.sleep(forTimeInterval: 1)
            if reclaimBlocked || !isCurrent(link) {
                interrupted = true
                break
            }
        }
        machine.setMemoryTarget(megabytes: nil)
        journal.log("vm", interrupted ? "memory: the agent got busy, gave the guest its full \(configured) MB back right away" : "memory: reclaimed up to \(configured - target) MB; the guest has its full \(configured) MB again and only touches it when it needs it")
    }
}

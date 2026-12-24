import Foundation

package final class NewsDeadlineTimer {
    private var work: DispatchWorkItem?
    private var due: TimeInterval = 0
    private var action: () -> Void

    package init(_ action: @escaping () -> Void = {}) {
        self.action = action
    }

    package var isArmed: Bool { work != nil }

    package func schedule(after delay: Double) {
        cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.work = nil
            self?.action()
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
    }

    package func schedule(after delay: Double, _ action: @escaping () -> Void) {
        self.action = action
        schedule(after: delay)
    }

    package func scheduleIfIdle(after delay: Double) {
        guard work == nil else { return }
        schedule(after: delay)
    }

    package func extend(until deadline: TimeInterval) {
        due = max(due, deadline)
        guard work == nil else { return }
        armUntilDue()
    }

    package func push(delay: Double) {
        due = ProcessInfo.processInfo.systemUptime + delay
        guard work == nil else { return }
        armUntilDue()
    }

    private func armUntilDue() {
        let remaining = due - ProcessInfo.processInfo.systemUptime
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.work = nil
            if self.due - ProcessInfo.processInfo.systemUptime > 0.001 {
                self.armUntilDue()
                return
            }
            self.action()
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, remaining), execute: item)
    }

    package func cancel() {
        work?.cancel()
        work = nil
        due = 0
    }

    deinit {
        work?.cancel()
    }
}

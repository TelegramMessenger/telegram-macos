import Foundation
import HarnessCore

struct ConsoleEntry: Identifiable, Equatable {
    let id = UUID()
    let command: String
    var output: String
    var code: Int?
    var seconds: Double?
}

@MainActor
extension HarnessController {
    func refreshComputer() {
        extras = harness?.toolboxExtras ?? ToolboxExtras()
        guard let harness, phase == .ready || phase == .starting else {
            vmStats = nil
            vmStatsError = isRunning ? nil : L10n.tr("harnessController.Computer.the.agent.isn.t.running")
            return
        }
        Task.detached {
            let result = harness.vmStats()
            await MainActor.run {
                switch result {
                case let .success(stats):
                    self.vmStats = stats
                    self.vmStatsError = nil
                case let .failure(error):
                    self.vmStatsError = error.localizedMessage
                }
            }
        }
    }

    func runInVM(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let harness, !trimmed.isEmpty, !consoleBusy else { return }
        consoleBusy = true
        console.append(ConsoleEntry(command: trimmed, output: ""))
        let index = console.count - 1
        Task.detached {
            let result = harness.vmRun(trimmed)
            await MainActor.run {
                guard index < self.console.count else { return }
                switch result {
                case let .success(run):
                    self.console[index].output = run.output
                    self.console[index].code = run.code
                    self.console[index].seconds = run.seconds
                case let .failure(error):
                    self.console[index].output = error.localizedMessage
                    self.console[index].code = -1
                }
                self.consoleBusy = false
                if self.console.count > 50 {
                    self.console.removeFirst(self.console.count - 50)
                }
            }
        }
    }

    func stopProcess(_ pid: Int) {
        guard let harness else { return }
        stoppingProcesses.insert(pid)
        Task.detached {
            let result = harness.vmStop(pid: pid)
            await MainActor.run {
                self.stoppingProcesses.remove(pid)
                if case let .failure(error) = result {
                    self.message = L10n.tr("harnessController.Computer.couldn.t.stop", L10n.argument(pid), L10n.argument(error.localizedMessage))
                }
                self.refreshComputer()
            }
        }
    }

    func installSoftware(_ names: [String], pip: Bool) {
        guard let harness else { return }
        let clean = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let bad = clean.first(where: { !ToolboxExtras.valid($0, pip: pip) }) {
            message = L10n.tr("harnessController.Computer.isn.t.a.valid.package.name", L10n.argument(bad), L10n.argument(pip ? "Python" : "Debian"))
            return
        }
        guard !clean.isEmpty else { return }
        Task.detached {
            let result = harness.installPackages(pip ? ToolboxExtras(pip: clean) : ToolboxExtras(apt: clean))
            await MainActor.run {
                switch result {
                case let .success(text): self.message = text
                case let .failure(error): self.message = error.localizedMessage
                }
                self.extras = harness.toolboxExtras
            }
        }
    }
}

import Foundation
import HarnessCore

@MainActor
extension HarnessController {
    var deepMemoryInstalled: Bool {
        installedPlugins.contains(HarnessPlugins.memoryId)
    }

    func refreshMemory() {
        guard let harness, let memory = harness.memory else { return }
        memories = memory.all.sorted { $0.updated > $1.updated }
        lastMemoryReview = memory.lastReflection
        learnUsage = harness.appUsage.isEnabled
        usageEvents = harness.appUsage.count
        deepPaused = harness.deepMemory.isPaused
        guard harness.deepMemory.isInstalled, harness.isRunning else {
            deepStatus = nil
            return
        }
        let deep = harness.deepMemory!
        DispatchQueue.global(qos: .userInitiated).async {
            let status = deep.status(memory: memory)
            let learned = status.running ? deep.learned(limit: 200) : .success([])
            Task { @MainActor in
                self.deepStatus = status
                switch learned {
                case let .success(facts):
                    self.learnedFacts = facts.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                    self.learnedError = nil
                case let .failure(error):
                    self.learnedError = error.localizedMessage
                }
            }
        }
    }

    func setDeepMemory(_ enabled: Bool) {
        guard let harness else { return }
        if enabled && !deepMemoryInstalled {
            if let plugin = HarnessPlugins.plugin(id: HarnessPlugins.memoryId) {
                install(plugin)
            }
            return
        }
        harness.deepMemory.setPaused(!enabled)
        if enabled {
            harness.deepMemory.scheduleSync(memory: harness.memory, usage: harness.appUsage, force: true)
        }
        refreshMemory()
    }

    func setLearnUsage(_ enabled: Bool) {
        harness?.appUsage.setEnabled(enabled)
        refreshMemory()
        message = enabled ? L10n.tr("harnessController.Memory.the.agent.will.learn.your.routines.from.which") : L10n.tr("harnessController.Memory.stopped.learning.from.app.usage.and.deleted.the")
    }

    func syncDeepMemoryNow() {
        guard let harness else { return }
        harness.deepMemory.scheduleSync(memory: harness.memory, usage: harness.appUsage, force: true)
        message = L10n.tr("harnessController.Memory.sending.everything.new.to.deep.memory")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.refreshMemory()
        }
    }

    func askMemory(_ question: String) {
        guard let harness, !askingMemory else { return }
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        askingMemory = true
        memoryAnswer = nil
        let deep = harness.deepMemory!
        DispatchQueue.global(qos: .userInitiated).async {
            let result = deep.reflect(trimmed)
            Task { @MainActor in
                self.askingMemory = false
                switch result {
                case let .success(answer):
                    self.memoryAnswer = answer
                case let .failure(error):
                    self.memoryAnswer = nil
                    self.message = error.localizedMessage
                }
            }
        }
    }

    func addMemory(_ text: String, kind: MemoryItem.Kind) -> Bool {
        guard let harness, let memory = harness.memory else { return false }
        switch memory.remember(text, kind: kind, source: "Dictator") {
        case .success:
            harness.deepMemory.scheduleSync(memory: memory, usage: nil)
            refreshMemory()
            return true
        case let .failure(error):
            message = error.localizedMessage
            return false
        }
    }

    func forgetMemory(_ id: Int) {
        guard let harness else { return }
        harness.memory.forget(id: id)
        harness.deepMemory.scheduleSync(memory: harness.memory, usage: nil)
        refreshMemory()
    }

    func clearMemory() {
        guard let harness else { return }
        harness.memory.clear()
        harness.appUsage.clearEvents()
        learnedFacts = []
        memoryAnswer = nil
        refreshMemory()
        guard harness.deepMemory.isInstalled, harness.isRunning else {
            message = L10n.tr("harnessController.Memory.the.agent.s.memory.is.empty")
            return
        }
        let deep = harness.deepMemory!
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = deep.clear()
            Task { @MainActor in
                self.refreshMemory()
                self.message = failure.map { L10n.tr("harnessController.Memory.saved.memories.are.gone.but.deep.memory.couldn", L10n.argument($0.message)) } ?? L10n.tr("harnessController.Memory.the.agent.s.memory.is.empty")
            }
        }
    }

    func reviewMemoryNow() {
        guard let harness, !reviewingMemory else { return }
        reviewingMemory = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = harness.reviewMemory()
            Task { @MainActor in
                guard let self else { return }
                self.reviewingMemory = false
                self.refreshMemory()
                switch result {
                case let .success(count):
                    self.message = count == 0 ? L10n.tr("harnessController.Memory.memory.review.nothing.to.change") : L10n.tr("harnessController.Memory.memory.review.change", count)
                case let .failure(error):
                    self.message = L10n.tr("harnessController.Memory.memory.review.failed", L10n.argument(error.localizedMessage))
                }
            }
        }
    }
}

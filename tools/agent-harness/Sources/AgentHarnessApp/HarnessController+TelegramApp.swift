import AppKit
import HarnessCore

extension HarnessController {
    static let telegramAppScanInterval: (visible: TimeInterval, hidden: TimeInterval) = (5, 30)

    func refreshTelegramApp(connected: Bool, force: Bool = false) {
        guard !connected else {
            telegramAppScan = nil
            if telegramAppProblem != nil {
                telegramAppProblem = nil
            }
            return
        }
        let now = Date()
        if !force, let last = telegramAppScan, now.timeIntervalSince(last) < (refreshesOften ? HarnessController.telegramAppScanInterval.visible : HarnessController.telegramAppScanInterval.hidden) {
            return
        }
        telegramAppScan = now
        let identifiers = TelegramApps.allBundleIdentifiers
        let running = identifiers.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }.filter { !$0.isTerminated }.compactMap(\.bundleURL)
        let refused = ClientPeer.refusedRecently().compactMap { NSRunningApplication(processIdentifier: $0) }.filter { identifiers.contains($0.bundleIdentifier ?? "") }.compactMap(\.bundleURL)
        Task.detached(priority: .utility) {
            let problem = TelegramApps.problem(installed: TelegramApps.installed(), running: running.compactMap { TelegramApps.app(at: $0) }, refused: refused.compactMap { TelegramApps.app(at: $0) }, connected: false)
            await MainActor.run { [weak self] in
                guard let self, !self.telegramConnected, self.telegramAppProblem != problem else {
                    return
                }
                self.telegramAppProblem = problem
            }
        }
    }

    func getTelegramForTeleharness() {
        if let rehearsal {
            rehearsal.fixTelegram()
            return
        }
        let app = TelegramApps.downloadAppURL
        NSWorkspace.shared.open(NSWorkspace.shared.urlForApplication(toOpen: app) != nil ? app : TelegramApps.downloadWebURL)
    }

    func switchToHarnessTelegram(from wrong: TelegramApp, to harness: TelegramApp) {
        if let rehearsal {
            rehearsal.fixTelegram()
            return
        }
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: wrong.bundleIdentifier).filter { $0.bundleURL?.standardizedFileURL == wrong.url }
        instances.forEach { $0.terminate() }
        Task { @MainActor [weak self] in
            for _ in 0 ..< 60 where instances.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard let self else {
                return
            }
            guard !instances.contains(where: { !$0.isTerminated }) else {
                self.message = L10n.tr("harnessController.TelegramApp.quit.first.then.open.the.telegram.build.for", L10n.argument(wrong.title)) //TODOLANG
                return
            }
            NSWorkspace.shared.openApplication(at: harness.url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                guard let error else {
                    return
                }
                Task { @MainActor [weak self] in
                    self?.message = L10n.tr("harnessController.TelegramApp.couldn.t.open.the.telegram.build.for.dictator", L10n.argument(error.localizedDescription)) //TODOLANG
                }
            }
            self.refreshTelegramApp(connected: self.telegramConnected, force: true)
        }
    }
}

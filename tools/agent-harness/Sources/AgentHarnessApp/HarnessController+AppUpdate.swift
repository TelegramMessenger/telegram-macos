import AppKit
import HarnessCore

extension HarnessController {
    var canUpdateApp: Bool {
        return harness?.updates != nil
    }

    var appVersionTitle: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info["CFBundleVersion"] as? String ?? "1"
        return "Dictator \(version) (\(build))" //TODOLANG
    }

    var appUpdateDetail: String {
        switch appUpdate {
        case .idle:
            guard canUpdateApp else {
                return L10n.tr("harnessController.AppUpdate.this.build.doesn.t.update.itself") //TODOLANG
            }
            if appUpdateChecking {
                return L10n.tr("harnessController.AppUpdate.checking.through.telegram") //TODOLANG
            }
            return appUpdateLastCheck.map { L10n.tr("harnessController.AppUpdate.up.to.date.checked", L10n.argument(RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()))) } ?? L10n.tr("harnessController.AppUpdate.updates.arrive.through.telegram") //TODOLANG
        case let .available(item):
            if let download = appUpdateDownload {
                return L10n.tr("harnessController.AppUpdate.downloading.through.telegram", L10n.argument(item.title), L10n.argument(Int(download.fraction * 100))) //TODOLANG
            }
            return L10n.tr("harnessController.AppUpdate.is.available.waiting.for.telegram.to.download.it", L10n.argument(item.title)) //TODOLANG
        case let .verifying(item):
            return L10n.tr("harnessController.AppUpdate.checking.the.signature.of", L10n.argument(item.title)) //TODOLANG
        case let .ready(item, _):
            return appAutoInstall ? L10n.tr("harnessController.AppUpdate.is.downloaded.dictator.restarts.to.install.it.as", L10n.argument(item.title)) : L10n.tr("harnessController.AppUpdate.is.ready.to.install", L10n.argument(item.title)) //TODOLANG
        case let .installing(item):
            return L10n.tr("harnessController.AppUpdate.installing", L10n.argument(item.title)) //TODOLANG
        case let .failed(item, message):
            let localized = CoreL10n.diagnostic(message)
            return item.map { "\($0.title): \(localized)" } ?? localized
        }
    }

    var appUpdateReady: HarnessAppcastItem? {
        if case let .ready(item, _) = appUpdate {
            return item
        }
        return nil
    }

    func observeAppUpdates() {
        guard let updates = harness?.updates else {
            return
        }
        updates.onChange = { [weak self] in
            Task { @MainActor in self?.refreshAppUpdate() }
        }
        updates.onReady = { [weak self] _, _ in
            Task { @MainActor in self?.appUpdateTick() }
        }
        refreshAppUpdate()
        appUpdateTimer?.invalidate()
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.appUpdateTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        appUpdateTimer = timer
    }

    func refreshAppUpdate() {
        guard let updates = harness?.updates else {
            return
        }
        let lastCheck = updates.lastCheck
        let state = updates.state
        if appUpdateChecking, lastCheck != appUpdateLastCheck || state != .idle {
            appUpdateChecking = false
        }
        if appUpdate != state {
            appUpdate = state
        }
        let download = updates.download
        if appUpdateDownload != download {
            appUpdateDownload = download
        }
        if appAutoInstall != updates.autoInstall {
            appAutoInstall = updates.autoInstall
        }
        if appUpdateLastCheck != lastCheck {
            appUpdateLastCheck = lastCheck
        }
    }

    func checkForAppUpdates() {
        guard let updates = harness?.updates else {
            message = L10n.tr("harnessController.AppUpdate.this.build.of.dictator.doesn.t.update.itself") //TODOLANG
            return
        }
        guard telegramConnected else {
            message = L10n.tr("harnessController.AppUpdate.open.telegram.to.check.for.updates.dictator.gets") //TODOLANG
            return
        }
        appUpdateChecking = true
        updates.requestCheck()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            self?.appUpdateChecking = false
        }
    }

    func setAppAutoInstall(_ enabled: Bool) {
        harness?.updates?.autoInstall = enabled
        refreshAppUpdate()
        if enabled {
            appUpdateTick()
        }
    }

    func appUpdateTick() {
        refreshAppUpdate()
        guard let updates = harness?.updates else {
            return
        }
        if !telegramConnected {
            appUpdateAskedTelegram = false
        } else if !appUpdateAskedTelegram {
            appUpdateAskedTelegram = true
            updates.requestCheck()
        } else if updates.recheckIfStalled() {
            updates.requestCheck()
        }
        guard appAutoInstall, appUpdateReady != nil, let harness, !harness.isAnswering, !isBusy, agentUpdateStep == nil, !DictationController.shared.isRecording else {
            return
        }
        guard harness.isIdle || Date().timeIntervalSince(updates.stateSince) >= AppUpdates.backgroundTaskWait else {
            return
        }
        installAppUpdate()
    }

    func installAppUpdate() {
        guard let updates = harness?.updates, case let .ready(_, staged) = updates.state else {
            return
        }
        guard let current = updates.installLocation(of: Bundle.main.bundleURL) else {
            updates.installFailed(L10n.tr("harnessController.AppUpdate.macos.runs.dictator.from.a.temporary.copy.so")) //TODOLANG
            return
        }
        guard current.pathExtension == "app", FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            updates.installFailed(L10n.tr("harnessController.AppUpdate.dictator.can.t.replace.itself.in.move.it", L10n.argument(current.deletingLastPathComponent().path))) //TODOLANG
            return
        }
        guard updates.markInstalling() != nil else {
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", AppUpdates.swapScript(pid: ProcessInfo.processInfo.processIdentifier, current: current, staged: staged)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            updates.installFailed(HarnessMessage.diagnostic(error))
            return
        }
        AppDelegate.terminateFromRunLoop()
    }
}

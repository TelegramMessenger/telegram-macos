import AppKit
import HarnessCore
import NeuralActivityUI
import TGUIKit

final class HomePageState {
    var showsSteps = false
    var expanded = true
    var incidentsExpanded = false
    var showAllAddons = false
    var shown: Double = 0
    var shownFor: Date?
    var dismissFor: Date?
    var detected: [String: String] = [:]
    var detects = true
    var ticks = false
    var signingIn = false
    var signInError: String?
    var copiedAISetup: String?

    @MainActor
    func detect(_ controller: HarnessController) {
        let found = AddonProfiles.detected()
        detected = Dictionary(found.map { ($0.profile, $0.app) }, uniquingKeysWith: { first, _ in first })
        let defaults = UserDefaults.standard
        if (defaults.string(forKey: AddonPreferences.profilesKey) ?? "").isEmpty, !defaults.bool(forKey: "addonProfilesSeeded") {
            defaults.set(true, forKey: "addonProfilesSeeded")
            defaults.set(found.map(\.profile).joined(separator: ","), forKey: AddonPreferences.profilesKey)
        }
        controller.refreshIntegrations()
        controller.refreshMCP()
    }
}

enum HomeSettingsPage {
    private static let gray = NSColor(white: 0.62, alpha: 1)
    private static let examples = [L10n.tr("homePage.summarize.my.unread.chats"), L10n.tr("homePage.remind.me.tomorrow.at.9.to.call.anna"), L10n.tr("homePage.find.the.pdf.max.sent.me.last.week")] //TODOLANG

    @MainActor
    static func status(_ controller: HarnessController) -> String {
        if !(controller.paired && controller.hasModelKey && controller.isProvisioned), controller.unavailable == nil {
            if setupFailure(controller) != nil {
                return L10n.tr("homePage.setup.needs.attention") //TODOLANG
            }
            if signedOut(controller) {
                return L10n.tr("homePage.sign.in.to.chatgpt.again") //TODOLANG
            }
            return controller.phase == .provisioning ? L10n.tr("harnessController.getting.ready") : L10n.tr("homePage.not.set.up.yet") //TODOLANG
        }
        if let step = controller.agentUpdateStep {
            return [controller.phaseTitle, step.title].joined(separator: " · ")
        }
        if controller.phase == .provisioning, let setup = controller.setup {
            return [controller.phaseTitle, controller.progress?.formatted(.percent.precision(.fractionLength(0))), SetupTime.left(setup.remaining(at: controller.now))].compactMap { $0 }.joined(separator: " · ")
        }
        return [controller.phaseTitle, controller.detail].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @MainActor
    static func pluginsSummary(_ controller: HarnessController) -> String {
        let count = controller.installedPlugins.count + controller.installedIntegrations.count
        return count == 0 ? L10n.tr("homePage.none.yet") : L10n.tr("home.plugins.installed", count) //TODOLANG
    }

    static func incidentTime(_ incident: HarnessIncident) -> String {
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        let started = incident.date.formatted(format)
        guard let resolved = incident.resolved else {
            return started
        }
        return L10n.tr("home.incident.recovered", L10n.argument(started), L10n.argument(resolved.formatted(date: .omitted, time: .shortened)))
    }

    static func problemSummary(_ problem: TelegramAppProblem) -> String {
        switch problem {
        case .notInstalled: return L10n.tr("homePage.needs.its.telegram.build") //TODOLANG
        case .wrongBuildRunning: return L10n.tr("homePage.wrong.telegram.build") //TODOLANG
        case .refused: return L10n.tr("homePage.not.trusted") //TODOLANG
        }
    }

    static func problemTitle(_ problem: TelegramAppProblem) -> String {
        switch problem {
        case let .notInstalled(others):
            return others.isEmpty ? L10n.tr("homePage.install.telegram.for.dictator") : L10n.tr("homePage.this.telegram.can.t.connect.to.dictator") //TODOLANG
        case .wrongBuildRunning:
            return L10n.tr("homePage.this.telegram.can.t.connect.to.dictator") //TODOLANG
        case .refused:
            return L10n.tr("homePage.dictator.doesn.t.trust.this.telegram") //TODOLANG
        }
    }

    static func problemDetail(_ problem: TelegramAppProblem) -> String {
        switch problem {
        case let .notInstalled(others):
            if others.isEmpty {
                return L10n.tr("homePage.dictator.works.with.its.own.telegram.build.download") //TODOLANG
            }
            let names = Array(Set(others.map(\.title))).sorted().joined(separator: ", ")
            return L10n.tr("homePage.on.this.mac.has.no.dictator.support.install", L10n.argument(names)) //TODOLANG
        case let .wrongBuildRunning(app, harness):
            if let harness {
                return L10n.tr("homePage.is.open.but.only.the.telegram.build.for", L10n.argument(app.title), L10n.argument(harness.url.deletingLastPathComponent().path)) //TODOLANG
            }
            return L10n.tr("homePage.is.open.but.only.the.telegram.build.for.442", L10n.argument(app.title)) //TODOLANG
        case let .refused(app):
            return L10n.tr("homePage.isn.t.signed.by.telegram.or.it.changed", L10n.argument(app.title)) //TODOLANG
        }
    }

    @MainActor
    static func setupDone(_ controller: HarnessController) -> Bool {
        return controller.paired && controller.hasModelKey && controller.isProvisioned
    }

    @MainActor
    static func signedOut(_ controller: HarnessController) -> Bool {
        return controller.signInEnded && !controller.hasModelKey
    }

    @MainActor
    private static func modelStep(_ controller: HarnessController, _ state: HomePageState, _ open: @escaping (Section, String?) -> Void, _ invalidate: @escaping () -> Void) -> SetupStep {
        if controller.hasModelKey {
            state.signInError = nil
            return SetupStep(state: .done, title: L10n.tr("homePage.choose.the.ai.it.thinks.with"), detail: [controller.providerTitle, controller.model].filter { !$0.isEmpty }.joined(separator: " · ")) //TODOLANG
        }
        guard signedOut(controller), let provider = LLMProviders.provider(id: controller.provider), provider.signIn else {
            return SetupStep(state: .todo, title: L10n.tr("homePage.choose.the.ai.it.thinks.with"), detail: L10n.tr("homePage.sign.in.with.chatgpt.or.use.an.api"), accessory: .primary(L10n.tr("homePage.choose"), enabled: true, { open(.model, nil) })) //TODOLANG
        }
        let title = L10n.tr("homePage.sign.in.to.chatgpt.again") //TODOLANG
        if state.signingIn {
            return SetupStep(state: .working, title: title, detail: L10n.tr("homePage.finish.the.sign.in.in.your.browser"), accessory: .spinner) //TODOLANG
        }
        let who = controller.accounts.first { $0.provider.id == provider.id }?.detail.map { " (\($0))" } ?? ""
        let detail = state.signInError ?? L10n.tr("homePage.this.mac.is.no.longer.signed.in.to", L10n.argument(who)) //TODOLANG
        return SetupStep(state: .failed, title: title, detail: detail, accessory: .primary(L10n.tr("homePage.sign.in"), enabled: true, { //TODOLANG
            state.signingIn = true
            state.signInError = nil
            invalidate()
            controller.useAccount(provider) { message in
                state.signingIn = false
                state.signInError = message
                controller.refreshAccounts()
                invalidate()
            }
        }))
    }

    @MainActor
    static func finishing(_ controller: HarnessController) -> Bool {
        guard controller.bootsAfterSetup, setupDone(controller), let setup = controller.setup else { return false }
        return !setup.isFinished && !setup.isFailed
    }

    @MainActor
    static func showsReady(_ controller: HarnessController) -> Bool {
        return controller.showsReadyTip && controller.phase == .ready && (controller.setup == nil || controller.setup?.isFinished == true)
    }

    @MainActor
    static func showsRecommendations(_ controller: HarnessController) -> Bool {
        return setupDone(controller) && !showsReady(controller) && !UserDefaults.standard.bool(forKey: AddonPreferences.hiddenKey)
    }

    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: HomePageState, _ open: @escaping (Section, String?) -> Void, _ invalidate: @escaping () -> Void) {
        state.ticks = false
        let finishing = finishing(controller)
        let done = setupDone(controller) && !finishing
        let hinted = done && SettingsMotion.enabled
        hero(&entries, controller, done, finishing, hinted)
        if hinted {
            entries.note("heroHint", L10n.tr("homePage.drag.the.brain.to.get.a.tip")) //TODOLANG
        }
        if let problem = controller.telegramAppProblem {
            let action: SettingsAccessory
            if case let .wrongBuildRunning(app, harness?) = problem {
                action = .primary(L10n.tr("homePage.quit.and.open.the.dictator.build"), enabled: true, { controller.switchToHarnessTelegram(from: app, to: harness) }) //TODOLANG
            } else {
                action = .primary(L10n.tr("homePage.get.telegram.for.dictator"), enabled: true, { controller.getTelegramForTeleharness() }) //TODOLANG
            }
            entries.gap("problemGap", 8)
            entries.block([
                SettingsRowSpec("problem", "\(problem)", icon: ("exclamationmark.triangle.fill", SettingsColors.amber), title: problemTitle(problem), subtitle: problemDetail(problem), titleLines: 0, bold: true),
                SettingsRowSpec("problemAction", "\(problem)", title: "", accessory: action)
            ])
        }
        if controller.lockdown {
            entries.gap("lockdownGap", 8)
            let lines = [L10n.tr("computerPage.turned.on.in.telegram.settings.privacy.and.security")] + LockdownPolicy.localizedDisabledSummary.map { "–  \($0)" } //TODOLANG
            entries.block([SettingsRowSpec("lockdown", 0, icon: ("lock.shield.fill", SettingsColors.violet), title: L10n.tr("computerPage.lockdown.mode.is.on"), subtitle: lines.joined(separator: "\n"), bold: true)]) //TODOLANG
        }
        if !done {
            setup(&entries, controller, state, finishing, open, invalidate)
        } else if showsReady(controller) {
            ready(&entries, controller)
        } else if let setup = controller.setup {
            progress(&entries, controller, setup, state, open, invalidate)
        }
        if !controller.crashReports.isEmpty {
            let count = controller.crashReports.count
            entries.gap("crashGap", 8)
            entries.block([SettingsRowSpec("crash", count, icon: ("exclamationmark.triangle.fill", SettingsColors.amber), title: count == 1 ? L10n.tr("homePage.dictator.quit.unexpectedly") : L10n.tr("homePage.dictator.quit.unexpectedly.times", count), subtitle: L10n.tr("homePage.telegram.offers.to.send.the.report.at.the"), bold: true, accessory: .group([ //TODOLANG
                .button(L10n.tr("homePage.dismiss"), destructive: false, enabled: true, { SettingsDust.arm(); controller.dismissCrashReports() }), //TODOLANG
                .primary(L10n.tr("homePage.open.telegram"), enabled: true, { controller.sendCrashReportsFromTelegram() }) //TODOLANG
            ]))])
        }
        if !controller.incidents.isEmpty {
            incidents(&entries, controller, state, open, invalidate)
        }
        if done {
            stats(&entries, controller, open)
            entries.note("footer", L10n.tr("homePage.the.agent.runs.in.its.own.linux.vm", L10n.argument(controller.internet ? "" : L10n.tr("common.withoutNetwork")))) //TODOLANG
            if controller.installedPlugins.contains(HarnessPlugins.desktopId), let machine = controller.displayMachine {
                let detached = controller.desktopDetached
                entries.gap("desktopGap", 12)
                entries.add("desktopPreview", [ObjectIdentifier(machine) as AnyHashable, detached]) { SettingsDesktopItem($0, id: $1, machine: detached ? nil : machine, open: { DesktopWindowHost.show(from: detached ? nil : $0) }) }
            }
            guard controller.rehearsal == nil else {
                entries.note("rehearsalNote", L10n.tr("homePage.in.the.app.the.settings.block.and.the")) //TODOLANG
                return
            }
            presence(&entries, controller, invalidate)
            if showsRecommendations(controller) {
                recommendations(&entries, controller, state, open, invalidate)
            }
        }
        if controller.rehearsal == nil {
            aiSetup(&entries, state, done, invalidate)
        }
    }

    @MainActor
    private static func presence(_ entries: inout SettingsEntries, _ controller: HarnessController, _ invalidate: @escaping () -> Void) {
        let login = controller.opensAtLogin
        let awake = controller.keepsMacAwake
        let menuBar = AppPresence.menuBarOnly
        let changeLogin: (Bool) -> Void = { value in
            AppPresence.setOpensAtLogin(value, controller)
            invalidate()
        }
        let changeAwake: (Bool) -> Void = { value in
            AppPresence.setKeepsMacAwake(value, controller)
            invalidate()
        }
        let changeMenuBar: (Bool) -> Void = { value in
            AppPresence.setMenuBarOnly(value)
            invalidate()
        }
        entries.caption("presenceCaption", L10n.tr("homePage.settings")) //TODOLANG
        entries.block([
            SettingsRowSpec("openAtLogin", login, icon: ("power", SettingsColors.accent), title: L10n.tr("homePage.open.at.login"), subtitle: L10n.tr("homePage.dictator.starts.when.you.log.in.to.this"), accessory: .toggle(login, enabled: true, changeLogin)), //TODOLANG
            SettingsRowSpec("keepMacAwake", awake, icon: ("sun.max", SettingsColors.accent), title: L10n.tr("homePage.keep.mac.awake"), subtitle: L10n.tr("homePage.prevents.idle.sleep.the.display.can.turn.off"), accessory: .toggle(awake, enabled: true, changeAwake)), //TODOLANG
            SettingsRowSpec("menuBarOnly", menuBar, icon: ("menubar.rectangle", SettingsColors.accent), title: L10n.tr("homePage.keep.in.the.menu.bar.only"), subtitle: L10n.tr("homePage.dictator.leaves.the.dock.and.stays.as.an"), accessory: .toggle(menuBar, enabled: true, changeMenuBar)) //TODOLANG
        ])
    }

    @MainActor
    private static func hero(_ entries: inout SettingsEntries, _ controller: HarnessController, _ done: Bool, _ finishing: Bool, _ noted: Bool) {
        let status = finishing ? L10n.tr("harnessController.starting.the.agent") : status(controller) //TODOLANG
        var accessories: [SettingsAccessory] = []
        if done {
            accessories.append(primary(controller))
        }
        var menu = [
            SettingsMenuAction(title: controller.isProvisioned ? L10n.tr("homePage.rebuild.the.agent.s.computer") : L10n.tr("homePage.set.up.the.agent.s.computer"), enabled: !controller.isBusy && !controller.isRunning, action: { controller.provision(thenStart: true) }), //TODOLANG
            SettingsMenuAction(title: L10n.tr("homePage.reset.agent.memory"), enabled: !controller.isRunning, destructive: true, action: { //TODOLANG
                SettingsAlert.confirm(L10n.tr("homePage.reset.the.agent.s.memory"), L10n.tr("homePage.the.agent.s.disk.and.chat.sessions.are"), ok: L10n.tr("hUDLabView.reset"), destructive: true) { controller.resetAgent() } //TODOLANG
            })
        ]
        if controller.paired {
            menu += [.separator, SettingsMenuAction(title: L10n.tr("homePage.disconnect.from.telegram"), destructive: true, action: { //TODOLANG
                SettingsAlert.confirm(L10n.tr("homePage.disconnect.from.telegram.473"), L10n.tr("homePage.the.agent.stops.answering.in.telegram.until.you"), ok: L10n.tr("homePage.disconnect"), destructive: true) { controller.disconnect() } //TODOLANG
            })]
        }
        accessories.append(.more(menu))
        let busy = controller.isBusy || controller.stopping
        let ready = controller.phase == .ready && !controller.stopping
        let working = ready && controller.working
        let key: [AnyHashable] = [status, controller.isBusy, "\(controller.phase)", done, controller.paired, controller.pairingRequested, controller.isRunning, controller.isProvisioned, controller.canStart, controller.stopping, working, noted]
        let dot = statusColor(controller)
        let accessory = SettingsAccessory.group(accessories)
        entries.add("hero", key, swap: SettingsStage(value: done ? 1 : 0)) { SettingsHeroItem($0, id: $1, status: status, busy: busy, ready: ready, working: working, noted: noted, dot: dot, accessory: accessory) }
    }

    @MainActor
    private static func heroView(_ table: TableView) -> SettingsHeroView? {
        guard let item = table.item(stableId: AnyHashable("hero")) else { return nil }
        return table.viewNecessary(at: item.index) as? SettingsHeroView
    }

    @MainActor
    static func celebrateLink(_ table: TableView) {
        heroView(table)?.link()
    }

    @MainActor
    private static func primary(_ controller: HarnessController) -> SettingsAccessory {
        if !controller.paired {
            if controller.pairingRequested {
                return .group([.spinner, .text(L10n.tr("homePage.accept.in.telegram")), .button(L10n.tr("hUDLabView.cancel"), destructive: false, enabled: true, { controller.cancelPairing() })]) //TODOLANG
            }
            return .primary(L10n.tr("homePage.connect.to.telegram"), enabled: true, { controller.connect() }) //TODOLANG
        }
        if controller.stopping || controller.agentUpdateStep != nil {
            return .group([.spinner, .text(controller.phaseTitle)])
        }
        if controller.canStartBlockedAgent {
            var buttons: [SettingsAccessory] = [.button(L10n.tr("homePage.start.anyway"), destructive: false, enabled: true, { controller.startBlockedAgent() })]
            if let repair = controller.agentRepair {
                buttons.append(.primary(repair.title, enabled: true, { repair.run() }))
            }
            return .group(buttons)
        }
        if controller.isRunning && controller.phase != .provisioning && controller.phase != .installingPlugin {
            return .button(L10n.tr("computerPage.stop"), destructive: false, enabled: true, { controller.stop() }) //TODOLANG
        }
        if !controller.isProvisioned {
            return .primary(L10n.tr("dictationPage.set.up"), enabled: !controller.isBusy, { controller.provision(thenStart: true) }) //TODOLANG
        }
        return .primary(L10n.tr("desktopView.start"), enabled: controller.canStart, { controller.start() }) //TODOLANG
    }

    @MainActor
    static func statusColor(_ controller: HarnessController) -> NSColor {
        if controller.stopping || signedOut(controller) || controller.agentUpdateStep != nil {
            return SettingsTheme.tint(SettingsColors.amber)
        }
        let color = phaseColor(controller.phase)
        return controller.phase == .failed ? color : SettingsTheme.tint(color)
    }

    static func phaseColor(_ phase: HarnessPhase) -> NSColor {
        switch phase {
        case .ready: return SettingsColors.mint
        case .starting, .provisioning, .installingPlugin: return SettingsColors.amber
        case .failed: return SettingsColors.rose
        case .stopped, .notProvisioned: return gray
        }
    }

    private static func percent(_ value: Double) -> String {
        return value.formatted(.percent.precision(.fractionLength(0)))
    }

    @MainActor
    private static func telegramStep(_ controller: HarnessController) -> SetupStep {
        if controller.paired {
            return SetupStep(state: .done, title: L10n.tr("homePage.connect.telegram"), detail: controller.telegramConnected ? L10n.tr("homePage.connected") : L10n.tr("homePage.allowed.waiting.for.telegram.to.open")) //TODOLANG
        }
        if let problem = controller.telegramAppProblem {
            let action: SettingsAccessory
            if case let .wrongBuildRunning(app, harness?) = problem {
                action = .primary(L10n.tr("homePage.switch.telegram"), enabled: true, { controller.switchToHarnessTelegram(from: app, to: harness) }) //TODOLANG
            } else {
                action = .primary(L10n.tr("homePage.get.telegram"), enabled: true, { controller.getTelegramForTeleharness() }) //TODOLANG
            }
            return SetupStep(state: .failed, title: L10n.tr("homePage.connect.telegram"), detail: problemTitle(problem) + ".", accessory: action) //TODOLANG
        }
        if controller.pairingRequested {
            return SetupStep(state: .working, title: L10n.tr("homePage.connect.telegram"), detail: L10n.tr("homePage.telegram.is.asking.you.to.allow.dictator.accept"), accessory: .button(L10n.tr("hUDLabView.cancel"), destructive: false, enabled: true, { controller.cancelPairing() })) //TODOLANG
        }
        let detail = controller.pairingDeclined ? L10n.tr("homePage.the.request.was.declined.in.telegram.connect.to") : L10n.tr("homePage.telegram.will.ask.you.to.allow.dictator") //TODOLANG
        return SetupStep(state: .todo, title: L10n.tr("homePage.connect.telegram"), detail: detail, accessory: .primary(L10n.tr("homePage.connect"), enabled: true, { controller.connect() })) //TODOLANG
    }

    @MainActor
    private static func computerStep(_ controller: HarnessController, _ preparing: Bool, _ shown: Double?) -> SetupStep {
        let title = L10n.tr("homePage.prepare.the.agent.s.computer") //TODOLANG
        if controller.isProvisioned {
            return SetupStep(state: .done, title: title, detail: L10n.tr("dictationOnboardingView.ready")) //TODOLANG
        }
        if preparing {
            return SetupStep(state: .working, title: title, detail: computerDetail(controller, preparing), accessory: .text(percent(shown ?? controller.progress ?? 0)))
        }
        if controller.checkingNetwork {
            return SetupStep(state: .working, title: title, detail: L10n.tr("homePage.checking.the.network.first"), accessory: .spinner) //TODOLANG
        }
        if setupFailure(controller) != nil {
            return SetupStep(state: .failed, title: title, detail: computerDetail(controller, preparing), accessory: .primary(L10n.tr("homePage.try.again"), enabled: !controller.isBusy, { controller.provision(thenStart: true) })) //TODOLANG
        }
        return SetupStep(state: .todo, title: title, detail: computerDetail(controller, preparing), accessory: .primary(controller.setupBlocked == nil ? L10n.tr("desktopView.start") : L10n.tr("harnessController.start.anyway"), enabled: !controller.isBusy, { controller.provision(thenStart: true) })) //TODOLANG
    }

    @MainActor
    static func setupFailure(_ controller: HarnessController) -> String? {
        guard !controller.isProvisioned, controller.phase != .provisioning else { return nil }
        if controller.phase == .failed, !controller.detail.isEmpty {
            return plain(controller.detail)
        }
        if let setup = controller.setup, setup.isFailed {
            return plain(setup.failure ?? L10n.tr("homePage.setup.stopped")) //TODOLANG
        }
        return controller.phase == .failed && controller.setup == nil ? L10n.tr("homePage.setup.couldn.t.start") : nil //TODOLANG
    }

    private static func plain(_ reason: String) -> String {
        let prefix = "provisioning failed: "
        return reason.hasPrefix(prefix) ? String(reason.dropFirst(prefix.count)) : reason
    }

    private static func activity(_ setup: SetupProgress) -> String {
        guard let item = setup.items.first(where: { $0.state == .active }) else { return "" }
        return item.detail.isEmpty ? item.step.title : "\(item.step.title) · \(item.detail)"
    }

    @MainActor
    private static func setup(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: HomePageState, _ finishing: Bool, _ open: @escaping (Section, String?) -> Void, _ invalidate: @escaping () -> Void) {
        let preparing = controller.phase == .provisioning && !finishing
        let returning = signedOut(controller) && controller.paired && controller.isProvisioned
        entries.caption("setupCaption", returning ? L10n.tr("homePage.bring.your.agent.back") : L10n.tr("homePage.set.up.your.agent")) //TODOLANG
        entries.note("setupNote", returning ? L10n.tr("homePage.the.agent.is.paused.until.it.can.reach") : L10n.tr("homePage.dictator.runs.an.ai.agent.that.works.in")) //TODOLANG

        let hasModel = controller.hasModelKey
        let model = modelStep(controller, state, open, invalidate)
        let running = finishing || (preparing && !controller.isProvisioned) ? controller.setup : nil
        let now = controller.now
        let shown = running.map { fraction($0, state, now) }
        var journey = SetupJourney(steps: [telegramStep(controller), model, computerStep(controller, preparing, shown)])
        if let setup = running {
            state.ticks = true
            journey.progress = shown
            journey.activity = finishing ? L10n.tr("homePage.starting.the.agent") : activity(setup) //TODOLANG
            journey.expanded = state.showsSteps
            journey.toggle = {
                state.showsSteps.toggle()
                invalidate()
            }
        }
        entries.add("journey", journey.key) { SettingsJourneyItem($0, id: $1, journey: journey) }
        if let setup = running, state.showsSteps {
            entries.gap("setupStepsGap", 6)
            entries.block(stepRows(setup, now) { item in
                item.step == .start && !hasModel ? L10n.tr("homePage.needs.the.ai.from.step.2") : nil //TODOLANG
            })
        }
        if finishing {
            entries.note("setupHint", L10n.tr("homePage.almost.there.you.can.close.this.window.the")) //TODOLANG
        } else if preparing {
            entries.note("setupHint", controller.paired && hasModel ? L10n.tr("homePage.the.agent.starts.on.its.own.when.its") : L10n.tr("homePage.do.steps.1.and.2.while.the.computer")) //TODOLANG
        }
    }

    @MainActor
    private static func computerDetail(_ controller: HarnessController, _ preparing: Bool) -> String {
        if controller.isProvisioned {
            return L10n.tr("dictationOnboardingView.ready") //TODOLANG
        }
        if let reason = setupFailure(controller) {
            let retries = controller.setup?.isFailed == true && controller.retriesSetupOnItsOwn
            return reason.prefix(1).uppercased() + reason.dropFirst() + (retries ? L10n.tr("homePage.dictator.tries.again.on.its.own.in.a") : "") //TODOLANG
        }
        if preparing, let setup = controller.setup {
            return L10n.tr("homePage.getting.ready.in.the.background", L10n.argument(SetupTime.left(setup.remaining(at: controller.now)))) //TODOLANG
        }
        if let blocked = controller.setupBlocked {
            return blocked
        }
        return L10n.tr("homePage.a.private.linux.computer.just.for.the.agent", L10n.argument(SetupProgress.typicalMinutes)) //TODOLANG
    }

    private static func fraction(_ setup: SetupProgress, _ state: HomePageState, _ now: Date) -> Double {
        if setup.isFinished {
            return 1
        }
        if state.shownFor != setup.startedAt {
            state.shownFor = setup.startedAt
            state.shown = 0
        }
        state.shown = max(state.shown, setup.fraction(at: now))
        return state.shown
    }

    private static func stepRows(_ setup: SetupProgress, _ now: Date, note: (SetupProgress.Item) -> String?) -> [SettingsRowSpec] {
        return setup.items.map { item in
            let detail = note(item) ?? (item.detail.isEmpty ? nil : item.detail)
            let timed = item.state == .active || item.state == .done || item.state == .failed
            let duration = timed ? item.duration(at: now).map(SetupTime.clock) : nil
            let icon: (String, NSColor)
            switch item.state {
            case .done: icon = ("checkmark", SettingsColors.mint)
            case .active: icon = (item.step.symbol, SettingsColors.accent)
            case .failed: icon = ("exclamationmark", SettingsColors.amber)
            case .skipped: icon = ("minus", gray)
            case .pending: icon = (item.step.symbol, gray)
            }
            let running = item.state == .active
            let fraction = running ? item.fraction.flatMap { $0 > 0 ? min($0, 1) : nil } : nil
            let stage: SettingsRowStage = running ? .running : item.state == .pending ? .waiting : .finished
            var spec = SettingsRowSpec("setupStep.\(item.step.rawValue)", ["\(item.state)", detail, duration, fraction.map { Int($0 * 100) }] as [AnyHashable?], icon: icon, title: item.step.title, subtitle: detail, titleLines: 1, accessory: running ? .pace(duration ?? "", fraction, true) : duration.map { .pace($0, nil, false) } ?? .none)
            spec.stage = stage
            return spec
        }
    }

    static let readyRows: [AnyHashable] = ["ready"] + examples.indices.map { "example.\($0)" as AnyHashable } + ["readyActions"]

    @MainActor
    static func celebrateReady(_ table: TableView) {
        guard let hero = heroView(table) else { return }
        hero.rejoice()
        let colors = SettingsTheme.monochrome ? [presentation.colors.text, presentation.colors.grayText] : [SettingsColors.mint, SettingsColors.accent, SettingsColors.violet]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            SettingsCardEffect.sweep(table, rows: readyRows, colors: colors)
        }
    }

    @MainActor
    private static func ready(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        if controller.setup?.isFinished == true {
            DispatchQueue.main.async { [weak controller] in
                guard let controller, controller.setup?.isFinished == true else { return }
                controller.dismissSetup()
            }
        }
        entries.gap("readyGap", 8)
        var rows = [SettingsRowSpec("ready", 0, icon: ("sparkles", SettingsColors.mint), title: L10n.tr("homePage.your.agent.is.ready"), subtitle: L10n.tr("homePage.open.telegram.and.pick.ai.assistant.at.the"), bold: true)] //TODOLANG
        rows += examples.enumerated().map { index, example in
            SettingsRowSpec("example.\(index)", example, icon: ("text.bubble", SettingsColors.accent), title: "“\(example)”")
        }
        rows.append(SettingsRowSpec("readyActions", 0, title: "", accessory: .group([
            .button(L10n.tr("homePage.got.it"), destructive: false, enabled: true, { controller.dismissReadyTip(openTelegram: false) }), //TODOLANG
            .featured(L10n.tr("homePage.open.telegram"), enabled: true, { controller.dismissReadyTip(openTelegram: true) }) //TODOLANG
        ])))
        entries.block(rows)
    }

    @MainActor
    private static func progress(_ entries: inout SettingsEntries, _ controller: HarnessController, _ setup: SetupProgress, _ state: HomePageState, _ open: @escaping (Section, String?) -> Void, _ invalidate: @escaping () -> Void) {
        let now = controller.now
        let running = !setup.isFinished && !setup.isFailed
        state.ticks = running
        if setup.isFinished, state.dismissFor != setup.startedAt {
            state.dismissFor = setup.startedAt
            let started = setup.startedAt
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak controller] in
                guard let controller, controller.setup?.startedAt == started, controller.setup?.isFinished == true else { return }
                controller.dismissSetup()
            }
        }
        let tint = setup.isFailed ? SettingsColors.rose : setup.isFinished ? SettingsColors.mint : SettingsColors.accent
        let symbol = setup.isFailed ? "exclamationmark.triangle.fill" : setup.isFinished ? "checkmark" : "shippingbox.fill"
        let title = setup.isFailed ? L10n.tr("homePage.setup.stopped") : setup.isFinished ? L10n.tr("homePage.the.agent.is.ready") : L10n.tr("homePage.setting.up.the.agent.s.computer") //TODOLANG
        let waitsForModel = setup[.start].state == .active && !controller.hasModelKey && controller.phase != .installingPlugin && controller.phase != .starting
        let elapsed = SetupTime.clock(now.timeIntervalSince(setup.startedAt))
        let subtitle: String
        if setup.isFinished, let finished = setup.finishedAt {
            subtitle = L10n.tr("homePage.done.in", L10n.argument(SetupTime.clock(finished.timeIntervalSince(setup.startedAt)))) //TODOLANG
        } else if setup.isFailed {
            subtitle = "\(elapsed) · \(setup.failure ?? "")"
        } else if waitsForModel {
            subtitle = L10n.tr("homePage.elapsed.starts.as.soon.as.you.choose.a", L10n.argument(elapsed)) //TODOLANG
        } else {
            subtitle = L10n.tr("homePage.elapsed", L10n.argument(elapsed), L10n.argument(SetupTime.left(setup.remaining(at: now)))) //TODOLANG
        }
        let shown = fraction(setup, state, now)
        entries.gap("progressGap", 8)
        var rows = [
            SettingsRowSpec("progressHeader", [subtitle, Int(shown * 100), running] as [AnyHashable], icon: (symbol, tint), title: title, subtitle: subtitle, bold: true, accessory: running ? .text(percent(shown)) : .none, disclosure: state.expanded, action: {
                state.expanded.toggle()
                invalidate()
            }),
            SettingsRowSpec("progressBar", [Int(shown * 1000), tint.hexString] as [AnyHashable], title: "", accessory: .progress(shown, tint))
        ]
        if state.expanded {
            rows += stepRows(setup, now) { item in
                guard item.step == .start else { return nil }
                if waitsForModel {
                    return L10n.tr("homePage.waits.for.a.model") //TODOLANG
                }
                return item.state == .pending && !controller.hasModelKey ? L10n.tr("homePage.needs.a.model") : nil //TODOLANG
            }
        }
        if setup.isFailed {
            rows.append(SettingsRowSpec("progressActions", controller.isBusy, title: "", accessory: .group([
                .button(L10n.tr("homePage.dismiss"), destructive: false, enabled: true, { SettingsDust.arm(); controller.dismissSetup() }), //TODOLANG
                .button(L10n.tr("computerPage.activity"), destructive: false, enabled: true, { open(.activity, nil) }), //TODOLANG
                .primary(L10n.tr("homePage.try.again"), enabled: !controller.isBusy, { controller.retrySetup() }) //TODOLANG
            ])))
        }
        entries.block(rows)
        if running {
            entries.note("progressHint", controller.paired && controller.hasModelKey ? L10n.tr("homePage.runs.in.the.background.you.can.close.this") : L10n.tr("homePage.runs.in.the.background.connect.telegram.and.choose")) //TODOLANG
        }
    }

    @MainActor
    private static func incidents(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: HomePageState, _ open: @escaping (Section, String?) -> Void, _ invalidate: @escaping () -> Void) {
        let unresolved = controller.incidents.contains { $0.resolved == nil }
        var accessories: [SettingsAccessory] = [
            .button(L10n.tr("computerPage.activity"), destructive: false, enabled: true, { open(.activity, nil) }), //TODOLANG
            .button(L10n.tr("homePage.dismiss"), destructive: false, enabled: true, { SettingsDust.arm(); controller.dismissIncident(nil) }) //TODOLANG
        ]
        if unresolved, controller.canStartBlockedAgent {
            accessories.append(.button(L10n.tr("homePage.start.anyway"), destructive: false, enabled: true, { controller.startBlockedAgent() }))
        }
        if unresolved, let repair = controller.agentRepair {
            accessories.append(.primary(repair.title, enabled: true, { repair.run() }))
        }
        let count = controller.incidents.count
        let toggle: (() -> Void)? = unresolved ? nil : {
            state.incidentsExpanded.toggle()
            invalidate()
        }
        var rows = [SettingsRowSpec("incidents", [unresolved, count, state.incidentsExpanded] as [AnyHashable], icon: unresolved ? ("exclamationmark.triangle.fill", SettingsColors.amber) : ("checkmark.shield.fill", SettingsColors.mint), title: unresolved ? L10n.tr("homePage.needs.attention") : (count == 1 ? L10n.tr("homePage.recovered.from.a.problem") : L10n.tr("homePage.recovered.from.problems", count)), subtitle: unresolved ? L10n.tr("homePage.something.went.wrong.with.the.agent") : L10n.tr("homePage.dictator.fixed.it.on.its.own"), bold: true, accessory: .group(accessories), disclosure: unresolved ? nil : state.incidentsExpanded, action: toggle)] //TODOLANG
        if unresolved || state.incidentsExpanded {
            rows += controller.incidents.prefix(5).map { incident in
                let title = incident.count > 1 ? "\(incident.title) ×\(incident.count)" : incident.title
                let detail = [incident.detail, incidentTime(incident)].filter { !$0.isEmpty }.joined(separator: "\n")
                return SettingsRowSpec("incident.\(incident.id)", [title, detail] as [AnyHashable], icon: incident.resolved == nil ? ("exclamationmark", SettingsColors.rose) : ("checkmark", SettingsColors.mint), title: title, subtitle: detail, accessory: .button(L10n.tr("homePage.dismiss"), destructive: false, enabled: true, { SettingsDust.arm(); controller.dismissIncident(incident.id) })) //TODOLANG
            }
        }
        entries.gap("incidentsGap", 8)
        entries.block(rows)
    }

    @MainActor
    private static func stats(_ entries: inout SettingsEntries, _ controller: HarnessController, _ open: @escaping (Section, String?) -> Void) {
        let telegram = controller.telegramConnected ? L10n.tr("homePage.connected") : controller.telegramAppProblem.map(problemSummary) ?? (controller.paired ? L10n.tr("homePage.waiting.for.the.app") : L10n.tr("homePage.not.connected")) //TODOLANG
        let requests = controller.dailyLimit > 0 ? L10n.tr("homePage.of", L10n.argument(controller.requestsToday), L10n.argument(controller.dailyLimit)) : "\(controller.requestsToday)"
        let memories = controller.memories.isEmpty ? L10n.tr("homePage.nothing.yet") : "\(controller.memories.count) \(controller.memories.count == 1 ? "memory" : "memories")" //TODOLANG
        let secrets = controller.secretRequests.isEmpty ? (controller.secretNames.isEmpty ? L10n.tr("homePage.none") : L10n.tr("homePage.saved", controller.secretNames.count)) : L10n.tr("homePage.requested", controller.secretRequests.count) //TODOLANG
        let tiles: [(String, (String, NSColor), String, String, Section, String?)] = [
            ("statTelegram", ("paperplane.fill", Section.telegram.nsColor), "Telegram", telegram, .telegram, "telegram.access"), //TODOLANG
            ("statModel", ("cpu.fill", SettingsColors.mint), controller.hasModelKey ? controller.providerTitle : L10n.tr("homePage.model"), controller.hasModelKey ? controller.model : L10n.tr("homePage.not.chosen.yet"), .model, "model.model"), //TODOLANG
            ("statRequests", ("gauge.with.dots.needle.67percent", SettingsColors.amber), L10n.tr("homePage.requests.today"), requests, .model, "model.dailyLimit"), //TODOLANG
            ("statPlugins", ("puzzlepiece.extension.fill", SettingsColors.violet), L10n.tr("homePage.plugins"), pluginsSummary(controller), .plugins, nil), //TODOLANG
            ("statMemory", ("brain.head.profile.fill", Section.memory.nsColor), L10n.tr("computerPage.memory"), memories, .memory, "memory.list"), //TODOLANG
            ("statSecrets", ("key.fill", SettingsColors.amber), L10n.tr("homePage.secrets"), secrets, .secrets, controller.secretRequests.isEmpty ? "secrets.add" : "secrets.requests") //TODOLANG
        ]
        entries.caption("statsCaption", L10n.tr("dictationOnboardingView.status")) //TODOLANG
        entries.block(tiles.map { id, icon, title, value, section, focus in
            if id == "statRequests", controller.dailyLimit > 0 {
                let fraction = min(1, Double(controller.requestsToday) / Double(controller.dailyLimit))
                return SettingsRowSpec(id, value, icon: icon, title: title, subtitle: value, titleLines: 1, accessory: .group([.meter(fraction, SettingsColors.amber), .chevron]), action: { open(section, focus) })
            }
            return SettingsRowSpec(id, value, icon: icon, title: title, titleLines: 1, accessory: .group([.text(value), .chevron]), action: { open(section, focus) })
        })
    }

    @MainActor
    private static func recommendations(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: HomePageState, _ open: @escaping (Section, String?) -> Void, _ invalidate: @escaping () -> Void) {
        if state.detects {
            state.detects = false
            DispatchQueue.main.async {
                state.detect(controller)
                invalidate()
            }
        }
        let defaults = UserDefaults.standard
        let stored = defaults.string(forKey: AddonPreferences.profilesKey) ?? ""
        let selected = AddonPreferences.decode(stored)
        let openPlugins = {
            controller.pluginsTab = "forYou"
            open(.plugins, nil)
        }
        let subtitle: String
        let found = selected.compactMap { state.detected[$0] }
        if selected.isEmpty {
            subtitle = L10n.tr("homePage.what.do.you.do.pick.one.or.more") //TODOLANG
        } else if !found.isEmpty, stored == selected.joined(separator: ",") {
            subtitle = L10n.tr("homePage.picked.for.your.work.found.on.this.mac", L10n.argument(ListFormatter.localizedString(byJoining: found))) //TODOLANG
        } else {
            subtitle = L10n.tr("homePage.picked.for.your.work.change.it.anytime") //TODOLANG
        }
        let chips = profileChips(selected, detected: state.detected) {
            SettingsSections.set("home.recommended", true)
            invalidate()
        }
        var rows = [
            SettingsRowSpec("recommended", subtitle, icon: ("sparkles", SettingsColors.violet), title: L10n.tr("homePage.recommended.for.you"), subtitle: subtitle, bold: true, accessory: .more([ //TODOLANG
                SettingsMenuAction(title: L10n.tr("homePage.see.all.in.plugins"), action: openPlugins), //TODOLANG
                SettingsMenuAction(title: L10n.tr("homePage.hide.recommendations"), action: { //TODOLANG
                    defaults.set(true, forKey: AddonPreferences.hiddenKey)
                    invalidate()
                })
            ])),
            SettingsRowSpec("profiles", [selected, state.detected] as [AnyHashable], title: "", accessory: .chips(chips))
        ]
        var summary: String?
        if !selected.isEmpty {
            let pending = AddonProfiles.picks(for: selected).compactMap(controller.addonItem).filter { !controller.isAddonInstalled($0) }
            let work = ListFormatter.localizedString(byJoining: AddonProfiles.all.filter { selected.contains($0.id) }.map(\.title))
            summary = pending.isEmpty ? L10n.tr("homePage.everything.for.is.set.up", L10n.argument(work)) : L10n.tr("home.plugins.forWork", pending.count, work) //TODOLANG
            if pending.isEmpty {
                rows.append(SettingsRowSpec("allSet", selected.count, icon: ("checkmark.seal.fill", SettingsColors.mint), title: L10n.tr("homePage.everything.for.is.set.up.543", L10n.argument(selected.count == 1 ? L10n.tr("common.work.singular") : L10n.tr("common.work.plural"))))) //TODOLANG
            } else {
                let visible = state.showAllAddons ? pending : Array(pending.prefix(4))
                rows += visible.map { addonRow(controller, $0, id: "addon.\($0.id)", openPlugins) }
                let ready = pending.filter { !controller.addonNeedsSetup($0) && controller.addonBlocked($0) == nil && !controller.isAddonBusy($0) }
                var accessories: [SettingsAccessory] = []
                if pending.count > 4 {
                    accessories.append(.button(state.showAllAddons ? L10n.tr("homePage.show.less") : L10n.tr("homePage.show.more", pending.count - 4), destructive: false, enabled: true, { //TODOLANG
                        state.showAllAddons.toggle()
                        invalidate()
                    }))
                }
                if ready.count > 1 {
                    accessories.append(.primary(L10n.tr("homePage.install.all", L10n.argument(ready.count)), enabled: true, { ready.forEach(controller.installAddon) })) //TODOLANG
                }
                if !accessories.isEmpty {
                    rows.append(SettingsRowSpec("addonActions", [pending.count, ready.count, state.showAllAddons] as [AnyHashable], title: "", accessory: .group(accessories)))
                }
            }
        }
        entries.gap("recommendedGap", 12)
        entries.section("home.recommended", rows, summary: summary, opensByDefault: selected.isEmpty && defaults.bool(forKey: "addonProfilesSeeded"), invalidate)
    }

    static func profileChips(_ selected: [String], detected: [String: String], _ invalidate: @escaping () -> Void) -> [SettingsChip] {
        return AddonProfiles.all.map { profile in
            SettingsChip(title: profile.title, symbol: profile.symbol, on: selected.contains(profile.id), help: detected[profile.id].map { L10n.tr("homePage.found.on.this.mac", L10n.argument(profile.summary), L10n.argument($0)) } ?? profile.summary) { //TODOLANG
                var value = selected
                if let index = value.firstIndex(of: profile.id) {
                    value.remove(at: index)
                } else {
                    value.append(profile.id)
                }
                UserDefaults.standard.set(value.joined(separator: ","), forKey: AddonPreferences.profilesKey)
                invalidate()
            }
        }
    }

    @MainActor
    static func addonRow(_ controller: HarnessController, _ item: AddonItem, id: String, _ openSetup: @escaping () -> Void) -> SettingsRowSpec {
        let style = item.style
        let installed = controller.isAddonInstalled(item)
        let busy = controller.isAddonBusy(item)
        let needsSetup = controller.addonNeedsSetup(item)
        let blocked = controller.addonBlocked(item)
        var isApp = false
        var error: String?
        if case let .app(server) = item {
            isApp = true
            error = controller.mcpErrors[server.id]
        }
        let accessory: SettingsAccessory
        if installed {
            accessory = .mark("checkmark.circle.fill", SettingsColors.mint)
        } else if busy {
            accessory = .spinner
        } else if needsSetup {
            accessory = .button(L10n.tr("homePage.set.up"), destructive: false, enabled: true, openSetup) //TODOLANG
        } else {
            accessory = .button(isApp ? L10n.tr("homePage.connect") : L10n.tr("computerPage.install"), destructive: false, enabled: blocked == nil, { controller.installAddon(item) }) //TODOLANG
        }
        let subtitle = error ?? "\(item.place.title) · \(item.summary)"
        return SettingsRowSpec(id, [installed, busy, needsSetup, blocked, subtitle] as [AnyHashable?], image: SettingsTheme.brand(item.id, style.symbol, style.color), title: item.name, subtitle: subtitle, titleLines: 1, accessory: accessory)
    }
}

final class SettingsHeroItem: TableRowItem {
    static let iconSide: CGFloat = 76
    static let top: CGFloat = 14
    static let stage: CGFloat = 124
    static let pill: CGFloat = 24
    static let lead: CGFloat = 26
    static let trail: CGFloat = 11
    let title: TextViewLayout
    let statusText: String
    let status: TextViewLayout
    let busy: Bool
    let ready: Bool
    let working: Bool
    let dot: NSColor
    let accessory: SettingsAccessory
    let noted: Bool
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, status: String, busy: Bool, ready: Bool = false, working: Bool = false, noted: Bool = false, dot: NSColor, accessory: SettingsAccessory) {
        self.id = id
        self.noted = noted
        self.busy = busy
        self.ready = ready
        self.working = working
        self.dot = dot
        self.accessory = accessory
        self.statusText = status
        self.status = TextViewLayout(L10n.directionalText(.initialize(string: status, color: presentation.colors.text.withAlphaComponent(0.82), font: .medium(12))), maximumNumberOfLines: 1, truncationType: .end, alignment: SettingsTheme.textAlignment)
        self.title = TextViewLayout(L10n.directionalText(.initialize(string: "Dictator", color: presentation.colors.text, font: .bold(24))), maximumNumberOfLines: 1, alignment: SettingsTheme.textAlignment) //TODOLANG
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    var textLeft: CGFloat {
        return SettingsTheme.inset(width) + 118
    }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let available = width - textLeft - SettingsTheme.inset(width) - 16 - accessory.width - SettingsTheme.spacing
        title.measure(width: max(60, available))
        status.measure(width: max(60, available - SettingsHeroItem.lead - SettingsHeroItem.trail))
        return result
    }

    override var height: CGFloat { SettingsHeroItem.top + SettingsHeroItem.stage + (noted ? 0 : 6) }

    override func viewClass() -> AnyClass { SettingsHeroView.self }
}

private final class SettingsHeroOverlay: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

final class SettingsHeroView: TableRowView {
    private static let mindSide: CGFloat = 116
    private let stage = View()
    private let overlay = SettingsHeroOverlay(frame: .zero)
    private let icon = CALayer()
    private let title = TextView()
    private let pill = View()
    private let dot = CALayer()
    private let status = SettingsStreamText(frame: .zero)
    private let spinner = SettingsSpinnerView(side: 12)
    private let slot = SettingsAccessorySlot(glass: true)
    private var ready = false
    private var working = false
    private var busy = false
    private var pillWidth: CGFloat = 0
    private var mind: ChatNeuralActivityView?
    private var mindLevel: Float = 1
    private var playing = false
    private var opened: [(view: NSView, clips: Bool, masks: Bool)] = []
    private var occlusion: NSObjectProtocol?
    private(set) lazy var gag = SettingsNameGag(host: self, title: title, sparks: overlay)

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        stage.layer?.cornerRadius = 18
        stage.layer?.cornerCurve = .continuous
        stage.layer?.masksToBounds = true
        stage.layer?.borderWidth = 1
        addSubview(stage)
        overlay.layer?.addSublayer(icon)
        title.userInteractionEnabled = false
        addSubview(title)
        pill.layer?.cornerRadius = SettingsHeroItem.pill / 2
        pill.layer?.masksToBounds = true
        pill.layer?.addSublayer(dot)
        pill.addSubview(status)
        spinner.layer?.opacity = 0
        spinner.running = false
        pill.addSubview(spinner)
        addSubview(pill)
        addSubview(overlay)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { presentation.colors.listBackground }

    private var moves: Bool {
        return window != nil && SettingsMotion.enabled
    }

    private var visible: Bool {
        return window?.occlusionState.contains(.visible) == true
    }

    private var middle: CGPoint {
        return CGPoint(x: stage.frame.minX + 62, y: stage.frame.midY)
    }

    private var mindFrame: NSRect {
        let side = SettingsHeroView.mindSide
        return NSMakeRect(middle.x - side / 2, middle.y - side / 2, side, side)
    }

    private func seat() {
        guard let mind else { return }
        let home = mindFrame
        if playing, let host = window?.contentView {
            let area = convert(host.bounds, from: host)
            mind.stretch(to: area, cloudCenter: NSPoint(x: home.midX - area.minX, y: home.midY - area.minY))
        } else {
            mind.stretch(to: home, cloudCenter: nil)
        }
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        let reuse = self.item?.stableId == item.stableId
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsHeroItem else { return }
        let animated = animated && reuse && window != nil
        let ink = presentation.colors.text
        let dark = presentation.colors.isDark
        let motion = animated && SettingsMotion.enabled
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icon.contents = SettingsTheme.appIcon
        stage.layer?.backgroundColor = presentation.colors.background.cgColor
        stage.layer?.borderColor = ink.withAlphaComponent(dark ? 0.08 : 0.06).cgColor
        pill.layer?.backgroundColor = ink.withAlphaComponent(dark ? 0.09 : 0.06).cgColor
        CATransaction.commit()
        mark(item, animated: motion)
        title.update(item.title)
        gag.refresh()
        status.update(item.status, animated: motion)
        slot.update(item.accessory, in: self, reuse: reuse, animated: animated)
        setAccessibilityLabel(L10n.tr("homePage.accessibility.status", item.statusText)) //TODOLANG
        needsLayout = true
        layoutSubtreeIfNeeded()
        resize(animated: motion)
        think(item, animated: motion)
        if motion, reuse, item.ready, !ready {
            ignite(item.dot)
            spark()
        } else if motion, reuse, item.working, !working {
            mind?.excite()
        }
        ready = item.ready
        working = item.working
        busy = item.busy
    }

    private func mark(_ item: SettingsHeroItem, animated: Bool) {
        let color = item.dot.cgColor
        let shown: Float = item.busy ? 0 : 1
        if animated {
            let tint = CABasicAnimation(keyPath: "backgroundColor")
            tint.fromValue = dot.presentation()?.backgroundColor ?? dot.backgroundColor
            tint.toValue = color
            tint.duration = 0.3
            dot.add(tint, forKey: "tint")
            if item.busy != busy {
                for (layer, value) in [(dot, shown), (spinner.layer, 1 - shown)] {
                    guard let layer else { continue }
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
                    fade.toValue = value
                    fade.duration = 0.22
                    layer.add(fade, forKey: "swap")
                }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.backgroundColor = color
        dot.opacity = shown
        spinner.layer?.opacity = 1 - shown
        CATransaction.commit()
        if item.busy {
            spinner.tint()
            spinner.running = true
        } else if animated, busy {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, !self.busy else { return }
                self.spinner.running = false
            }
        } else {
            spinner.running = false
        }
    }

    private func think(_ item: SettingsHeroItem, animated: Bool) {
        let show = SettingsMotion.enabled && window != nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icon.opacity = SettingsMotion.enabled ? 0 : 1
        CATransaction.commit()
        guard show else {
            mind?.removeFromSuperview()
            mind = nil
            play(false)
            return
        }
        let fresh = mind == nil
        let view = mind ?? ChatNeuralActivityView(frame: mindFrame)
        view.color = SettingsTheme.monochrome ? presentation.colors.text : presentation.colors.accent
        view.isQuiet = !(item.working || item.busy)
        view.isHidden = !visible
        if fresh {
            view.cloudSide = SettingsHeroView.mindSide
            view.isInteractive = true
            view.interactionChanged = { [weak self] active in
                self?.play(active)
            }
            view.burst = { [weak self] in
                self?.gag.bang()
                self?.tip()
            }
            addSubview(view, positioned: .below, relativeTo: overlay)
            mind = view
        }
        mindLevel = item.ready ? 1 : item.busy ? 0.72 : 0.42
        let level: Float = playing ? 1 : mindLevel
        guard let layer = view.layer, layer.opacity != level || fresh else { return }
        if animated, !fresh {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = level
            fade.duration = 0.5
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "level")
        }
        layer.opacity = level
    }

    private func tip() {
        guard let mind, let window, window.occlusionState.contains(.visible), let host = window.contentView else { return }
        let point = host.convert(mind.reached ?? mind.convert(NSPoint(x: mind.bounds.midX, y: mind.bounds.midY), to: nil), from: nil)
        let start = NSPoint(x: min(max(point.x, 0), host.bounds.width), y: min(max(point.y, 0), host.bounds.height))
        let next = SettingsTips.next()
        SettingsTipCard.show(next.tip, number: next.number, total: SettingsTips.all.count, in: host, from: start)
    }

    private func play(_ active: Bool) {
        guard playing != active else { return }
        playing = active
        if active {
            gag.begin { [weak self] in self?.mind?.reached }
        } else {
            gag.end()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        seat()
        mind?.layer?.zPosition = active ? 1 : 0
        if active {
            var node: NSView? = self
            while let view = node, view !== window?.contentView {
                opened.append((view, view.clipsToBounds, view.layer?.masksToBounds ?? false))
                view.clipsToBounds = false
                view.layer?.masksToBounds = false
                node = view.superview
            }
        } else {
            for entry in opened {
                entry.view.clipsToBounds = entry.clips
                entry.view.layer?.masksToBounds = entry.masks
            }
            opened = []
        }
        self.layer?.zPosition = active ? 1 : 0
        CATransaction.commit()
        guard let layer = mind?.layer else { return }
        let level: Float = active ? 1 : mindLevel
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = level
        fade.duration = active ? 0.18 : 0.6
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "level")
        layer.opacity = level
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            play(false)
            gag.stop()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusion {
            NotificationCenter.default.removeObserver(occlusion)
            self.occlusion = nil
        }
        if let window {
            occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.mind?.isHidden = !self.visible
                }
            }
        }
        guard let item = item as? SettingsHeroItem else { return }
        think(item, animated: false)
    }

    deinit {
        if let occlusion {
            NotificationCenter.default.removeObserver(occlusion)
        }
    }

    private func resize(animated: Bool) {
        guard let item = item as? SettingsHeroItem else { return }
        let width = SettingsHeroItem.lead + item.status.layoutSize.width + SettingsHeroItem.trail
        let previous = pillWidth
        pillWidth = width
        guard animated, previous > 0, abs(previous - width) > 0.5, let layer = pill.layer else { return }
        let spring = CASpringAnimation(keyPath: "bounds.size.width")
        spring.fromValue = previous
        spring.toValue = width
        spring.mass = 1
        spring.stiffness = 300
        spring.damping = 26
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "width")
    }

    private func ignite(_ color: NSColor) {
        guard let host = overlay.layer else { return }
        dot.settingsPop(from: 0.3, stiffness: 420, damping: 13)
        SettingsRipple.emit(in: host, at: CGPoint(x: pill.frame.minX + dot.frame.midX, y: pill.frame.minY + dot.frame.midY), color: color, from: 4, to: 18)
    }

    private func spark() {
        guard moves else { return }
        mind?.excite()
        mind?.layer?.settingsPop(from: 1.12, stiffness: 260, damping: 14)
    }

    func rejoice() {
        guard moves, visible, let host = overlay.layer else { return }
        let color = SettingsTheme.monochrome ? presentation.colors.text : presentation.colors.accent
        spark()
        mind?.layer?.settingsPop(from: 1.3, stiffness: 200, damping: 11)
        SettingsRipple.emit(in: host, at: middle, color: color, from: 24, to: 86, count: 3, duration: 1.1)
        SettingsRipple.burst(in: host, at: middle, color: color, count: 26, reach: 84)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.mind?.excite()
        }
    }

    func link() {
        guard moves, let host = overlay.layer, visible else { return }
        let color = SettingsTheme.tint(Section.telegram.nsColor)
        let end = middle
        let start = CGPoint(x: end.x + 300, y: stage.frame.minY + 18)
        let route = CGMutablePath()
        route.move(to: start)
        route.addCurve(to: end, control1: CGPoint(x: end.x + 138, y: stage.frame.minY + 6), control2: CGPoint(x: end.x + 22, y: stage.frame.minY + 2))
        let mark = CALayer()
        mark.contents = SettingsTheme.icon("paperplane.fill", Section.telegram.nsColor)
        mark.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
        mark.position = end
        mark.opacity = 0
        mark.zPosition = 5
        let comet = CALayer()
        comet.position = end
        comet.opacity = 0
        comet.zPosition = 4
        let tail = CAGradientLayer()
        tail.colors = [color.withAlphaComponent(0).cgColor, color.withAlphaComponent(0.9).cgColor]
        tail.startPoint = CGPoint(x: 0, y: 0.5)
        tail.endPoint = CGPoint(x: 1, y: 0.5)
        tail.anchorPoint = CGPoint(x: 1, y: 0.5)
        tail.bounds = CGRect(x: 0, y: 0, width: 74, height: 3)
        tail.position = CGPoint(x: -8, y: 0)
        tail.cornerRadius = 1.5
        tail.shadowColor = color.cgColor
        tail.shadowOpacity = 0.8
        tail.shadowRadius = 4
        tail.shadowOffset = .zero
        comet.addSublayer(tail)
        host.addSublayer(comet)
        host.addSublayer(mark)
        let flight = 0.55
        let curve = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.75, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            comet.removeFromSuperlayer()
            mark.removeFromSuperlayer()
            guard let self, let host = self.overlay.layer else { return }
            self.spark()
            SettingsRipple.burst(in: host, at: end, color: color, count: 14, reach: 46)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, let item = self.item as? SettingsHeroItem else { return }
                self.ignite(item.dot)
            }
        }
        for (layer, turns) in [(mark, false), (comet, true)] {
            let fly = CAKeyframeAnimation(keyPath: "position")
            fly.path = route
            fly.calculationMode = .paced
            fly.rotationMode = turns ? .rotateAuto : nil
            fly.duration = flight
            fly.timingFunction = curve
            let appear = CAKeyframeAnimation(keyPath: "opacity")
            appear.values = [0, 1, 1, 0]
            appear.keyTimes = [0, 0.18, 0.88, 1]
            appear.duration = flight
            layer.add(fly, forKey: "fly")
            layer.add(appear, forKey: "appear")
        }
        let size = CAKeyframeAnimation(keyPath: "transform.scale")
        size.values = [0.6, 1, 1, 0.3]
        size.keyTimes = [0, 0.2, 0.78, 1]
        size.duration = flight
        mark.add(size, forKey: "size")
        let stretch = CAKeyframeAnimation(keyPath: "transform.scale.x")
        stretch.values = [0.1, 0.7, 1, 0.15]
        stretch.keyTimes = [0, 0.3, 0.75, 1]
        stretch.duration = flight
        tail.add(stretch, forKey: "stretch")
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        guard let item = item as? SettingsHeroItem else { return }
        let side = SettingsHeroItem.iconSide
        stage.frame = NSMakeRect(SettingsTheme.inset(frame.width), SettingsHeroItem.top, frame.width - SettingsTheme.inset(frame.width) * 2, SettingsHeroItem.stage)
        overlay.frame = bounds
        let center = middle
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        icon.frame = NSMakeRect(center.x - side / 2, center.y - side / 2, side, side)
        dot.frame = NSMakeRect(10, (SettingsHeroItem.pill - 8) / 2, 8, 8)
        dot.cornerRadius = 4
        CATransaction.commit()
        seat()
        let textHeight = item.title.layoutSize.height + 8 + SettingsHeroItem.pill
        let top = stage.frame.minY + floor((stage.frame.height - textHeight) / 2)
        title.setFrameOrigin(NSMakePoint(item.textLeft, top))
        pill.frame = NSMakeRect(item.textLeft - 2, title.frame.maxY + 8, SettingsHeroItem.lead + item.status.layoutSize.width + SettingsHeroItem.trail, SettingsHeroItem.pill)
        status.setFrameOrigin(NSMakePoint(SettingsHeroItem.lead, floor((SettingsHeroItem.pill - item.status.layoutSize.height) / 2)))
        spinner.setFrameOrigin(NSMakePoint(8, (SettingsHeroItem.pill - 12) / 2))
        if let accessoryView = slot.view {
            let size = accessoryView.frame.size
            accessoryView.setFrameOrigin(NSMakePoint(stage.frame.maxX - 16 - size.width, stage.frame.minY + floor((stage.frame.height - size.height) / 2)))
        }
        gag.limit = (slot.view?.frame.minX ?? stage.frame.maxX - 16) - SettingsTheme.spacing
        gag.refresh()
    }
}

enum SetupTime {
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func left(_ seconds: TimeInterval) -> String {
        if seconds < 50 {
            return L10n.tr("homePage.less.than.a.minute.left") //TODOLANG
        }
        let minutes = Int((seconds / 60).rounded(.up))
        return minutes == 1 ? L10n.tr("homePage.about.a.minute.left") : L10n.tr("homePage.about.min.left", minutes) //TODOLANG
    }
}

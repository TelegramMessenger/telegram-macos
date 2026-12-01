import AppKit
import HarnessCore

enum UpdatesSettingsPage {
    @MainActor
    static func badge(_ controller: HarnessController) -> Int {
        return (controller.agentUpdateAvailable != nil ? 1 : 0) + (controller.appUpdateReady != nil ? 1 : 0)
    }

    @MainActor
    static func agentCard(_ controller: HarnessController) -> String {
        return controller.agentUpdateAvailable != nil ? "updates.agent.available" : "updates.agent"
    }

    @MainActor
    static func appCard(_ controller: HarnessController) -> String {
        return controller.appUpdateReady != nil ? "updates.app.ready" : "updates.app"
    }

    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController, _ invalidate: @escaping () -> Void) {
        var rows: [SettingsRowSpec] = []
        let agent = agentDetail(controller) + (controller.agentUpdateStep.map { "\n\($0.title)…" } ?? "")
        var agentButtons: [SettingsAccessory] = []
        if let release = controller.agentUpdateAvailable ?? controller.latestAgent, let url = URL(string: release.url) {
            agentButtons.append(.button(L10n.tr("updatesPage.release.notes"), destructive: false, enabled: true, { NSWorkspace.shared.open(url) })) //TODOLANG
        }
        if controller.agentUpdateAvailable != nil {
            agentButtons.append(.button(L10n.tr("updatesPage.update"), destructive: false, enabled: controller.agentUpdateStep == nil && !controller.isBusy, { controller.updateAgent() })) //TODOLANG
        }
        rows.append(SettingsRowSpec("agent", [agent, agentButtons.count, controller.agentUpdateStep == nil, controller.isBusy] as [AnyHashable], icon: ("sparkles", SettingsColors.violet), title: L10n.tr("section.agent"), subtitle: agent, accessory: agentButtons.isEmpty ? .none : .group(agentButtons))) //TODOLANG
        rows.append(SettingsRowSpec("agentAuto", controller.autoUpdateAgent, title: L10n.tr("updatesPage.update.the.agent.automatically.when.idle"), subtitle: L10n.tr("updatesPage.updates.make.a.restore.point.of.the.vm"), accessory: .toggle(controller.autoUpdateAgent, enabled: true, { controller.setAutoUpdateAgent($0) }))) //TODOLANG
        entries.header(L10n.tr("section.updates"), L10n.tr("updatesPage.new.versions.of.the.agent.and.of.dictator")) //TODOLANG
        entries.section(agentCard(controller), rows, summary: agent, opensByDefault: controller.agentUpdateAvailable != nil, invalidate)
        rows = []
        let notes = controller.appUpdate.item.map(\.notes).flatMap { $0.isEmpty ? nil : $0 }
        let app = [controller.appUpdateDetail, notes].compactMap { $0 }.joined(separator: "\n")
        var appButtons: [SettingsAccessory] = []
        if controller.appUpdateReady != nil {
            appButtons.append(.featured(L10n.tr("updatesPage.install.restart"), enabled: true, { controller.installAppUpdate() })) //TODOLANG
        }
        appButtons.append(.button(L10n.tr("updatesPage.check.for.updates"), destructive: false, enabled: controller.canUpdateApp && !controller.appUpdateChecking, { controller.checkForAppUpdates() })) //TODOLANG
        rows.append(SettingsRowSpec("app", [controller.appVersionTitle, app, controller.appUpdateReady != nil, controller.canUpdateApp, controller.appUpdateChecking] as [AnyHashable], icon: ("arrow.down.app.fill", SettingsColors.accent), title: controller.appVersionTitle, subtitle: app, accessory: .group(appButtons)))
        rows.append(SettingsRowSpec("appAuto", [controller.appAutoInstall, controller.canUpdateApp], title: L10n.tr("section.install.dictator.updates.automatically"), subtitle: L10n.tr("updatesPage.updates.come.through.telegram.and.are.installed.only"), accessory: .toggle(controller.appAutoInstall, enabled: controller.canUpdateApp, { controller.setAppAutoInstall($0) }))) //TODOLANG
        entries.gap("appGap", 12)
        entries.section(appCard(controller), rows, summary: controller.appUpdateDetail, opensByDefault: controller.appUpdateReady != nil, invalidate)
    }

    @MainActor
    private static func agentDetail(_ controller: HarnessController) -> String {
        guard let install = controller.agentInstall else {
            return controller.isRunning ? L10n.tr("updatesPage.hermes.reading.the.version") : L10n.tr("updatesPage.hermes.start.the.agent.to.see.its.version") //TODOLANG
        }
        var text = "Hermes \(install.label)" //TODOLANG
        if let latest = controller.agentUpdateAvailable, let version = latest.version {
            text += L10n.tr("updates.version.available", L10n.argument(version)) + (HermesCompatibility.isTested(version) ? "" : L10n.tr("updatesPage.not.tested.with.dictator.yet")) //TODOLANG
        } else if controller.latestAgent != nil {
            text += L10n.tr("updatesPage.up.to.date") //TODOLANG
        }
        return text
    }
}

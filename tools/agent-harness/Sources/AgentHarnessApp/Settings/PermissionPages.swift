import AppKit
import HarnessCore
import TGUIKit

enum MacSettingsPage {
    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        let mac = controller.mac
        entries.header("Mac", L10n.tr("permissionPages.safe.fixed.applescripts.the.agent.may.run.on")) //TODOLANG
        entries.row("enabled", mac.enabled, icon: ("applescript.fill", .systemGray), title: L10n.tr("permissionPages.let.the.agent.run.approved.mac.scripts"), subtitle: L10n.tr("permissionPages.only.the.fixed.scripts.below.with.your.rules"), accessory: .toggle(mac.enabled, enabled: true, { value in //TODOLANG
            controller.changeMac { $0.enabled = value }
        }), position: .single)
        entries.note("enabledNote", L10n.tr("permissionPages.only.these.scripts.exist.the.agent.fills.in")) //TODOLANG

        entries.caption("appsCaption", L10n.tr("permissionPages.apps")) //TODOLANG
        let trusted = controller.accessibility
        let cursorServer = controller.mcpServers.first { MacMCPServers.accessibilityServers.contains($0.id) }
        let appsCount = cursorServer == nil ? 1 : 2
        entries.row("access", trusted, icon: ("macwindow.on.rectangle", trusted ? SettingsColors.mint : SettingsColors.amber), title: L10n.tr("permissionPages.see.and.use.apps"), subtitle: trusted ? L10n.tr("permissionPages.accessibility.is.on.so.mac.apps.can.look") : L10n.tr("permissionPages.needs.turned.on.in.privacy.security.accessibility", L10n.argument(AppName.listed())), accessory: trusted ? .mark("checkmark.circle.fill", SettingsColors.mint) : .button(L10n.tr("permissionPages.turn.on"), destructive: false, enabled: true, { //TODOLANG
            MacAccess.prompt()
            NSWorkspace.shared.open(MacAccess.settingsURL)
        }), position: .of(0, in: appsCount))
        if let server = cursorServer {
            let enabled = MacControl.cursorEnabled(server.env)
            entries.row("cursor", enabled, icon: ("cursorarrow.motionlines", SettingsColors.accent), title: L10n.tr("permissionPages.show.the.agent.s.cursor"), subtitle: L10n.tr("permissionPages.a.small.blue.cursor.shows.where.the.agent"), accessory: .toggle(enabled, enabled: true, { value in //TODOLANG
                if let current = controller.mcpServers.first(where: { $0.id == server.id }) {
                    controller.setAgentCursor(value, server: current)
                }
            }), position: .of(1, in: appsCount))
        }

        entries.caption("scriptsCaption", L10n.tr("permissionPages.scripts")) //TODOLANG
        let scripts = MacScripts.all
        for (index, script) in scripts.enumerated() {
            let rule = mac.scripts[script.name] ?? "deny"
            entries.row("script.\(script.name)", rule, title: script.title, subtitle: script.localizedDescription, accessory: .choice(TelegramSettingsPage.ruleTitles, selected: TelegramSettingsPage.rules.firstIndex(of: rule) ?? 2, { choice in
                controller.changeMac { $0.scripts[script.name] = TelegramSettingsPage.rules[choice] }
            }), position: .of(index, in: scripts.count))
        }

        let remembered = controller.rememberedAnswers
        guard !remembered.isEmpty else { return }
        entries.caption("rememberedCaption", L10n.tr("permissionPages.remembered.answers"))
        for (index, answer) in remembered.enumerated() {
            let subtitle = (answer.allowed ? L10n.tr("permissionPages.always.allowed") : L10n.tr("permissionPages.never.allowed")) + " · " + answer.at.formatted(.relative(presentation: .named))
            let icon = answer.allowed ? ("checkmark.circle.fill", SettingsColors.mint) : ("xmark.circle.fill", SettingsColors.rose)
            entries.row("remembered.\(answer.key)", answer.title + subtitle, icon: icon, title: answer.title, subtitle: subtitle, accessory: .button(L10n.tr("permissionPages.forget"), destructive: false, enabled: true, {
                controller.forgetRememberedAnswer(answer.key)
            }), position: .of(index, in: remembered.count))
        }
        entries.note("rememberedNote", L10n.tr("permissionPages.remembered.answers.note"))
    }
}

enum SecretsSettingsPage {
    @MainActor
    static func confirmRemove(_ name: String, _ controller: HarnessController) {
        SettingsAlert.confirm(L10n.tr("permissionPages.remove", L10n.argument(name)), L10n.tr("permissionPages.it.is.deleted.from.your.keychain.and.from"), ok: L10n.tr("modelPage.remove"), destructive: true) { //TODOLANG
            SettingsDust.arm()
            controller.removeSecret(name)
            controller.message = L10n.tr("permissionPages.removed", L10n.argument(name)) //TODOLANG
        }
    }

    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        entries.header(L10n.tr("homePage.secrets"), L10n.tr("permissionPages.api.keys.and.tokens.the.agent.needs.without")) //TODOLANG
        entries.note("about", L10n.tr("permissionPages.values.stay.in.your.keychain.and.reach.the")) //TODOLANG

        let requests = controller.secretRequests
        if !requests.isEmpty {
            entries.caption("requestsCaption", L10n.tr("permissionPages.the.agent.is.asking.for")) //TODOLANG
            for request in requests {
                let name = request.name
                let detail = [request.reason, request.requestedAt.formatted(.relative(presentation: .named))].filter { !$0.isEmpty }.joined(separator: " · ")
                entries.row("request.\(name)", detail, icon: ("key.fill", SettingsColors.amber), title: name, subtitle: detail, position: .first)
                entries.row("request.\(name).input", name, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("permissionPages.value"), secure: true)], [ //TODOLANG
                    SettingsInputButton(title: L10n.tr("hUDLabView.save")) { values in //TODOLANG
                        guard let value = values.first, !value.isEmpty else { return false }
                        return controller.saveSecret(name: name, value: value)
                    },
                    SettingsInputButton(title: L10n.tr("permissionPages.decline"), destructive: true) { _ in //TODOLANG
                        controller.dismissSecretRequest(name)
                        return true
                    }
                ]), position: .last)
            }
        }

        entries.caption("storedCaption", L10n.tr("permissionPages.stored")) //TODOLANG
        let names = controller.secretNames
        if names.isEmpty {
            entries.note("storedEmpty", L10n.tr("permissionPages.no.secrets.yet")) //TODOLANG
        }
        let count = names.count + 1
        for (index, name) in names.enumerated() {
            entries.row("secret.\(name)", name, icon: ("key.fill", SettingsColors.amber), title: name, subtitle: "••••••••", accessory: .button(L10n.tr("modelPage.remove"), destructive: true, enabled: true, { //TODOLANG
                SecretsSettingsPage.confirmRemove(name, controller)
            }), position: .of(index, in: count))
        }
        entries.row("add", names.count, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("permission.secret.name"), width: 180), SettingsField(placeholder: L10n.tr("permissionPages.value"), secure: true)], [ //TODOLANG
            SettingsInputButton(title: L10n.tr("memoryPage.add")) { values in //TODOLANG
                guard values.count == 2, !values[0].isEmpty, !values[1].isEmpty else { return false }
                return controller.saveSecret(name: values[0], value: values[1])
            }
        ]), position: .of(names.count, in: count))
    }
}

enum SettingsColors {
    static let accent = NSColor(red: 0.16, green: 0.62, blue: 0.95, alpha: 1)
    static let violet = NSColor(red: 0.49, green: 0.36, blue: 0.98, alpha: 1)
    static let mint = NSColor(red: 0.20, green: 0.80, blue: 0.62, alpha: 1)
    static let amber = NSColor(red: 0.98, green: 0.69, blue: 0.20, alpha: 1)
    static let rose = NSColor(red: 0.96, green: 0.36, blue: 0.42, alpha: 1)
}

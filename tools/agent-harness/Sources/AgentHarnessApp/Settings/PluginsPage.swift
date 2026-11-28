import AppKit
import HarnessCore
import TGUIKit

final class PluginsPageState {
    enum Tab: Int, CaseIterable {
        case forYou
        case apps
        case services
        case addOns
    }

    var tab: Tab = .apps
    var filter = 0
    var query = ""
    var adding = false
    var address = ""
    var name = ""
    var secrets = ""
    var showAllApps = false
    var expandedApps: Set<String> = []
    var expandedServices: Set<String> = []
    var gmailAppPassword = false
    var testNumber = ""
    var copiedCode = false
    var showsLog = false
    var ticks = false
}

enum PluginsSettingsPage {
    static let connectedTitle = L10n.tr("homePage.connected") //TODOLANG
    static let onlineTitle = L10n.tr("pluginsPage.online.apps") //TODOLANG
    static let localTitle = L10n.tr("pluginsPage.on.this.mac") //TODOLANG
    static let claudeColor = NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1)

    static func addOnColor(_ id: String) -> NSColor {
        switch id {
        case HarnessPlugins.desktopId: return SettingsColors.accent
        case "whisper": return NSColor(red: 0.93, green: 0.40, blue: 0.62, alpha: 1)
        case HarnessPlugins.speechId: return SettingsColors.rose
        case HarnessPlugins.officeId: return NSColor(red: 0.16, green: 0.45, blue: 0.85, alpha: 1)
        case HarnessPlugins.devkitId: return NSColor(red: 0.35, green: 0.40, blue: 0.50, alpha: 1)
        case HarnessPlugins.browserId: return SettingsColors.amber
        case HarnessPlugins.searchId: return SettingsColors.mint
        default: return SettingsColors.violet
        }
    }

    static func identifier(_ name: String, taken: [String]) -> String {
        let base = String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }).trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(24)
        var id = base.isEmpty ? "server" : String(base)
        var index = 2
        while taken.contains(id) {
            id = "\(base)-\(index)"
            index += 1
        }
        return id
    }

    static func gmailStatus(account: String?, configured: Bool, signingIn: Bool, summary: String) -> String {
        if let account {
            return L10n.tr("pluginsPage.connected.as.with.google.sending.always.asks.you", L10n.argument(account)) //TODOLANG
        }
        if signingIn {
            return L10n.tr("pluginsPage.finish.signing.in.with.google.in.your.browser") //TODOLANG
        }
        if !configured {
            return L10n.tr("pluginsPage.sign.in.with.google.needs.a.google.oauth") //TODOLANG
        }
        return summary
    }

    static func elapsed(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private static let shownApps = 6
    private static let filters = [L10n.tr("pluginsPage.all.services"), L10n.tr("dictationOnboardingView.installed"), L10n.tr("pluginsPage.not.installed")] //TODOLANG
    private static let claudeModels: [(String, String)] = [("", L10n.tr("pluginsPage.default")), ("opus", "Opus"), ("sonnet", "Sonnet"), ("fable", "Fable")] //TODOLANG
    private static let dailyCalls = [3, 5, 10, 20, 50, 100]
    private static let ruleTitles = [L10n.tr("dictationOnboardingView.allow"), L10n.tr("memoryPage.ask"), L10n.tr("pluginsPage.never")] //TODOLANG

    @MainActor
    static func refresh(_ controller: HarnessController, _ tab: PluginsPageState.Tab) {
        controller.refreshSecrets()
        controller.refreshIntegrations()
        switch tab {
        case .apps:
            controller.refreshClaudeCode()
        case .services:
            controller.refreshMCP()
            controller.refreshGoogle()
            controller.refreshPhone()
        case .forYou, .addOns:
            controller.refreshMCP()
        }
    }

    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: PluginsPageState, _ select: @escaping (Section) -> Void, _ invalidate: @escaping () -> Void) {
        state.ticks = false
        entries.header(L10n.tr("homePage.plugins"), L10n.tr("pluginsPage.give.the.agent.new.abilities.you.can.also")) //TODOLANG
        entries.tabs("tabs", tabTitles(controller), selected: state.tab.rawValue) { index in
            guard let tab = PluginsPageState.Tab(rawValue: index) else { return }
            state.tab = tab
            refresh(controller, tab)
            invalidate()
        }
        let filter = state.tab == .services ? SettingsAccessory.menu(filters, selected: state.filter, { index in
            state.filter = index
            invalidate()
        }) : .none
        entries.search("search", placeholder: L10n.tr("pluginsPage.search.apps.services.and.add.ons"), text: state.query, key: [state.tab == .services, state.filter] as [AnyHashable], accessory: filter) { text in //TODOLANG
            state.query = text
            invalidate()
        }

        if controller.isProvisioned, let paths = controller.paths, paths.imageVersion < GuestScripts.imageVersion {
            entries.gap("rebuildGap", 8)
            entries.block([SettingsRowSpec("rebuild", [controller.isBusy, controller.isRunning] as [AnyHashable], icon: ("arrow.triangle.2.circlepath", SettingsColors.amber), title: L10n.tr("pluginsPage.this.vm.was.set.up.before.plugins.existed"), titleLines: 0, accessory: .button(L10n.tr("computerPage.rebuild.vm"), destructive: false, enabled: !controller.isBusy && !controller.isRunning, { controller.provision(thenStart: controller.paired) }))]) //TODOLANG
        }

        let query = state.query.trimmingCharacters(in: .whitespaces)
        switch state.tab {
        case .forYou:
            forYou(&entries, controller, state, query, invalidate)
        case .apps:
            apps(&entries, controller, state, query, invalidate)
        case .services:
            services(&entries, controller, state, query, invalidate)
        case .addOns:
            addOns(&entries, controller, state, query, select, invalidate)
        }
        entries.gap("bottom", 24)
    }

    @MainActor
    private static func tabTitles(_ controller: HarnessController) -> [String] {
        let services = controller.installedIntegrations.count
        let addOns = HarnessPlugins.all.filter { controller.installedPlugins.contains($0.id) }.count
        return [
            L10n.tr("pluginsPage.for.you"), //TODOLANG
            controller.mcpServers.isEmpty ? L10n.tr("permissionPages.apps") : L10n.tr("pluginsPage.apps", L10n.argument(controller.mcpServers.count)), //TODOLANG
            services > 0 ? L10n.tr("pluginsPage.services", L10n.argument(services)) : L10n.tr("pluginsPage.services.707"), //TODOLANG
            addOns > 0 ? L10n.tr("pluginsPage.vm.add.ons", L10n.argument(addOns)) : L10n.tr("pluginsPage.vm.add.ons.709") //TODOLANG
        ]
    }

    private static func matches(_ query: String, _ fields: String...) -> Bool {
        return query.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private static func empty(_ entries: inout SettingsEntries, _ query: String) {
        entries.note("empty", query.isEmpty ? L10n.tr("pluginsPage.nothing.here.yet") : L10n.tr("pluginsPage.no.integrations.match", L10n.argument(query))) //TODOLANG
    }

    @MainActor
    private static func forYou(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: PluginsPageState, _ query: String, _ invalidate: @escaping () -> Void) {
        let selected = AddonPreferences.decode(UserDefaults.standard.string(forKey: AddonPreferences.profilesKey) ?? "")
        entries.note("forYouNote", L10n.tr("pluginsPage.pick.what.you.do.to.put.it.first")) //TODOLANG
        entries.block([SettingsRowSpec("profiles", selected, title: "", accessory: .chips(HomeSettingsPage.profileChips(selected, detected: [:], invalidate)))])
        let ordered = AddonProfiles.all.filter { selected.contains($0.id) } + AddonProfiles.all.filter { !selected.contains($0.id) }
        let openServices = {
            state.tab = .services
            refresh(controller, .services)
            invalidate()
        }
        for profile in ordered {
            let items = profile.picks.compactMap(controller.addonItem).filter { matches(query, $0.name, $0.summary) }
            guard !items.isEmpty else { continue }
            entries.caption("profile.\(profile.id)", profile.title)
            entries.block(items.map { HomeSettingsPage.addonRow(controller, $0, id: "profile.\(profile.id).\($0.id)", openServices) })
        }
    }

    @MainActor
    private static func apps(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: PluginsPageState, _ query: String, _ invalidate: @escaping () -> Void) {
        let servers = Dictionary(controller.mcpServers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let isConnected = { (id: String) -> Bool in
            guard let server = servers[id] else { return false }
            return server.isRemote ? controller.mcpSignedIn.contains(id) || controller.mcpTools[id] != nil : true
        }
        let fits = { (server: MacMCPServer, group: String) -> Bool in
            matches(query, server.localizedName, server.localizedSetupHint, group)
        }
        let connected = controller.mcpServers.filter { isConnected($0.id) && fits($0, connectedTitle) }
        let online = controller.mcpPresets.filter { $0.isRemote && !$0.isInLocalApp && !isConnected($0.id) && fits($0, onlineTitle) }
        let local = controller.mcpPresets.filter { (!$0.isRemote || $0.isInLocalApp) && !isConnected($0.id) && fits($0, localTitle) }
        let presetIds = Set(controller.mcpPresets.map(\.id))
        let pending = controller.mcpServers.filter { !isConnected($0.id) && !presetIds.contains($0.id) && fits($0, connectedTitle) }
        let showsClaudeCode = matches(query, "claude code xcode") //TODOLANG

        entries.gap("appsGap", 8)
        var intro = [SettingsRowSpec("appsIntro", state.adding, icon: ("bolt.horizontal.fill", SettingsColors.accent), title: L10n.tr("pluginsPage.connect.apps.in.one.click"), subtitle: L10n.tr("pluginsPage.online.apps.open.their.sign.in.page.in"), bold: true, accessory: .button(state.adding ? L10n.tr("hUDLabView.cancel") : L10n.tr("pluginsPage.add.your.own"), destructive: false, enabled: true, { //TODOLANG
            state.adding.toggle()
            invalidate()
        }))]
        if state.adding {
            intro += customServer(controller, state, invalidate)
        }
        entries.block(intro)

        if showsClaudeCode {
            claudeCode(&entries, controller)
        }
        if !connected.isEmpty || !pending.isEmpty {
            entries.caption("connectedCaption", connectedTitle)
            entries.block((connected + pending).flatMap { connectedRows(controller, $0, state, invalidate) })
        }
        let limited = !state.showAllApps && query.isEmpty && (online.count > shownApps || local.count > shownApps)
        if !online.isEmpty {
            entries.caption("onlineCaption", onlineTitle)
            entries.block((limited ? Array(online.prefix(shownApps)) : online).map { appRow(controller, $0) })
        }
        if !local.isEmpty {
            entries.caption("localCaption", localTitle)
            entries.block((limited ? Array(local.prefix(shownApps)) : local).map { appRow(controller, $0) })
        }
        if limited {
            entries.gap("showAllGap", 8)
            entries.block([SettingsRowSpec("showAllApps", online.count + local.count, title: L10n.tr("pluginsPage.show.all.apps", L10n.argument(online.count + local.count)), accessory: .chevron, action: { //TODOLANG
                state.showAllApps = true
                invalidate()
            })])
        }
        if connected.isEmpty && online.isEmpty && local.isEmpty && pending.isEmpty && !showsClaudeCode {
            empty(&entries, query)
        }
    }

    @MainActor
    private static func customServer(_ controller: HarnessController, _ state: PluginsPageState, _ invalidate: @escaping () -> Void) -> [SettingsRowSpec] {
        let trimmed = state.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = trimmed.isEmpty ? nil : MacMCPImport.parse(state.address)
        var value: MacMCPImport?
        if case let .success(result)? = parsed {
            value = result
        }
        let preset = value?.presetId.flatMap { id in controller.mcpPresets.first { $0.id == id } }
        let suggested = preset?.localizedName ?? value?.suggestedName ?? ""
        let typed = state.name.trimmingCharacters(in: .whitespaces)
        let name = typed.isEmpty ? suggested : typed
        let canConnect = value.map { $0.presetId == nil || preset != nil } ?? false

        let interpretation: (String, (String, NSColor))
        switch parsed {
        case nil:
            interpretation = (L10n.tr("pluginsPage.paste.a.command.npx.y.some.mcp.server"), ("info", SettingsColors.accent)) //TODOLANG
        case let .failure(error)?:
            interpretation = (error.localizedMessage, ("exclamationmark.triangle", SettingsColors.amber))
        case let .success(result)?:
            if result.presetId != nil {
                if let preset {
                    interpretation = (L10n.tr("pluginsPage.connects.the.preset", L10n.argument(preset.localizedName), L10n.argument(preset.commandLine)), ("puzzlepiece.extension", SettingsColors.accent)) //TODOLANG
                } else {
                    interpretation = (L10n.tr("pluginsPage.there.s.no.preset.paste.the.command.that", L10n.argument(result.presetId ?? "")), ("exclamationmark.triangle", SettingsColors.amber)) //TODOLANG
                }
            } else if result.isRemote {
                interpretation = (L10n.tr("pluginsPage.online.server.if.it.needs.a.sign.in", L10n.argument(result.commandLine)), ("globe", SettingsColors.accent)) //TODOLANG
            } else {
                let env = result.env.isEmpty ? "" : L10n.tr("pluginsPage.sets.add.only.servers.you.trust", L10n.argument(result.env.keys.sorted().joined(separator: ", "))) //TODOLANG
                interpretation = (L10n.tr("pluginsPage.runs.on.this.mac.as.you.outside.the", L10n.argument(result.commandLine), L10n.argument(env)), ("exclamationmark.shield", SettingsColors.amber)) //TODOLANG
            }
        }

        var rows = [
            SettingsRowSpec("customAddress", 0, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("pluginsPage.command.https.address.mcp.add.line.or.json"), text: state.address, change: { text in //TODOLANG
                state.address = text
                invalidate()
            })], [])),
            SettingsRowSpec("customHint", interpretation.0, icon: interpretation.1, title: interpretation.0, titleLines: 0),
            SettingsRowSpec("customName", suggested, title: "", accessory: .input([SettingsField(placeholder: suggested.isEmpty ? L10n.tr("pluginsPage.name.e.g.my.crm") : L10n.tr("pluginsPage.name", L10n.argument(suggested)), text: state.name, change: { text in //TODOLANG
                state.name = text
                invalidate()
            })], []))
        ]
        let local = value.map { $0.presetId == nil && !$0.isRemote } ?? false
        if local {
            rows.append(SettingsRowSpec("customSecrets", 0, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("pluginsPage.keychain.secrets.it.needs.comma.separated.optional.e"), text: state.secrets, change: { text in //TODOLANG
                state.secrets = text
            })], [])))
        }
        rows.append(SettingsRowSpec("customActions", canConnect && !name.isEmpty, title: "", accessory: .primary(L10n.tr("homePage.connect"), enabled: canConnect && !name.isEmpty, { //TODOLANG
            connectCustom(controller, state)
            invalidate()
        })))
        return rows
    }

    @MainActor
    private static func connectCustom(_ controller: HarnessController, _ state: PluginsPageState) {
        guard case let .success(value)? = state.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : MacMCPImport.parse(state.address) else { return }
        let preset = value.presetId.flatMap { id in controller.mcpPresets.first { $0.id == id } }
        guard value.presetId == nil || preset != nil else { return }
        let typed = state.name.trimmingCharacters(in: .whitespaces)
        let name = typed.isEmpty ? (preset?.name ?? value.suggestedName) : typed
        guard !name.isEmpty else { return }
        if let preset {
            controller.connectApp(preset)
        } else {
            let id = identifier(name, taken: controller.mcpServers.map(\.id))
            let secrets = state.secrets.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
            controller.connectApp(value.server(id: id, name: name, secrets: value.isRemote ? [] : secrets))
        }
        state.adding = false
        state.address = ""
        state.name = ""
        state.secrets = ""
    }

    @MainActor
    private static func claudeCode(_ entries: inout SettingsEntries, _ controller: HarnessController) {
        let status = controller.claudeCodeStatus
        let ready = status?.ready == true
        let settings = controller.claudeCodeSettings
        var subtitle = L10n.tr("dictationOnboardingView.checking") //TODOLANG
        if let status {
            if status.binary == nil {
                subtitle = L10n.tr("pluginsPage.not.installed.on.this.mac") //TODOLANG
            } else if !status.loggedIn {
                subtitle = L10n.tr("pluginsPage.installed.not.signed.in") //TODOLANG
            } else {
                var parts = [L10n.tr("pluginsPage.signed.in")] //TODOLANG
                if let plan = status.plan, status.usesSubscription {
                    parts.append(L10n.tr("plugins.plan", plan.capitalized))
                } else if !status.usesSubscription {
                    parts.append(L10n.tr("pluginsPage.apiKey.method")) //TODOLANG
                }
                if let version = status.version {
                    parts.append("v\(version)")
                }
                subtitle = parts.joined(separator: " · ")
            }
        }
        let accessory: SettingsAccessory
        if status == nil {
            accessory = .spinner
        } else if status?.binary == nil {
            accessory = .button(L10n.tr("pluginsPage.get.claude.code"), destructive: false, enabled: true, { controller.signInClaudeCode() }) //TODOLANG
        } else if !ready {
            accessory = .primary(L10n.tr("pluginsPage.sign.in"), enabled: true, { controller.signInClaudeCode() }) //TODOLANG
        } else {
            accessory = .toggle(settings.enabled, enabled: true, { value in controller.updateClaudeCode { $0.enabled = value } })
        }
        var rows = [SettingsRowSpec("claude", [subtitle, status == nil, status?.binary == nil, ready, settings.enabled] as [AnyHashable], icon: ("terminal.fill", claudeColor), title: "Claude Code", subtitle: L10n.tr("pluginsPage.on.this.mac.734") + subtitle, bold: true, accessory: accessory)] //TODOLANG
        if ready && settings.enabled {
            rows.append(SettingsRowSpec("claudeAsk", settings.askEachTask, icon: ("hand.raised.fill", SettingsColors.amber), title: L10n.tr("pluginsPage.ask.before.each.task"), subtitle: L10n.tr("pluginsPage.off.tasks.in.folders.you.ve.already.allowed"), accessory: .toggle(settings.askEachTask, enabled: true, { value in controller.updateClaudeCode { $0.askEachTask = value } }))) //TODOLANG
            rows.append(SettingsRowSpec("claudeShell", settings.allowShell, icon: ("hammer.fill", SettingsColors.accent), title: L10n.tr("pluginsPage.run.builds.and.commands"), subtitle: L10n.tr("pluginsPage.lets.it.run.xcodebuild.tests.and.other.shell"), accessory: .toggle(settings.allowShell, enabled: true, { value in controller.updateClaudeCode { $0.allowShell = value } }))) //TODOLANG
            rows.append(SettingsRowSpec("claudeModel", settings.model, icon: ("cpu.fill", SettingsColors.mint), title: L10n.tr("homePage.model"), accessory: .menu(claudeModels.map(\.1), selected: claudeModels.firstIndex { $0.0 == settings.model } ?? 0, { index in controller.updateClaudeCode { $0.model = claudeModels[index].0 } }))) //TODOLANG
            rows.append(SettingsRowSpec("claudeFolders", settings.folders.isEmpty, icon: ("folder.fill", SettingsColors.accent), title: L10n.tr("pluginsPage.allowed.folders"), subtitle: settings.folders.isEmpty ? L10n.tr("pluginsPage.none.yet.by.default.it.works.in.the") : nil, accessory: .button(L10n.tr("pluginsPage.add.folder"), destructive: false, enabled: true, { controller.addClaudeCodeFolder() }))) //TODOLANG
            for folder in settings.folders {
                rows.append(SettingsRowSpec("claudeFolder.\(folder)", folder, title: (folder as NSString).abbreviatingWithTildeInPath, titleLines: 1, accessory: .button(L10n.tr("modelPage.remove"), destructive: true, enabled: true, { SettingsDust.arm(); controller.updateClaudeCode { $0.folders.removeAll { $0 == folder } } }))) //TODOLANG
            }
            for job in controller.claudeCodeJobs {
                rows.append(SettingsRowSpec("claudeJob.\(job.id)", job.last ?? "", title: L10n.tr("pluginsPage.working.in", L10n.argument((job.folder as NSString).lastPathComponent)), subtitle: job.last.map { CoreL10n.diagnostic($0) } ?? L10n.tr("harnessController.starting"), titleLines: 1, accessory: .group([.spinner, .button(L10n.tr("computerPage.stop"), destructive: false, enabled: true, { controller.stopClaudeCode(job.id) })]))) //TODOLANG
            }
        }
        entries.gap("claudeGap", 8)
        entries.block(rows)
        entries.note("claudeNote", L10n.tr("pluginsPage.the.agent.hands.coding.in.your.mac.projects")) //TODOLANG
    }

    @MainActor
    private static func connectedRows(_ controller: HarnessController, _ server: MacMCPServer, _ state: PluginsPageState, _ invalidate: @escaping () -> Void) -> [SettingsRowSpec] {
        let style = AppStyle.of(server.id)
        let tools = controller.mcpTools[server.id]
        let signingIn = controller.mcpSigningIn.contains(server.id)
        let busy = controller.mcpLoading.contains(server.id) || signingIn
        let signedIn = controller.mcpSignedIn.contains(server.id)
        let error = controller.mcpErrors[server.id]
        let needsSignIn = server.isRemote && !server.isInLocalApp && !signedIn && tools == nil
        let reconnects = server.isRemote && (signedIn || server.isInLocalApp) && tools == nil && error != nil && server.enabled
        let accessibilityServer = MacMCPServers.accessibilityServers.contains(server.id)
        let pill: String? = !server.enabled ? L10n.tr("dictationPage.off") : needsSignIn ? L10n.tr("pluginsPage.sign.in.needed") : accessibilityServer && !controller.accessibility ? L10n.tr("pluginsPage.accessibility.off") : nil //TODOLANG
        var status = server.isInLocalApp ? L10n.tr("pluginsPage.in.the.app.on.this.mac") : server.isRemote ? L10n.tr("pluginsPage.online.app") : L10n.tr("pluginsPage.on.this.mac") //TODOLANG
        if let tools {
            let allowed = tools.filter { server.rule(for: $0.name) == "allow" }.count
            let asks = tools.filter { server.rule(for: $0.name) == "confirm" }.count
            status = L10n.tr("pluginsPage.tools.allowed.ask.first", L10n.argument(tools.count), L10n.argument(allowed), L10n.argument(asks)) //TODOLANG
        }
        let subtitle = [pill, status].compactMap { $0 }.joined(separator: " · ") + (error.map { "\n\($0)" } ?? "")
        let expanded = state.expandedApps.contains(server.id)
        let connect = {
            if let current = controller.mcpServers.first(where: { $0.id == server.id }) {
                controller.connectApp(current)
            }
        }
        var accessories: [SettingsAccessory] = busy ? [.spinner] : []
        if signingIn {
            accessories.append(.button(L10n.tr("hUDLabView.cancel"), destructive: false, enabled: true, { controller.cancelSignIn(server.id) })) //TODOLANG
        } else if needsSignIn || reconnects {
            if !busy {
                accessories.append(.button(needsSignIn ? L10n.tr("homePage.sign.in") : L10n.tr("homePage.connect"), destructive: false, enabled: true, connect)) //TODOLANG
            }
        } else {
            accessories.append(.toggle(server.enabled, enabled: true, { value in
                guard var updated = controller.mcpServers.first(where: { $0.id == server.id }) else { return }
                updated.enabled = value
                controller.saveMCP(updated, load: value)
            }))
        }
        let toggle = {
            state.expandedApps.formSymmetricDifference([server.id])
            if state.expandedApps.contains(server.id), server.enabled, !needsSignIn, !reconnects, controller.mcpTools[server.id] == nil {
                controller.loadMCPTools(server.id)
            }
            invalidate()
        }
        var rows = [SettingsRowSpec("app.\(server.id)", [subtitle, busy, signingIn, needsSignIn, reconnects, server.enabled, expanded, tools == nil] as [AnyHashable], image: SettingsTheme.brand(server.id, style.symbol, style.color), title: server.localizedName, subtitle: subtitle, accessory: accessories.count == 1 ? accessories[0] : .group(accessories), disclosure: expanded, action: toggle)]
        guard expanded else { return rows }
        let header = rows
        rows = []
        if accessibilityServer {
            let trusted = controller.accessibility
            rows.append(SettingsRowSpec("app.\(server.id).access", trusted, icon: trusted ? ("checkmark", SettingsColors.mint) : ("exclamationmark", SettingsColors.amber), title: L10n.tr("dictationOnboardingView.accessibility"), subtitle: trusted ? L10n.tr("pluginsPage.on.the.agent.can.look.at.and.use") : L10n.tr("pluginsPage.off.turn.on.in.privacy.security.accessibility", L10n.argument(AppName.listed())), accessory: .button(trusted ? L10n.tr("harnessController.open.settings") : L10n.tr("permissionPages.turn.on"), destructive: false, enabled: true, { //TODOLANG
                if !controller.accessibility {
                    MacAccess.prompt()
                }
                NSWorkspace.shared.open(MacAccess.settingsURL)
            })))
            let cursor = MacControl.cursorEnabled(server.env)
            rows.append(SettingsRowSpec("app.\(server.id).cursor", cursor, icon: ("cursorarrow.motionlines", SettingsColors.accent), title: L10n.tr("permissionPages.show.the.agent.s.cursor"), subtitle: L10n.tr("permissionPages.a.small.blue.cursor.shows.where.the.agent"), accessory: .toggle(cursor, enabled: true, { value in //TODOLANG
                if let current = controller.mcpServers.first(where: { $0.id == server.id }) {
                    controller.setAgentCursor(value, server: current)
                }
            })))
        }
        var actions: [SettingsAccessory] = []
        if tools?.isEmpty == false {
            actions.append(.actions(L10n.tr("pluginsPage.set.all"), [ //TODOLANG
                SettingsMenuAction(title: L10n.tr("pluginsPage.allow.everything"), action: { controller.setAllRules(server.id, rule: "allow") }), //TODOLANG
                SettingsMenuAction(title: L10n.tr("pluginsPage.allow.reading.ask.before.changes"), action: { controller.setAllRules(server.id, rule: "readonly") }), //TODOLANG
                SettingsMenuAction(title: L10n.tr("pluginsPage.ask.every.time"), action: { controller.setAllRules(server.id, rule: "confirm") }) //TODOLANG
            ]))
        }
        if server.isRemote && !server.isInLocalApp && controller.mcpSignedIn.contains(server.id) {
            actions.append(.button(L10n.tr("pluginsPage.sign.out"), destructive: false, enabled: true, { controller.signOutApp(server.id) })) //TODOLANG
        }
        let turnsOff = server.enabled && (needsSignIn || reconnects)
        if turnsOff {
            actions.append(.button(L10n.tr("pluginsPage.turn.off"), destructive: false, enabled: true, { //TODOLANG
                guard var updated = controller.mcpServers.first(where: { $0.id == server.id }) else { return }
                updated.enabled = false
                controller.saveMCP(updated)
            }))
        }
        actions.append(.button(L10n.tr("modelPage.remove"), destructive: true, enabled: true, { //TODOLANG
            SettingsAlert.confirm(L10n.tr("pluginsPage.remove", L10n.argument(server.localizedName)), L10n.tr("pluginsPage.the.agent.can.no.longer.use.this.app"), ok: L10n.tr("modelPage.remove"), destructive: true) { SettingsDust.arm(); controller.removeMCP(server.id) } //TODOLANG
        }))
        let hint = !server.localizedSetupHint.isEmpty && (!server.isRemote || server.isInLocalApp) ? server.localizedSetupHint.split(whereSeparator: \.isNewline).joined(separator: " ") : nil
        rows.append(SettingsRowSpec("app.\(server.id).command", [server.commandLine, hint, tools?.isEmpty == false, controller.mcpSignedIn.contains(server.id), turnsOff] as [AnyHashable?], title: server.commandLine, subtitle: hint, titleLines: 1, accessory: .group(actions)))
        if let tools {
            for tool in tools {
                let rule = server.rule(for: tool.name)
                rows.append(SettingsRowSpec("app.\(server.id).tool.\(tool.name)", rule, title: tool.name, subtitle: tool.description.isEmpty ? nil : String(tool.description.prefix(140)), titleLines: 1, accessory: .choice(ruleTitles, selected: MacMCPServers.rules.firstIndex(of: rule) ?? 2, { index in
                    controller.setMCPRule(server.id, tool: tool.name, rule: MacMCPServers.rules[index])
                })))
            }
        } else if busy || !server.enabled || needsSignIn || reconnects {
            rows.append(SettingsRowSpec("app.\(server.id).noTools", [busy, server.enabled, needsSignIn] as [AnyHashable], title: busy ? L10n.tr("pluginsPage.loading.its.tools") : !server.enabled ? L10n.tr("pluginsPage.turn.it.on.to.see.its.tools") : needsSignIn ? L10n.tr("pluginsPage.sign.in.to.see.its.tools") : L10n.tr("pluginsPage.connect.to.see.its.tools"))) //TODOLANG
        } else {
            rows.append(SettingsRowSpec("app.\(server.id).noTools", error != nil, title: error != nil ? L10n.tr("pluginsPage.couldn.t.load.its.tools") : L10n.tr("pluginsPage.connect.to.see.its.tools"), accessory: .button(error != nil ? L10n.tr("homePage.try.again") : L10n.tr("homePage.connect"), destructive: false, enabled: true, connect))) //TODOLANG
        }
        return header + SettingsRowSpec.nested(rows)
    }

    @MainActor
    private static func appRow(_ controller: HarnessController, _ server: MacMCPServer) -> SettingsRowSpec {
        let style = AppStyle.of(server.id)
        let busy = controller.mcpLoading.contains(server.id)
        let signingIn = controller.mcpSigningIn.contains(server.id)
        let error = controller.mcpErrors[server.id]
        let subtitle = [server.isInLocalApp ? L10n.tr("pluginsPage.in.the.app.on.this.mac") : server.isRemote ? L10n.tr("pluginsPage.sign.in.with.browser") : L10n.tr("pluginsPage.runs.on.this.mac"), server.localizedSetupHint].filter { !$0.isEmpty }.joined(separator: " · ") + (error.map { "\n\($0)" } ?? "") //TODOLANG
        let accessory: SettingsAccessory
        if signingIn {
            accessory = .group([.spinner, .text(L10n.tr("pluginsPage.finish.in.your.browser")), .button(L10n.tr("hUDLabView.cancel"), destructive: false, enabled: true, { controller.cancelSignIn(server.id) })]) //TODOLANG
        } else if busy {
            accessory = .group([.spinner, .text(L10n.tr("pluginsPage.connecting"))]) //TODOLANG
        } else {
            accessory = .primary(L10n.tr("homePage.connect"), enabled: true, { controller.connectApp(server) }) //TODOLANG
        }
        return SettingsRowSpec("preset.\(server.id)", [subtitle, busy, signingIn] as [AnyHashable], image: SettingsTheme.brand(server.id, style.symbol, style.color), title: server.localizedName, subtitle: subtitle, accessory: accessory)
    }

    @MainActor
    private static func services(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: PluginsPageState, _ query: String, _ invalidate: @escaping () -> Void) {
        let isInstalled = { (plugin: HarnessIntegration) -> Bool in
            plugin.id == PhoneService.id ? controller.phoneConnected : controller.installedIntegrations[plugin.id] != nil
        }
        let visible = (controller.integrations + [PhoneService.integration]).filter { plugin in
            let installed = isInstalled(plugin)
            if !installed, RemoteMCPApp.catalog.contains(where: { $0.id == plugin.id }) {
                return false
            }
            let kept = state.filter == 0 || (state.filter == 1) == installed
            return kept && matches(query, plugin.localizedName, plugin.localizedSummary, ServiceStyle.of(plugin).category.title)
        }
        if visible.isEmpty {
            empty(&entries, query)
        }
        for category in ServiceStyle.Category.allCases {
            let items = visible.filter { ServiceStyle.of($0).category == category }.sorted { lhs, rhs in
                let left = isInstalled(lhs)
                let right = isInstalled(rhs)
                return left != right ? left : lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            guard !items.isEmpty else { continue }
            entries.caption("category.\(category.rawValue)", category.title)
            entries.block(items.flatMap { plugin -> [SettingsRowSpec] in
                if plugin.id == "gmail" {
                    return gmailRows(controller, plugin, state, invalidate)
                }
                if plugin.id == PhoneService.id {
                    return phoneRows(controller, state)
                }
                return serviceRows(controller, plugin, state, invalidate)
            })
        }
        entries.note("servicesNote", L10n.tr("pluginsPage.services.run.inside.the.vm.with.an.api")) //TODOLANG
    }

    @MainActor
    private static func serviceRows(_ controller: HarnessController, _ plugin: HarnessIntegration, _ state: PluginsPageState, _ invalidate: @escaping () -> Void) -> [SettingsRowSpec] {
        let style = ServiceStyle.of(plugin)
        let installed = controller.installedIntegrations[plugin.id]
        let signIn = plugin.custom ? nil : CLISignIn.spec(plugin.id)
        let account = controller.signedInAccounts[plugin.id]
        let missing = signIn != nil && signIn?.secret == nil && account != nil ? [] : plugin.secrets.filter { !controller.secretNames.contains($0.name) }
        let signingIn = controller.signInStates[plugin.id]
        let expanded = state.expandedServices.contains(plugin.id)
        let installing = controller.installingIntegrations.contains(plugin.id)
        let running = controller.isRunning
        let toggle = {
            state.expandedServices.formSymmetricDifference([plugin.id])
            invalidate()
        }
        var subtitle = plugin.localizedSummary
        if let account, !account.isEmpty, signIn != nil {
            subtitle = L10n.tr("pluginsPage.signed.in.as", L10n.argument(account)) //TODOLANG
        }
        if installed != nil && !missing.isEmpty {
            subtitle = L10n.tr("pluginsPage.needs.a.key") + subtitle //TODOLANG
        }
        let accessory: SettingsAccessory
        if installing {
            accessory = .spinner
        } else if installed != nil {
            var menu: [SettingsMenuAction] = []
            if signIn != nil && !missing.isEmpty {
                menu.append(SettingsMenuAction(title: L10n.tr("pluginsPage.sign.in.with.browser.771"), enabled: running && signingIn == nil, action: { controller.browserSignIn(plugin) })) //TODOLANG
            }
            if !plugin.secrets.isEmpty {
                menu.append(SettingsMenuAction(title: missing.isEmpty ? L10n.tr("pluginsPage.keys") : L10n.tr("pluginsPage.add.key"), action: toggle)) //TODOLANG
            }
            if signIn != nil && account != nil {
                menu.append(SettingsMenuAction(title: L10n.tr("homePage.disconnect"), destructive: true, action: { //TODOLANG
                    SettingsAlert.confirm(L10n.tr("pluginsPage.disconnect", L10n.argument(plugin.localizedName)), L10n.tr("pluginsPage.the.agent.is.signed.out.of.it.until"), ok: L10n.tr("homePage.disconnect"), destructive: true) { controller.disconnectBrowserSignIn(plugin) } //TODOLANG
                }))
            }
            if !menu.isEmpty {
                menu.append(.separator)
            }
            menu.append(SettingsMenuAction(title: plugin.custom ? L10n.tr("pluginsPage.delete") : L10n.tr("pluginsPage.uninstall"), destructive: true, action: { //TODOLANG
                SettingsAlert.confirm(plugin.custom ? L10n.tr("pluginsPage.delete.778", L10n.argument(plugin.localizedName)) : L10n.tr("pluginsPage.uninstall.779", L10n.argument(plugin.localizedName)), L10n.tr("pluginsPage.the.agent.can.no.longer.use.it"), ok: plugin.custom ? L10n.tr("pluginsPage.delete") : L10n.tr("pluginsPage.uninstall"), destructive: true) { controller.removeIntegration(plugin.id) } //TODOLANG
            }))
            accessory = .group([.mark("checkmark.circle.fill", SettingsColors.mint), .more(menu)])
        } else if missing.isEmpty {
            accessory = .button(L10n.tr("computerPage.install"), destructive: false, enabled: running, { controller.installIntegration(plugin) }) //TODOLANG
        } else if signIn != nil {
            accessory = .group([
                .button(expanded ? L10n.tr("hUDLabView.cancel") : L10n.tr("pluginsPage.paste.a.token"), destructive: false, enabled: true, toggle), //TODOLANG
                .primary(L10n.tr("pluginsPage.sign.in.with.browser.771"), enabled: running && signingIn == nil, { controller.browserSignIn(plugin) }) //TODOLANG
            ])
        } else {
            accessory = .button(expanded ? L10n.tr("hUDLabView.cancel") : L10n.tr("dictationPage.set.up"), destructive: false, enabled: true, toggle) //TODOLANG
        }
        var rows = [SettingsRowSpec("service.\(plugin.id)", [subtitle, installing, installed != nil, missing.count, signingIn != nil, expanded, running] as [AnyHashable], image: SettingsTheme.brand(plugin.custom ? "" : plugin.id, style.symbol, style.color), title: plugin.localizedName, subtitle: subtitle, titleLines: 1, accessory: accessory)]
        let header = rows
        rows = []
        if let signingIn {
            rows += signInRows(controller, plugin.id, signingIn, state, invalidate)
        }
        if expanded {
            for secret in plugin.secrets {
                let saved = controller.secretNames.contains(secret.name)
                rows.append(SettingsRowSpec("service.\(plugin.id).secret.\(secret.name)", saved, icon: ("key.fill", SettingsColors.amber), title: secret.name, subtitle: plugin.localizedReason(for: secret), titleLines: 1, accessory: saved ? .group([.text(L10n.tr("hUDLabView.saved")), .button(L10n.tr("modelPage.remove"), destructive: true, enabled: true, { SecretsSettingsPage.confirmRemove(secret.name, controller) })]) : .none)) //TODOLANG
                if !saved {
                    rows.append(SettingsRowSpec("service.\(plugin.id).secret.\(secret.name).input", 0, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("pluginsPage.paste.the.key"), secure: true)], [SettingsInputButton(title: L10n.tr("hUDLabView.save")) { values in //TODOLANG
                        guard let value = values.first, !value.isEmpty else { return false }
                        return controller.saveSecret(name: secret.name, value: value)
                    }])))
                }
            }
            if installed == nil {
                rows.append(SettingsRowSpec("service.\(plugin.id).install", running, title: "", accessory: .primary(L10n.tr("computerPage.install"), enabled: running, { //TODOLANG
                    controller.installIntegration(plugin)
                    state.expandedServices.remove(plugin.id)
                    invalidate()
                })))
            }
        }
        return header + SettingsRowSpec.nested(rows)
    }

    @MainActor
    private static func signInRows(_ controller: HarnessController, _ id: String, _ signIn: CLISignInSession.State, _ state: PluginsPageState, _ invalidate: @escaping () -> Void) -> [SettingsRowSpec] {
        let cancel = SettingsAccessory.button(L10n.tr("hUDLabView.cancel"), destructive: false, enabled: true, { controller.cancelBrowserSignIn(id) }) //TODOLANG
        let key = "\(signIn)"
        let progress = { (text: String) -> [SettingsRowSpec] in
            [SettingsRowSpec("service.\(id).signIn", key, title: text, titleLines: 0, accessory: .group([.spinner, cancel]))]
        }
        switch signIn {
        case .installing:
            return progress(L10n.tr("pluginsPage.installing.the.sign.in.tools.in.the.vm")) //TODOLANG
        case .starting:
            return progress(L10n.tr("pluginsPage.starting.the.sign.in")) //TODOLANG
        case .finishing:
            return progress(L10n.tr("pluginsPage.finishing.the.sign.in")) //TODOLANG
        case let .waiting(url, code):
            var rows: [SettingsRowSpec] = []
            if let code {
                rows.append(SettingsRowSpec("service.\(id).code", [code, state.copiedCode] as [AnyHashable], title: code, subtitle: L10n.tr("pluginsPage.enter.this.code.in.the.browser"), bold: true, accessory: .button(state.copiedCode ? L10n.tr("dictationHUD.copied") : L10n.tr("computerPage.copy"), destructive: false, enabled: true, { //TODOLANG
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    state.copiedCode = true
                    invalidate()
                })))
            }
            var accessories: [SettingsAccessory] = [.spinner]
            if url != nil {
                accessories.append(.button(L10n.tr("pluginsPage.open.again"), destructive: false, enabled: true, { controller.openBrowserSignInPage(id) })) //TODOLANG
            }
            accessories.append(cancel)
            rows.append(SettingsRowSpec("service.\(id).signIn", key, title: L10n.tr("pluginsPage.waiting.for.you.to.finish.in.the.browser"), titleLines: 0, accessory: .group(accessories))) //TODOLANG
            return rows
        case let .failed(message):
            return [SettingsRowSpec("service.\(id).signIn", key, icon: ("exclamationmark", SettingsColors.amber), title: message, titleLines: 0, accessory: .button(L10n.tr("pluginsPage.ok"), destructive: false, enabled: true, { controller.dismissBrowserSignIn(id) }))] //TODOLANG
        case .connected, .cancelled:
            return []
        }
    }

    @MainActor
    private static func gmailRows(_ controller: HarnessController, _ plugin: HarnessIntegration, _ state: PluginsPageState, _ invalidate: @escaping () -> Void) -> [SettingsRowSpec] {
        let installed = controller.installedIntegrations[plugin.id] != nil
        if controller.gmailAccount == nil && (state.gmailAppPassword || installed) {
            var rows = serviceRows(controller, plugin, state, invalidate)
            if !installed {
                rows.append(SettingsRowSpec("gmail.google", 0, title: "", accessory: .button(L10n.tr("pluginsPage.use.sign.in.with.google.instead"), destructive: false, enabled: true, { //TODOLANG
                    state.gmailAppPassword = false
                    invalidate()
                })))
            }
            return rows
        }
        let style = ServiceStyle.of(plugin)
        let status = gmailStatus(account: controller.gmailAccount, configured: controller.googleConfigured, signingIn: controller.gmailSigningIn, summary: plugin.localizedSummary)
        let accessory: SettingsAccessory
        if controller.gmailAccount != nil {
            accessory = .group([.mark("checkmark.circle.fill", SettingsColors.mint), .button(L10n.tr("homePage.disconnect"), destructive: true, enabled: true, { //TODOLANG
                SettingsAlert.confirm(L10n.tr("pluginsPage.disconnect.gmail"), L10n.tr("pluginsPage.the.agent.can.no.longer.read.or.send"), ok: L10n.tr("homePage.disconnect"), destructive: true) { controller.signOutGmail() } //TODOLANG
            })]) //TODOLANG
        } else if controller.gmailSigningIn {
            accessory = .group([.spinner, .button(L10n.tr("hUDLabView.cancel"), destructive: false, enabled: true, { controller.cancelGmailSignIn() })]) //TODOLANG
        } else {
            accessory = .group([
                .button(L10n.tr("pluginsPage.use.an.app.password"), destructive: false, enabled: true, { //TODOLANG
                    state.gmailAppPassword = true
                    invalidate()
                }),
                .google(enabled: controller.googleConfigured, { controller.signInGmail() })
            ])
        }
        return [SettingsRowSpec("service.gmail", [status, controller.gmailAccount != nil, controller.gmailSigningIn, controller.googleConfigured] as [AnyHashable], image: SettingsTheme.brand(plugin.id, style.symbol, style.color), title: plugin.localizedName, subtitle: status, accessory: accessory)]
    }

    @MainActor
    private static func phoneRows(_ controller: HarnessController, _ state: PluginsPageState) -> [SettingsRowSpec] {
        let provider = controller.harness?.phoneCalls.provider
        let style = ServiceStyle.of(PhoneService.integration)
        let image = SettingsTheme.brand(PhoneService.id, style.symbol, style.color)
        let price = provider.map { "\n" + $0.priceNote } ?? ""
        let busy = controller.phoneBusy
        guard controller.phoneConnected else {
            var rows = [
                SettingsRowSpec("phone", price, image: image, title: PhoneService.integration.name, subtitle: PhoneService.integration.summary + price),
                SettingsRowSpec("phone.key", busy, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("pluginsPage.api.key", L10n.argument(provider?.title ?? L10n.tr("common.provider"))), secure: true)], [SettingsInputButton(title: busy ? L10n.tr("dictationOnboardingView.checking") : L10n.tr("homePage.connect")) { values in //TODOLANG
                    guard !controller.phoneBusy, let key = values.first, !key.isEmpty else { return false }
                    controller.connectPhone(key: key)
                    return true
                }]))
            ]
            if let provider, let url = URL(string: provider.keyPage) {
                rows.append(SettingsRowSpec("phone.keyPage", provider.title, title: L10n.tr("pluginsPage.get.a.api.key", L10n.argument(provider.title)), accessory: .chevron, action: { NSWorkspace.shared.open(url) })) //TODOLANG
            }
            return rows
        }
        let title = provider?.title ?? L10n.tr("pluginsPage.the.provider") //TODOLANG
        let caller = controller.phoneFrom.map { L10n.tr("pluginsPage.calls.show", L10n.argument($0)) } ?? L10n.tr("pluginsPage.calls.come.from.s.numbers", L10n.argument(title)) //TODOLANG
        let limit = controller.phoneDailyLimit
        let today = limit == 0 ? L10n.tr("pluginsPage.calls.today", controller.phoneCallsToday) : L10n.tr("pluginsPage.of.calls.today", L10n.argument(controller.phoneCallsToday), L10n.argument(limit)) //TODOLANG
        let status = L10n.tr("pluginsPage.connected.to", L10n.argument(title), L10n.argument(caller), L10n.argument(today)) + (controller.phoneAskFirst ? L10n.tr("pluginsPage.each.call.asks.you.first") : L10n.tr("pluginsPage.calls.go.without.asking")) //TODOLANG
        let choices = Array(Set(dailyCalls + [limit]).filter { $0 > 0 }).sorted() + [0]
        var rows = [
            SettingsRowSpec("phone", status + price, image: image, title: PhoneService.integration.name, subtitle: status + price, accessory: .group([.mark("checkmark.circle.fill", SettingsColors.mint), .button(L10n.tr("homePage.disconnect"), destructive: true, enabled: true, { //TODOLANG
                SettingsAlert.confirm(L10n.tr("pluginsPage.disconnect.phone.calls"), L10n.tr("pluginsPage.the.agent.can.no.longer.place.calls.until"), ok: L10n.tr("homePage.disconnect"), destructive: true) { controller.disconnectPhone() } //TODOLANG
            })])), //TODOLANG
            SettingsRowSpec("phone.from", controller.phoneFrom ?? "", title: "", accessory: .input([SettingsField(placeholder: L10n.tr("pluginsPage.caller.id.optional.like.14155550199"), text: controller.phoneFrom ?? "")], [SettingsInputButton(title: L10n.tr("hUDLabView.save")) { values in //TODOLANG
                controller.setPhoneFrom(values.first ?? "")
                return false
            }]))
        ]
        if let provider, let url = URL(string: provider.numbersPage) {
            rows.append(SettingsRowSpec("phone.numbers", provider.title, title: L10n.tr("pluginsPage.get.a.number"), accessory: .chevron, action: { NSWorkspace.shared.open(url) })) //TODOLANG
        }
        rows.append(SettingsRowSpec("phone.ask", controller.phoneAskFirst, title: L10n.tr("pluginsPage.ask.before.each.call"), accessory: .toggle(controller.phoneAskFirst, enabled: true, { controller.setPhoneOptions(askFirst: $0) }))) //TODOLANG
        rows.append(SettingsRowSpec("phone.daily", [limit, choices] as [AnyHashable], title: L10n.tr("pluginsPage.calls.a.day"), accessory: .menu(choices.map { $0 == 0 ? L10n.tr("pluginsPage.no.limit") : L10n.argument($0) }, selected: choices.firstIndex(of: limit) ?? 0, { controller.setPhoneOptions(dailyLimit: choices[$0]) }))) //TODOLANG
        rows.append(SettingsRowSpec("phone.concurrent", controller.phoneConcurrent, title: L10n.tr("pluginsPage.at.once"), subtitle: L10n.tr("pluginsPage.at.most", L10n.argument(controller.phoneConcurrent)), accessory: .stepper(controller.phoneConcurrent, 1 ... PhoneCalls.maximumConcurrent, step: 1, { controller.setPhoneOptions(concurrentLimit: $0) }))) //TODOLANG
        rows.append(SettingsRowSpec("phone.test", 0, title: "", accessory: .input([SettingsField(placeholder: L10n.tr("pluginsPage.your.number.for.a.test.call"), text: state.testNumber, change: { state.testNumber = $0 })], [SettingsInputButton(title: L10n.tr("pluginsPage.test.call")) { values in //TODOLANG
            guard !controller.phoneBusy, let number = values.first, !number.isEmpty else { return false }
            controller.testCall(to: number)
            return false
        }])))
        return rows
    }

    @MainActor
    private static func addOns(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: PluginsPageState, _ query: String, _ select: @escaping (Section) -> Void, _ invalidate: @escaping () -> Void) {
        entries.note("addOnsNote", L10n.tr("pluginsPage.software.built.into.the.vm.s.base.image")) //TODOLANG
        let addOns = HarnessPlugins.all.filter { matches(query, $0.localizedName, $0.localizedSummary, $0.localizedDetail) }
        if addOns.isEmpty {
            empty(&entries, query)
        }
        let oldImage = (controller.paths?.imageVersion ?? 0) < GuestScripts.imageVersion
        for plugin in addOns {
            let installed = controller.installedPlugins.contains(plugin.id)
            let installing = controller.installingPlugin == plugin.id
            let progress = installed ? nil : controller.installProgress(for: plugin.id)
            let accessory: SettingsAccessory
            if installed {
                if plugin.id == HarnessPlugins.desktopId {
                    accessory = .button(L10n.tr("pluginsPage.open.desktop"), destructive: false, enabled: true, { //TODOLANG
                        controller.computerTab = .desktop
                        select(.computer)
                    })
                } else {
                    accessory = .mark("checkmark.circle.fill", SettingsColors.mint)
                }
            } else if progress != nil {
                accessory = .none
            } else if installing || controller.waitingToInstall == plugin.id {
                accessory = .group([.spinner, .text(installing ? (controller.detail.isEmpty ? L10n.tr("computerPage.installing") : controller.detail) : L10n.tr("pluginsPage.waiting.for.the.agent"))]) //TODOLANG
            } else {
                let enabled = controller.isProvisioned && controller.installingPlugin == nil && controller.waitingToInstall == nil && controller.phase != .provisioning && !oldImage
                accessory = .primary(L10n.tr("computerPage.install"), enabled: enabled, { controller.install(plugin) }) //TODOLANG
            }
            let subtitle = L10n.tr("plugins.download.summary", L10n.argument(plugin.localizedSummary), L10n.argument(plugin.localizedDetail), L10n.argument(plugin.downloadMB)) //TODOLANG
            let key: [AnyHashable] = [installed, installing, controller.waitingToInstall == plugin.id, controller.waitingToInstall == nil, oldImage, progress == nil, installing ? controller.detail : "", controller.isProvisioned, controller.installingPlugin == nil, "\(controller.phase)"]
            var rows = [SettingsRowSpec("addOn.\(plugin.id)", key, image: SettingsTheme.brand(plugin.id, plugin.symbol, addOnColor(plugin.id)), title: plugin.localizedName, subtitle: subtitle, bold: true, accessory: accessory)]
            if let progress {
                state.ticks = state.ticks || progress.isActive
                rows += installRows(plugin.id, progress, showsLog: state.showsLog, toggleLog: {
                    state.showsLog.toggle()
                    invalidate()
                }, cancel: { controller.cancelInstall() }, retry: { controller.retryInstall(plugin) })
            }
            entries.gap("addOn.\(plugin.id).gap", 8)
            entries.block(rows)
        }
    }

    static func installRows(_ id: String, _ progress: PluginInstallProgress, showsLog: Bool, failureNote: String? = nil, toggleLog: @escaping () -> Void, cancel: @escaping () -> Void, retry: @escaping () -> Void) -> [SettingsRowSpec] {
        let id = "install.\(id)"
        if progress.isActive {
            var rows: [SettingsRowSpec] = []
            if let fraction = progress.fraction {
                rows.append(SettingsRowSpec("\(id).bar", Int(fraction * 1000), title: "", accessory: .progress(fraction, SettingsColors.accent)))
            }
            let elapsed = elapsed(progress.elapsed())
            var accessories: [SettingsAccessory] = []
            if progress.fraction == nil {
                accessories.append(.spinner)
            }
            accessories.append(.text(elapsed))
            if progress.canCancel {
                accessories.append(.button(L10n.tr("hUDLabView.cancel"), destructive: false, enabled: true, cancel)) //TODOLANG
            }
            rows.append(SettingsRowSpec("\(id).status", [progress.label, progress.step, elapsed, progress.canCancel] as [AnyHashable?], title: progress.label, subtitle: progress.step, titleLines: 1, accessory: .group(accessories)))
            return rows
        }
        if progress.stage == .failed {
            var accessories: [SettingsAccessory] = [.button(L10n.tr("dictationOnboardingView.retry"), destructive: false, enabled: true, retry)] //TODOLANG
            if !progress.log.isEmpty {
                accessories.append(.button(showsLog ? L10n.tr("pluginsPage.hide.log") : L10n.tr("pluginsPage.show.log"), destructive: false, enabled: true, toggleLog)) //TODOLANG
            }
            var rows = [SettingsRowSpec("\(id).failed", [progress.label, showsLog, failureNote ?? ""] as [AnyHashable], icon: ("exclamationmark", SettingsColors.rose), title: progress.label, subtitle: failureNote, titleLines: 0, accessory: .group(accessories))]
            if showsLog {
                rows.append(SettingsRowSpec("\(id).log", progress.log, title: progress.log.joined(separator: "\n"), titleLines: 0))
            }
            return rows
        }
        if progress.stage == .cancelled {
            return [SettingsRowSpec("\(id).cancelled", progress.label, title: progress.label, accessory: .button(L10n.tr("pluginsPage.install.again"), destructive: false, enabled: true, retry))] //TODOLANG
        }
        return []
    }
}

enum PhoneService {
    static let id = "phone"
    static let integration = HarnessIntegration(id: id, name: L10n.tr("plugins.phone.name"), summary: L10n.tr("pluginsPage.calls.a.number.for.you.with.an.ai"), secrets: [], setup: "", guide: "", custom: false) //TODOLANG
}

struct ServiceStyle {
    let symbol: String
    let color: NSColor
    let category: Category

    enum Category: String, CaseIterable {
        case everyday = "Everyday"
        case productivity = "Work and productivity"
        case social = "Social networks"
        case developer = "Build and deploy"
        case custom = "Made by the agent"

        var title: String {
            switch self {
            case .everyday: return L10n.tr("pluginsPage.everyday")
            case .productivity: return L10n.tr("pluginsPage.work.and.productivity")
            case .social: return L10n.tr("pluginsPage.social.networks")
            case .developer: return L10n.tr("pluginsPage.build.and.deploy")
            case .custom: return L10n.tr("pluginsPage.made.by.the.agent")
            }
        }
    }

    static func of(_ plugin: HarnessIntegration) -> ServiceStyle {
        if plugin.custom {
            return ServiceStyle(symbol: "wand.and.stars", color: SettingsColors.mint, category: .custom)
        }
        switch plugin.id {
        case "weather": return ServiceStyle(symbol: "cloud.sun.fill", color: NSColor(red: 0.25, green: 0.70, blue: 0.95, alpha: 1), category: .everyday)
        case "phone": return ServiceStyle(symbol: "phone.fill", color: NSColor(red: 0.20, green: 0.78, blue: 0.35, alpha: 1), category: .everyday)
        case "pdf": return ServiceStyle(symbol: "doc.richtext.fill", color: SettingsColors.rose, category: .everyday)
        case "calendar": return ServiceStyle(symbol: "calendar", color: NSColor(red: 0.26, green: 0.52, blue: 0.96, alpha: 1), category: .productivity)
        case "gmail": return ServiceStyle(symbol: "envelope.fill", color: NSColor(red: 0.92, green: 0.30, blue: 0.24, alpha: 1), category: .productivity)
        case "notion": return ServiceStyle(symbol: "doc.text.fill", color: NSColor(white: 0.45, alpha: 1), category: .productivity)
        case "todoist": return ServiceStyle(symbol: "checklist", color: NSColor(red: 0.89, green: 0.27, blue: 0.20, alpha: 1), category: .productivity)
        case "linear": return ServiceStyle(symbol: "circle.lefthalf.filled", color: NSColor(red: 0.37, green: 0.42, blue: 0.82, alpha: 1), category: .productivity)
        case "slack": return ServiceStyle(symbol: "number", color: NSColor(red: 0.29, green: 0.08, blue: 0.29, alpha: 1), category: .productivity)
        case "github": return ServiceStyle(symbol: "chevron.left.forwardslash.chevron.right", color: NSColor(white: 0.25, alpha: 1), category: .developer)
        case "vercel": return ServiceStyle(symbol: "triangle.fill", color: NSColor(white: 0.1, alpha: 1), category: .developer)
        case "render": return ServiceStyle(symbol: "server.rack", color: NSColor(red: 0.27, green: 0.35, blue: 0.95, alpha: 1), category: .developer)
        case "railway": return ServiceStyle(symbol: "tram.fill", color: NSColor(red: 0.52, green: 0.30, blue: 0.85, alpha: 1), category: .developer)
        case "fly": return ServiceStyle(symbol: "paperplane.fill", color: NSColor(red: 0.49, green: 0.36, blue: 0.98, alpha: 1), category: .developer)
        case "supabase": return ServiceStyle(symbol: "cylinder.split.1x2.fill", color: NSColor(red: 0.24, green: 0.73, blue: 0.48, alpha: 1), category: .developer)
        case "tunnel": return ServiceStyle(symbol: "network", color: NSColor(red: 0.96, green: 0.51, blue: 0.13, alpha: 1), category: .developer)
        case "x": return ServiceStyle(symbol: "xmark", color: NSColor(white: 0.08, alpha: 1), category: .social)
        case "bluesky": return ServiceStyle(symbol: "bird.fill", color: NSColor(red: 0.07, green: 0.52, blue: 1.0, alpha: 1), category: .social)
        case "mastodon": return ServiceStyle(symbol: "bubble.left.and.text.bubble.right.fill", color: NSColor(red: 0.39, green: 0.39, blue: 1.0, alpha: 1), category: .social)
        case "reddit": return ServiceStyle(symbol: "text.bubble.fill", color: NSColor(red: 1.0, green: 0.27, blue: 0.0, alpha: 1), category: .social)
        case "youtube": return ServiceStyle(symbol: "play.rectangle.fill", color: NSColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1), category: .social)
        case "discord": return ServiceStyle(symbol: "gamecontroller.fill", color: NSColor(red: 0.35, green: 0.40, blue: 0.95, alpha: 1), category: .social)
        case "hackernews": return ServiceStyle(symbol: "y.square.fill", color: NSColor(red: 1.0, green: 0.40, blue: 0.0, alpha: 1), category: .social)
        default: return ServiceStyle(symbol: "puzzlepiece.extension.fill", color: SettingsColors.accent, category: .everyday)
        }
    }
}

struct AppStyle {
    let symbol: String
    let color: NSColor

    static func of(_ id: String) -> AppStyle {
        switch id {
        case "notion": return AppStyle(symbol: "doc.text.fill", color: NSColor(white: 0.35, alpha: 1))
        case "linear": return AppStyle(symbol: "circle.lefthalf.filled", color: NSColor(red: 0.37, green: 0.42, blue: 0.82, alpha: 1))
        case "todoist": return AppStyle(symbol: "checklist", color: NSColor(red: 0.89, green: 0.27, blue: 0.20, alpha: 1))
        case "airtable": return AppStyle(symbol: "tablecells.fill", color: NSColor(red: 0.99, green: 0.70, blue: 0.0, alpha: 1))
        case "monday": return AppStyle(symbol: "square.grid.3x1.below.line.grid.1x2.fill", color: NSColor(red: 1.0, green: 0.24, blue: 0.40, alpha: 1))
        case "atlassian": return AppStyle(symbol: "ticket.fill", color: NSColor(red: 0.0, green: 0.32, blue: 0.80, alpha: 1))
        case "granola": return AppStyle(symbol: "waveform.and.mic", color: NSColor(red: 0.42, green: 0.62, blue: 0.25, alpha: 1))
        case "canva": return AppStyle(symbol: "paintpalette.fill", color: NSColor(red: 0.0, green: 0.77, blue: 0.80, alpha: 1))
        case "figma": return AppStyle(symbol: "pencil.and.outline", color: NSColor(red: 0.95, green: 0.31, blue: 0.11, alpha: 1))
        case "intercom": return AppStyle(symbol: "bubble.left.and.bubble.right.fill", color: NSColor(red: 0.12, green: 0.45, blue: 0.95, alpha: 1))
        case "stripe": return AppStyle(symbol: "creditcard.fill", color: NSColor(red: 0.39, green: 0.36, blue: 1.0, alpha: 1))
        case "paypal": return AppStyle(symbol: "dollarsign.circle.fill", color: NSColor(red: 0.0, green: 0.19, blue: 0.53, alpha: 1))
        case "vercel": return AppStyle(symbol: "triangle.fill", color: NSColor(white: 0.12, alpha: 1))
        case "supabase": return AppStyle(symbol: "cylinder.split.1x2.fill", color: NSColor(red: 0.24, green: 0.73, blue: 0.48, alpha: 1))
        case "sentry": return AppStyle(symbol: "ant.fill", color: NSColor(red: 0.21, green: 0.16, blue: 0.33, alpha: 1))
        case "cloudflare": return AppStyle(symbol: "cloud.fill", color: NSColor(red: 0.96, green: 0.51, blue: 0.13, alpha: 1))
        case "webflow": return AppStyle(symbol: "globe", color: NSColor(red: 0.26, green: 0.33, blue: 0.98, alpha: 1))
        case "huggingface": return AppStyle(symbol: "face.smiling.inverse", color: NSColor(red: 1.0, green: 0.76, blue: 0.0, alpha: 1))
        case "blender": return AppStyle(symbol: "cube.transparent.fill", color: NSColor(red: 0.92, green: 0.46, blue: 0.0, alpha: 1))
        case "files": return AppStyle(symbol: "folder.fill", color: NSColor(red: 0.25, green: 0.60, blue: 0.98, alpha: 1))
        case "playwright": return AppStyle(symbol: "safari.fill", color: NSColor(red: 0.18, green: 0.68, blue: 0.40, alpha: 1))
        default: return AppStyle(symbol: "app.connected.to.app.below.fill", color: SettingsColors.violet)
        }
    }
}

enum AddonItem: Swift.Identifiable {
    case vm(HarnessPlugin)
    case service(HarnessIntegration)
    case app(MacMCPServer)

    var id: String {
        switch self {
        case let .vm(plugin): return plugin.id
        case let .service(plugin): return plugin.id
        case let .app(server): return server.id
        }
    }

    var name: String {
        switch self {
        case let .vm(plugin): return plugin.localizedName
        case let .service(plugin): return plugin.localizedName
        case let .app(server): return server.localizedName
        }
    }

    var summary: String {
        switch self {
        case let .vm(plugin): return plugin.localizedSummary
        case let .service(plugin): return plugin.localizedSummary
        case let .app(server):
            let hint = server.localizedSetupHint
            var first = ""
            hint.enumerateSubstrings(in: hint.startIndex..<hint.endIndex, options: .bySentences) { sentence, _, _, stop in
                first = sentence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                stop = true
            }
            return first.isEmpty ? server.commandLine : first
        }
    }

    var place: (title: String, symbol: String) {
        switch self {
        case .vm, .service: return (L10n.tr("pluginsPage.in.the.vm"), "shippingbox.fill")
        case let .app(server): return server.isRemote && !server.isInLocalApp ? (L10n.tr("pluginsPage.online"), "globe") : (L10n.tr("pluginsPage.on.this.mac"), "laptopcomputer")
        }
    }

    var style: (symbol: String, color: NSColor) {
        switch self {
        case let .vm(plugin): return (plugin.symbol, SettingsColors.violet)
        case let .service(plugin):
            let style = ServiceStyle.of(plugin)
            return (style.symbol, style.color)
        case let .app(server):
            if server.id == "xcode" {
                return ("hammer.fill", NSColor(red: 0.13, green: 0.47, blue: 0.95, alpha: 1))
            }
            let style = AppStyle.of(server.id)
            return (style.symbol, style.color)
        }
    }
}

enum AddonPreferences {
    static let profilesKey = "addonProfiles"
    static let hiddenKey = "addonRecommendationsHidden"

    static func decode(_ value: String) -> [String] {
        return value.split(separator: ",").map(String.init).filter { AddonProfiles.profile($0) != nil }
    }
}

@MainActor
extension HarnessController {
    func addonItem(_ id: String) -> AddonItem? {
        if let server = mcpPresets.first(where: { $0.id == id }) {
            return .app(server)
        }
        if let plugin = HarnessPlugins.plugin(id: id) {
            return .vm(plugin)
        }
        if let plugin = integrations.first(where: { $0.id == id }) {
            return .service(plugin)
        }
        return nil
    }

    func isAddonInstalled(_ item: AddonItem) -> Bool {
        switch item {
        case let .vm(plugin): return installedPlugins.contains(plugin.id)
        case let .service(plugin): return installedIntegrations[plugin.id] != nil
        case let .app(server): return mcpServers.contains { $0.id == server.id && $0.enabled && mcpErrors[$0.id] == nil }
        }
    }

    func isAddonBusy(_ item: AddonItem) -> Bool {
        switch item {
        case let .vm(plugin): return installingPlugin == plugin.id || waitingToInstall == plugin.id || queuedAddons.contains(plugin.id)
        case let .service(plugin): return installingIntegrations.contains(plugin.id)
        case let .app(server): return mcpLoading.contains(server.id) || mcpSigningIn.contains(server.id)
        }
    }

    func addonNeedsSetup(_ item: AddonItem) -> Bool {
        guard case let .service(plugin) = item else { return false }
        return plugin.secrets.contains { !secretNames.contains($0.name) }
    }

    func addonBlocked(_ item: AddonItem) -> String? {
        switch item {
        case .vm:
            return isProvisioned ? nil : L10n.tr("pluginsPage.set.up.the.vm.first") //TODOLANG
        case .service:
            return isRunning ? nil : L10n.tr("pluginsPage.start.the.agent.first") //TODOLANG
        case .app:
            return nil
        }
    }

    func installAddon(_ item: AddonItem) {
        switch item {
        case let .vm(plugin):
            guard !installedPlugins.contains(plugin.id), !queuedAddons.contains(plugin.id) else { return }
            if installingPlugin == nil && waitingToInstall == nil {
                install(plugin)
                return
            }
            queuedAddons.append(plugin.id)
            Task { @MainActor in
                while self.installingPlugin != nil || self.waitingToInstall != nil {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
                self.queuedAddons.removeAll { $0 == plugin.id }
                self.install(plugin)
            }
        case let .service(plugin):
            installIntegration(plugin)
        case let .app(server):
            connectApp(server)
        }
    }
}

extension HarnessController {
    func installProgress(for id: String) -> PluginInstallProgress? {
        guard let progress = pluginProgress, progress.plugin == id, progress.stage != .done else {
            return nil
        }
        return progress
    }
}

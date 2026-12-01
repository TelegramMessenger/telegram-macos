import AppKit
import HarnessCore
import TGUIKit

final class ModelPageState {
    var expanded: String?
    var showsAll = false
    var working: Set<String> = []
    var errors: [String: String] = [:]
    var name = ""
    var address = ""
    var model = ""
    var key = ""
}

enum ModelSettingsPage {
    static func ordered(_ accounts: [Harness.ModelAccount]) -> [Harness.ModelAccount] {
        func use(_ account: Harness.ModelAccount) -> Int {
            account.active ? 0 : account.connected ? 1 : 2
        }
        func kind(_ provider: LLMProvider) -> Int {
            provider.signIn ? 0 : provider.isLocal ? 2 : provider.isCustom ? 3 : 1
        }
        return accounts.enumerated().sorted { left, right in
            (use(left.element), kind(left.element.provider), left.offset) < (use(right.element), kind(right.element.provider), right.offset)
        }.map(\.element)
    }

    @MainActor
    static func build(_ entries: inout SettingsEntries, _ controller: HarnessController, _ state: ModelPageState, _ invalidate: @escaping () -> Void) {
        entries.header(L10n.tr("homePage.model"), L10n.tr("modelPage.the.ai.the.agent.thinks.with.and.how")) //TODOLANG
        entries.caption("accountsCaption", L10n.tr("modelPage.accounts.caption")) //TODOLANG
        let accounts = ordered(controller.accounts)
        let recommends = !controller.accounts.contains { $0.connected || $0.active }
        var rows: [(String, AnyHashable, (String, NSColor), String, String, SettingsAccessory)] = []
        var hidden: [String] = []
        for account in accounts {
            let provider = account.provider
            let pinned = account.active || account.connected || state.expanded == provider.id || state.working.contains(provider.id) || state.errors[provider.id] != nil
            if !recommends, !state.showsAll, !pinned {
                hidden.append(provider.title)
                continue
            }
            let recommended = recommends && provider.signIn
            let title = recommended ? L10n.tr("modelPage.recommended", L10n.argument(provider.title)) : provider.title //TODOLANG
            let subtitle = recommended ? L10n.tr("modelPage.the.easiest.start.use.your.chatgpt.plus.or") : subtitle(account) //TODOLANG
            let key: [AnyHashable] = [account.active, account.connected, account.model, account.detail, state.expanded == provider.id, state.working.contains(provider.id), recommended]
            rows.append((provider.id, key, style(provider), title, subtitle, accessory(account, controller, state, invalidate)))
            if state.expanded == provider.id {
                for (index, form) in forms(account, controller, state, invalidate).enumerated() {
                    rows.append(("\(provider.id).form.\(index)", form.0, ("", .clear), "", "", form.1))
                }
            }
        }
        let folds = !recommends && (state.showsAll || !hidden.isEmpty)
        let total = rows.count + (folds ? 1 : 0)
        for (index, row) in rows.enumerated() {
            let position = SettingsPosition.of(index, in: total)
            if row.2.0.isEmpty {
                entries.row(row.0, row.1, title: row.3, accessory: row.5, position: position)
            } else {
                entries.row(row.0, row.1, icon: row.2, title: row.3, subtitle: row.4, accessory: row.5, position: position)
            }
        }
        if folds {
            let shown = state.showsAll
            entries.row("moreAccounts", [shown, hidden] as [AnyHashable], icon: (shown ? "chevron.up" : "plus", .systemGray), title: shown ? L10n.tr("modelPage.show.fewer") : L10n.tr("modelPage.add.another.account"), subtitle: shown ? nil : hidden.joined(separator: ", "), titleLines: 1, position: SettingsPosition.of(rows.count, in: total), action: { //TODOLANG
                state.showsAll = !shown
                invalidate()
            })
        }
        for (id, error) in state.errors.sorted(by: { $0.key < $1.key }) {
            entries.error("error.\(id)", error)
        }
        entries.note("accountsNote", L10n.tr("modelPage.connect.as.many.as.you.like.and.switch")) //TODOLANG

        if controller.hasModelKey {
            entries.caption("modelCaption", L10n.tr("homePage.model")) //TODOLANG
            var models: [SettingsRowSpec] = []
            if controller.models.isEmpty {
                var buttons = [SettingsInputButton(title: L10n.tr("modelPage.reload")) { _ in controller.loadModels(); return true }] //TODOLANG
                if let suggestion = controller.modelAddressSuggestion {
                    buttons.insert(SettingsInputButton(title: L10n.tr("modelPage.use.this.address")) { _ in controller.useModelAddress(suggestion.address); return true }, at: 0) //TODOLANG
                }
                models.append(.init("model", [controller.modelsError, controller.modelAddressSuggestion?.address] as [AnyHashable?], title: L10n.tr("homePage.model"), subtitle: controller.modelAddressSuggestion?.message ?? controller.modelsError ?? L10n.tr("modelPage.loading"), accessory: .buttons(buttons))) //TODOLANG
            } else {
                models.append(modelRow("model", title: L10n.tr("homePage.model"), selected: controller.model, controller: controller, choose: controller.chooseModel)) //TODOLANG
            }
            models.append(.init("speed", controller.autoSpeed, title: L10n.tr("modelPage.automatic.speed"), subtitle: controller.autoSpeed ? L10n.tr("modelPage.short.questions.get.a.quick.answer.with.less") : L10n.tr("modelPage.every.message.uses.the.model.above.with.its"), accessory: .toggle(controller.autoSpeed, enabled: true, { controller.setSpeed(auto: $0) }))) //TODOLANG
            if controller.provider == "chatgpt" {
                models.append(.init("priority", controller.priority, title: L10n.tr("modelPage.priority.speed"), subtitle: controller.priority ? L10n.tr("modelPage.every.step.runs.about.a.quarter.faster.it") : L10n.tr("modelPage.steps.run.at.the.plan.s.normal.speed"), accessory: .toggle(controller.priority, enabled: true, { controller.setPriority($0) }))) //TODOLANG
            }
            if !controller.models.isEmpty {
                models.append(modelRow("fastModel", title: L10n.tr("modelPage.fast.model"), selected: controller.fastModel, fallbackTitle: L10n.tr("modelPage.same.as.main.model"), controller: controller, choose: { controller.setSpeed(fastModel: $0) })) //TODOLANG
            }
            entries.block(models)
            entries.note("modelNote", L10n.tr("modelPage.a.new.model.applies.right.away.and.the")) //TODOLANG
        }

        entries.caption("behaviorCaption", L10n.tr("modelPage.behavior")) //TODOLANG
        entries.row("internet", controller.internet, icon: (controller.internet ? "globe" : "network.slash", SettingsColors.accent), title: L10n.tr("modelPage.internet.access"), subtitle: controller.internet ? L10n.tr("modelPage.the.agent.can.browse.and.download.inside.its") : L10n.tr("modelPage.the.vm.has.no.network.it.only.reaches"), accessory: .toggle(controller.internet, enabled: true, { controller.setInternet($0) }), position: .first) //TODOLANG
        entries.row("autoApprove", controller.autoApprove, icon: ("bolt.fill", SettingsColors.amber), title: L10n.tr("modelPage.run.commands.without.asking"), subtitle: controller.autoApprove ? L10n.tr("modelPage.any.command.runs.inside.the.vm.without.a") : L10n.tr("modelPage.risky.commands.wait.for.approval.and.time.out"), accessory: .toggle(controller.autoApprove, enabled: true, { controller.setAutoApprove($0) }), position: .inner) //TODOLANG
        entries.row("reviewReports", controller.reviewReports, icon: ("checkmark.seal.fill", SettingsColors.mint), title: L10n.tr("modelPage.review.background.reports"), subtitle: controller.reviewReports ? L10n.tr("modelPage.a.second.agent.checks.each.report.against.what") : L10n.tr("modelPage.reports.go.to.telegram.as.the.agent.writes"), accessory: .toggle(controller.reviewReports, enabled: true, { controller.setReviewReports($0) }), position: .inner) //TODOLANG
        let limits = Array(Set([UsageCounter.unlimited, 200, 500, 1000, 2000, 5000, controller.dailyLimit])).sorted()
        let over = controller.dailyLimit != UsageCounter.unlimited && controller.requestsToday >= controller.dailyLimit
        entries.row("dailyLimit", [controller.dailyLimit, controller.requestsToday], icon: ("gauge.with.dots.needle.67percent", over ? SettingsColors.rose : SettingsColors.violet), title: L10n.tr("modelPage.daily.ai.requests"), subtitle: L10n.tr("modelPage.used.today.resets.at.midnight", L10n.argument(controller.requestsToday)), accessory: .menu(limits.map { $0 == UsageCounter.unlimited ? L10n.tr("modelPage.unlimited") : $0.formatted() }, selected: limits.firstIndex(of: controller.dailyLimit) ?? 0, { controller.setDailyLimit(limits[$0]) }), position: .last) //TODOLANG
    }

    @MainActor
    private static func modelRow(_ id: String, title: String, selected: String, fallbackTitle: String? = nil, controller: HarnessController, choose: @escaping (String) -> Void) -> SettingsRowSpec {
        let provider = controller.provider
        let models = controller.models
        let value = selected.isEmpty ? fallbackTitle ?? L10n.tr("modelPage.choose.a.model") : selected //TODOLANG
        return .init(id, [provider, selected, models] as [AnyHashable], title: title, titleLines: 1, accessory: .group([.text(value), .chevron]), action: {
            guard controller.provider == provider else { return }
            let options = ([selected] + models).filter { !$0.isEmpty }.map { SettingsPickerController.Option(id: $0, title: $0) }
            let fallback = fallbackTitle.map { [SettingsPickerController.Option(id: "", title: $0)] } ?? []
            let copy = SettingsPickerController.Copy(
                searchPlaceholder: L10n.tr("modelPage.search.models"), //TODOLANG
                emptyTitle: L10n.tr("modelPage.no.models.found"), //TODOLANG
                emptySubtitle: L10n.tr("modelPage.try.a.shorter.model.name.or.search.by") //TODOLANG
            )
            let picker = SettingsPickerController(title: title, options: fallback + options, selectedID: selected, copy: copy) { model in
                guard controller.provider == provider else { return }
                choose(model)
            }
            showModal(with: picker, for: SettingsWindow.present())
        })
    }

    private static func style(_ provider: LLMProvider) -> (String, NSColor) {
        switch provider.id {
        case "chatgpt": return ("bubble.left.and.text.bubble.right.fill", NSColor(red: 0.06, green: 0.64, blue: 0.50, alpha: 1))
        case "openrouter": return ("arrow.triangle.branch", SettingsColors.violet)
        case "anthropic": return ("sparkle", NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1))
        case "openai": return ("circle.hexagongrid.fill", NSColor(white: 0.2, alpha: 1))
        case "xai": return ("xmark", NSColor(white: 0.35, alpha: 1))
        case "ollama-cloud": return ("cloud.fill", NSColor(red: 0.35, green: 0.55, blue: 0.75, alpha: 1))
        case "ollama": return ("desktopcomputer", NSColor(red: 0.35, green: 0.55, blue: 0.75, alpha: 1))
        case "lmstudio": return ("laptopcomputer", NSColor(red: 0.45, green: 0.40, blue: 0.85, alpha: 1))
        case LLMProviders.omniRouteId: return ("point.3.connected.trianglepath.dotted", NSColor(red: 0.95, green: 0.45, blue: 0.20, alpha: 1))
        case _ where provider.isCustom: return ("server.rack", NSColor(red: 0.30, green: 0.50, blue: 0.62, alpha: 1))
        default: return ("sparkles", SettingsColors.accent)
        }
    }

    private static func subtitle(_ account: Harness.ModelAccount) -> String {
        let provider = account.provider
        if account.active, !account.connected {
            if provider.signIn {
                return account.detail.map { L10n.tr("modelPage.signed.out.sign.in.again.to.bring.the", L10n.argument($0)) } ?? L10n.tr("modelPage.chosen.but.not.signed.in.yet.sign.in") //TODOLANG
            }
            return L10n.tr("modelPage.chosen.but.its.api.key.is.missing.add") //TODOLANG
        }
        if account.active {
            return [L10n.tr("modelPage.in.use"), account.model, account.detail].compactMap { $0 }.joined(separator: " · ") //TODOLANG
        }
        if account.connected {
            return [L10n.tr("homePage.connected"), account.detail ?? account.model].compactMap { $0 }.joined(separator: " · ") //TODOLANG
        }
        if provider.signIn {
            return L10n.tr("modelPage.use.your.plus.or.pro.plan.no.api") //TODOLANG
        }
        if provider.isLocal {
            return L10n.tr("modelPage.a.model.running.on.this.mac.nothing.leaves") //TODOLANG
        }
        if provider.id == LLMProviders.omniRouteId {
            return L10n.tr("modelPage.one.gateway.to.many.ai.providers.running.on") //TODOLANG
        }
        if provider.isCustom {
            return L10n.tr("modelPage.any.openai.compatible.api.vllm.litellm.groq.together") //TODOLANG
        }
        return L10n.tr("modelPage.pay.as.you.go.with.an.api.key") //TODOLANG
    }

    @MainActor
    private static func toggle(_ account: Harness.ModelAccount, _ state: ModelPageState, _ invalidate: () -> Void) {
        let provider = account.provider
        state.expanded = state.expanded == provider.id ? nil : provider.id
        state.address = provider.baseURL
        state.name = account.connected && provider.isCustom ? provider.title : (provider.id == LLMProviders.omniRouteId ? LLMProviders.omniRouteName : "")
        state.model = provider.isCustom ? (account.model ?? provider.defaultModel) : ""
        state.key = ""
        state.errors[provider.id] = nil
        invalidate()
    }

    @MainActor
    private static func run(_ id: String, _ controller: HarnessController, _ state: ModelPageState, _ invalidate: @escaping () -> Void, _ action: (@escaping (String?) -> Void) -> Void) {
        state.working.insert(id)
        state.errors[id] = nil
        invalidate()
        action { message in
            state.working.remove(id)
            state.errors[id] = message
            controller.refreshAccounts()
            invalidate()
        }
    }

    @MainActor
    private static func accessory(_ account: Harness.ModelAccount, _ controller: HarnessController, _ state: ModelPageState, _ invalidate: @escaping () -> Void) -> SettingsAccessory {
        let provider = account.provider
        let open = state.expanded == provider.id
        if state.working.contains(provider.id) {
            return .spinner
        }
        if account.active, account.connected || provider.isCustom || provider.isLocal {
            if provider.isCustom {
                return .button(open ? L10n.tr("hUDLabView.cancel") : L10n.tr("modelPage.edit"), destructive: false, enabled: true, { toggle(account, state, invalidate) }) //TODOLANG
            }
            return .mark("checkmark.circle.fill", SettingsColors.mint)
        }
        if account.connected && !provider.isLocal {
            var buttons = [SettingsInputButton(title: L10n.tr("modelPage.use")) { _ in //TODOLANG
                run(provider.id, controller, state, invalidate) { controller.useAccount(provider, completion: $0) }
                return true
            }]
            if provider.isCustom {
                buttons.append(SettingsInputButton(title: open ? L10n.tr("hUDLabView.cancel") : L10n.tr("modelPage.edit")) { _ in toggle(account, state, invalidate); return true }) //TODOLANG
            }
            buttons.append(SettingsInputButton(title: L10n.tr("modelPage.remove"), destructive: true) { _ in //TODOLANG
                SettingsAlert.confirm(L10n.tr("modelPage.remove.652", L10n.argument(provider.title)), L10n.tr("modelPage.the.agent.can.t.use.this.account.until"), ok: L10n.tr("modelPage.remove"), destructive: true) { controller.removeAccount(provider.id) } //TODOLANG
                return true
            })
            return .buttons(buttons)
        }
        if provider.signIn {
            return .button(L10n.tr("homePage.sign.in"), destructive: false, enabled: true, { //TODOLANG
                run(provider.id, controller, state, invalidate) { controller.useAccount(provider, completion: $0) }
            })
        }
        let title = open ? L10n.tr("hUDLabView.cancel") : (provider.isLocal ? (account.connected ? L10n.tr("modelPage.use") : L10n.tr("dictationPage.set.up")) : provider.isCustom ? L10n.tr("memoryPage.add") : L10n.tr("modelPage.add.key")) //TODOLANG
        return .button(title, destructive: false, enabled: true, { toggle(account, state, invalidate) })
    }

    @MainActor
    private static func forms(_ account: Harness.ModelAccount, _ controller: HarnessController, _ state: ModelPageState, _ invalidate: @escaping () -> Void) -> [(AnyHashable, SettingsAccessory)] {
        let provider = account.provider
        let link: [SettingsInputButton] = URL(string: provider.keyPage).map { url in
            [SettingsInputButton(title: provider.isLocal ? L10n.tr("modelPage.get", L10n.argument(provider.title.replacingOccurrences(of: " (local)", with: ""))) : provider.isCustom ? L10n.tr("modelPage.get", L10n.argument(LLMProviders.omniRouteName)) : L10n.tr("modelPage.get.a.key"), submits: false) { _ in //TODOLANG
                NSWorkspace.shared.open(url)
                return false
            }]
        } ?? []
        if provider.isCustom {
            let first: SettingsAccessory = .input([
                SettingsField(placeholder: L10n.tr("modelPage.name.optional"), width: 200, text: state.name, change: { state.name = $0 }), //TODOLANG
                SettingsField(placeholder: L10n.tr("modelPage.address.like.https.api.example.com.v1"), text: state.address, change: { state.address = $0 }) //TODOLANG
            ], [])
            let second: SettingsAccessory = .input([
                SettingsField(placeholder: L10n.tr("modelPage.model.empty.picks.the.first"), width: 200, text: state.model, change: { state.model = $0 }), //TODOLANG
                SettingsField(placeholder: account.connected ? L10n.tr("modelPage.api.key.empty.keeps.the.saved.one") : L10n.tr("modelPage.apiKey.optional"), secure: true, text: state.key, change: { state.key = $0 }) //TODOLANG
            ], (provider.keyPage.isEmpty ? [] : link) + [SettingsInputButton(title: L10n.tr("modelPage.check.connect")) { _ in //TODOLANG
                guard !state.working.contains(provider.id), !state.address.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
                let name = state.name, address = state.address, model = state.model, key = state.key
                run(provider.id, controller, state, invalidate) { done in
                    controller.saveCustom(id: provider.id, name: name, baseURL: address, model: model, key: key) { message in
                        if message == nil {
                            state.key = ""
                            state.expanded = nil
                            controller.message = L10n.tr("modelPage.now.using", L10n.argument(name.isEmpty ? (URL(string: address)?.host ?? L10n.tr("model.endpoint.fallback")) : name)) //TODOLANG
                            controller.loadModels()
                        }
                        done(message)
                    }
                }
                return false
            }])
            return [("custom.1", first), ("custom.2", second)]
        }
        let field = provider.isLocal ? SettingsField(placeholder: L10n.tr("modelPage.address"), text: state.address, change: { state.address = $0 }) : SettingsField(placeholder: L10n.tr("modelPage.paste.your.api.key", L10n.argument(provider.title)), secure: true, text: state.key, change: { state.key = $0 }) //TODOLANG
        let connect = SettingsInputButton(title: provider.isLocal ? L10n.tr("homePage.connect") : L10n.tr("modelPage.check.connect")) { values in //TODOLANG
            let value = values.first ?? ""
            guard !state.working.contains(provider.id), !value.isEmpty else { return false }
            let key = provider.isLocal ? "" : value
            let address = provider.isLocal ? value : ""
            run(provider.id, controller, state, invalidate) { done in
                controller.saveCredentials(provider: provider, key: key, baseURL: address) { message in
                    if message == nil {
                        state.key = ""
                        state.expanded = nil
                        controller.message = L10n.tr("harnessController.now.using", L10n.argument(provider.title)) //TODOLANG
                        controller.loadModels()
                    }
                    done(message)
                }
            }
            return false
        }
        return [("key", .input([field], link + [connect]))]
    }
}

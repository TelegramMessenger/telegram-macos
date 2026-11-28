import Localization
import Cocoa
import AlertsUI
import GeneralRows
import InputDataUI
import ImageDecodeXPC
import LockdownMode
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private enum PrivacyLockdownText {
    static let footer = "Lockdown Mode is an extreme, optional protection for people who might be personally targeted by sophisticated digital attacks. Choose how Telegram handles the content and actions below." //TODOLANG
    static let rulesTitle = "Rules" //TODOLANG
    static let rulesFooter = "Rules apply only while Lockdown Mode is on. Ask requires drag confirmation; Never blocks the action. Reopen pages to apply browser changes. Allowing rare image formats requires restarting Telegram." //TODOLANG
    static let enableTitle = strings().lockdownSettingsControllerEnableTitle
    static let enableInfo = """
    Messages & media: You choose whether unfamiliar chats and media open freely, ask first or stay blocked. Automatic downloads and playback are limited by default.

    Links & web: Links, mini apps and widgets ask by default. Incoming link previews, automatic Instant View loading and payment pages are blocked by default. Web content uses WebKit's Lockdown Mode by default.

    Files: By default, risky files require confirmation before downloading and again before opening, and executables and disguised files can only be revealed in Finder. Images use a restricted set of formats by default.

    Calls & privacy: optional, below.

    AI agent: By default, it can only read, every action asks you first, nothing it doesn't see from you starts it, its computer goes offline, and its replies are plain text.
    """ //TODOLANG
    static let enableOk = strings().lockdownSettingsControllerEnableOk
    static let contactsOption = strings().lockdownSettingsControllerContactsOption
    static let introTitle = strings().lockdownSettingsControllerIntroTitle
    static let introText = strings().lockdownSettingsControllerIntroText
    static let mediaTitle = "Control unfamiliar chats and media" //TODOLANG
    static let mediaText = "By default, unfamiliar chats ask first and media previews and stickers stay hidden until you choose to reveal them. Choose separate rules for chats, bots and automatic media." //TODOLANG
    static let webTitle = strings().lockdownSettingsControllerWebTitle
    static let webText = "Choose rules for links, mini apps, widgets, web embeds and payments. Advanced browser features are limited by default." //TODOLANG
    static let filesTitle = strings().lockdownSettingsControllerFilesTitle
    static let filesText = "Risky downloads and files ask by default. Choose whether to allow them, ask first or block them. Rare image formats stay blocked by default." //TODOLANG
    static let contactsTitle = strings().lockdownSettingsControllerContactsTitle
    static let contactsText = strings().lockdownSettingsControllerContactsText
    static let contactsManual = strings().lockdownSettingsControllerContactsManual
    static let introFooter = "It takes effect right away. Allowing rare image formats requires restarting Telegram after they have been blocked." //TODOLANG
    static let cancel = strings().lockdownSettingsControllerCancel
    static let disableTitle = strings().lockdownSettingsControllerDisableTitle
    static let disableInfo = "Media, links, files and the AI agent go back to your normal settings. Your Lockdown rules are kept for next time. Privacy settings you changed stay as they are. Rare image formats come back the next time you open Telegram." //TODOLANG
    static let disableOk = strings().lockdownSettingsControllerDisableOk
}

private let lockdownEnabled = InputDataIdentifier("lockdown_enabled")
private let contactsOnlyPrivacy = InputDataIdentifier("lockdown_contacts_only_privacy")

private struct LockdownPreviousPrivacy: Codable {
    var callsEveryone: Bool
    var invitesEveryone: Bool
    var nonContactChats: GlobalPrivacySettings.NonContactChatsPrivacy

    static let key = "lockdown_previous_privacy"

    static func load() -> LockdownPreviousPrivacy? {
        return UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(LockdownPreviousPrivacy.self, from: $0) }
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: LockdownPreviousPrivacy.key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

private func isEveryone(_ settings: SelectivePrivacySettings) -> Bool {
    if case .enableEveryone = settings {
        return true
    }
    return false
}

private func isContactsOnly(_ privacy: AccountPrivacySettings) -> Bool {
    return !isEveryone(privacy.voiceCalls) && !isEveryone(privacy.groupInvitations) && privacy.globalSettings.nonContactChatsPrivacy != .everybody
}

private func contactsOnly(_ settings: SelectivePrivacySettings) -> SelectivePrivacySettings {
    if case let .enableEveryone(disableFor) = settings {
        return .enableContacts(enableFor: [:], disableFor: disableFor, enableForPremium: false, enableForBots: false)
    }
    return settings
}

private func everyone(_ settings: SelectivePrivacySettings) -> SelectivePrivacySettings {
    if case let .enableContacts(_, disableFor, _, _) = settings {
        return .enableEveryone(disableFor: disableFor)
    }
    return settings
}

private func applyContactsOnly(_ enable: Bool, privacy: AccountPrivacySettings, context: any AccountContextProtocol, completed: @escaping (AccountPrivacySettings?) -> Void) {
    let engine = context.engine.privacy
    let calls: SelectivePrivacySettings
    let invites: SelectivePrivacySettings
    let nonContact: GlobalPrivacySettings.NonContactChatsPrivacy
    if enable {
        LockdownPreviousPrivacy(callsEveryone: isEveryone(privacy.voiceCalls), invitesEveryone: isEveryone(privacy.groupInvitations), nonContactChats: privacy.globalSettings.nonContactChatsPrivacy).save()
        calls = contactsOnly(privacy.voiceCalls)
        invites = contactsOnly(privacy.groupInvitations)
        nonContact = privacy.globalSettings.nonContactChatsPrivacy == .everybody ? .requirePremium : privacy.globalSettings.nonContactChatsPrivacy
    } else {
        guard let previous = LockdownPreviousPrivacy.load() else {
            completed(nil)
            return
        }
        calls = previous.callsEveryone ? everyone(privacy.voiceCalls) : privacy.voiceCalls
        invites = previous.invitesEveryone ? everyone(privacy.groupInvitations) : privacy.groupInvitations
        nonContact = previous.nonContactChats
        LockdownPreviousPrivacy.clear()
    }
    let update = combineLatest(engine.updateSelectiveAccountPrivacySettings(type: .voiceCalls, settings: calls), engine.updateSelectiveAccountPrivacySettings(type: .groupInvitations, settings: invites), engine.updateNonContactChatsPrivacy(value: nonContact) |> map { _ in } |> then(.single(Void()))) |> take(1) |> mapToSignal { _ in engine.requestAccountPrivacySettings() |> take(1) } |> deliverOnMainQueue
    _ = showModalProgress(signal: update, for: context.window).start(next: { privacy in
        completed(privacy)
    })
}

private extension LockdownMode.Rule {
    var title: String {
        switch self {
        case .allow:
            return "Allow" //TODOLANG
        case .ask:
            return "Ask" //TODOLANG
        case .never:
            return "Never" //TODOLANG
        }
    }
}

private extension LockdownMode.Category {
    var title: String {
        switch self {
        case .nonContactChats:
            return "Chats from non-contacts" //TODOLANG
        case .bots:
            return "Bot chats" //TODOLANG
        case .media:
            return "Media previews and stickers" //TODOLANG
        case .automaticMedia:
            return "Automatic media" //TODOLANG
        case .riskyFiles:
            return "Risky files" //TODOLANG
        case .links:
            return "Links and browser" //TODOLANG
        case .miniApps:
            return "Mini apps, games and widgets" //TODOLANG
        case .webEmbeds:
            return "Web embeds" //TODOLANG
        case .webPayments:
            return "Web payments" //TODOLANG
        case .advancedWebFeatures:
            return "Advanced web features" //TODOLANG
        case .rareImageFormats:
            return "Rare image formats" //TODOLANG
        case .destructiveActions:
            return "Destructive actions" //TODOLANG
        case .assistant:
            return "AI assistant" //TODOLANG
        }
    }

    var subtitle: String {
        switch self {
        case .nonContactChats:
            return "Opening private chats outside your contacts" //TODOLANG
        case .bots:
            return "Opening private chats with bots" //TODOLANG
        case .media:
            return "Content from people outside your contacts" //TODOLANG
        case .automaticMedia:
            return "Downloads and playback, except photos from contacts or yourself" //TODOLANG
        case .riskyFiles:
            return "Downloads and opening risky files, including mini app downloads" //TODOLANG
        case .links:
            return "Opening links, Instant View and browser navigation" //TODOLANG
        case .miniApps:
            return "Interactive apps, games and chat widgets" //TODOLANG
        case .webEmbeds:
            return "Embedded pages and videos inside Instant View" //TODOLANG
        case .webPayments:
            return "Payment pages opened inside Telegram" //TODOLANG
        case .advancedWebFeatures:
            return "Standard browser features and saved website data" //TODOLANG
        case .rareImageFormats:
            return "Allowing more formats requires restarting Telegram" //TODOLANG
        case .destructiveActions:
            return "Deleting messages and clearing chat history" //TODOLANG
        case .assistant:
            return "Agent access, actions and automatic activity" //TODOLANG
        }
    }
}

private struct State: Equatable {
    var enabled = LockdownMode.isEnabled
    var rules = LockdownMode.Category.allCases.map { LockdownMode.rule(for: $0) }
    var privacy: AccountPrivacySettings?
}

private final class Arguments {
    let toggleEnabled: () -> Void
    let setRule: (LockdownMode.Rule, LockdownMode.Category) -> Void
    let toggleContactsOnly: () -> Void

    init(toggleEnabled: @escaping () -> Void, setRule: @escaping (LockdownMode.Rule, LockdownMode.Category) -> Void, toggleContactsOnly: @escaping () -> Void) {
        self.toggleEnabled = toggleEnabled
        self.setRule = setRule
        self.toggleContactsOnly = toggleContactsOnly
    }
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries: [InputDataEntry] = []
    var sectionId: Int32 = 0
    var index: Int32 = 0

    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: lockdownEnabled, data: .init(name: PrivacyLockdownText.introTitle, color: theme.colors.text, type: .switchable(state.enabled), viewType: .singleItem, action: arguments.toggleEnabled, autoswitch: false)))
    index += 1
    entries.append(.desc(sectionId: sectionId, index: index, text: .plain(PrivacyLockdownText.footer), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
    index += 1
    entries.append(.sectionId(sectionId, type: .normal))
    sectionId += 1
    if state.enabled {
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(PrivacyLockdownText.rulesTitle), data: .init(color: theme.colors.listGrayText, viewType: .textTopItem)))
        index += 1

        let categories = LockdownMode.Category.allCases
        for (position, category) in categories.enumerated() {
            let rule = state.rules[position]
            let supportedRules = category.supportedRules
            let viewType = bestGeneralViewType(categories, for: position)
            entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: InputDataIdentifier("lockdown_rule_" + category.rawValue), equatable: InputDataEquatable(rule), comparable: nil, item: { initialSize, stableId in
                LockdownRuleRowItem(initialSize, stableId: stableId, title: category.title, subtitle: category.subtitle, titles: supportedRules.map { $0.title }, selectedIndex: supportedRules.firstIndex(of: rule) ?? supportedRules.firstIndex(of: category.defaultRule) ?? 0, viewType: viewType, select: { selectedIndex in
                    guard supportedRules.indices.contains(selectedIndex) else {
                        return
                    }
                    arguments.setRule(supportedRules[selectedIndex], category)
                })
            }))
            index += 1
        }
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(PrivacyLockdownText.rulesFooter), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1

        entries.append(.general(sectionId: sectionId, index: index, value: .none, error: nil, identifier: contactsOnlyPrivacy, data: .init(name: PrivacyLockdownText.contactsTitle, color: theme.colors.text, type: state.privacy.map { .switchable(isContactsOnly($0)) } ?? .loading, viewType: .singleItem, enabled: state.privacy != nil, action: arguments.toggleContactsOnly, autoswitch: false)))
        index += 1
        entries.append(.desc(sectionId: sectionId, index: index, text: .plain(PrivacyLockdownText.contactsText), data: .init(color: theme.colors.listGrayText, viewType: .textBottomItem)))
        index += 1
        entries.append(.sectionId(sectionId, type: .normal))
    }
    return entries
}

public func LockdownSettingsController(context: any AccountContextProtocol) -> InputDataController {
    let privacyDisposable = MetaDisposable()
    let initialState = State()
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }
    let loadPrivacy = {
        privacyDisposable.set((context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { privacy in
            updateState { current in
                var current = current
                current.privacy = privacy
                return current
            }
        }))
    }
    let observer = LockdownMode.observe { enabled in
        let wasEnabled = stateValue.with { $0.enabled }
        updateState { current in
            var current = current
            current.enabled = enabled
            current.rules = LockdownMode.Category.allCases.map { LockdownMode.rule(for: $0) }
            return current
        }
        if enabled && !wasEnabled {
            loadPrivacy()
        }
    }
    if initialState.enabled {
        loadPrivacy()
    }
    let arguments = Arguments(toggleEnabled: {
        setLockdownEnabled(!stateValue.with { $0.enabled }, context: context)
    }, setRule: { rule, category in
        LockdownMode.setRule(rule, for: category)
        if category == .rareImageFormats && LockdownMode.restrictImageFormats() {
            ImageDecodeImageIOPolicy.restrictFormats()
        }
    }, toggleContactsOnly: {
        guard let privacy = stateValue.with({ $0.privacy }) else {
            return
        }
        applyContactsOnly(!isContactsOnly(privacy), privacy: privacy, context: context, completed: { updated in
            if let updated {
                updateState { current in
                    var current = current
                    current.privacy = updated
                    return current
                }
            } else {
                alert(for: context.window, info: PrivacyLockdownText.contactsManual)
            }
        })
    })
    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }
    let controller = InputDataController(dataSignal: signal, title: PrivacyLockdownText.introTitle, hasDone: false)
    controller.onDeinit = {
        privacyDisposable.dispose()
        NotificationCenter.default.removeObserver(observer)
    }
    return controller
}

private func lockdownIcon(_ symbols: [String], color: NSColor, size: CGFloat = 30, glyphSize: CGFloat = 15, circle: Bool = false, fill: NSColor? = nil, glyphColor: NSColor = .white) -> CGImage? {
    var glyph: CGImage?
    if #available(macOS 11.0, *) {
        for name in symbols {
            if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: glyphSize, weight: .semibold)) {
                glyph = symbol.precomposed(glyphColor, flipVertical: true)
                break
            }
        }
    }
    return generateImage(NSMakeSize(size, size), rotatedContext: { size, ctx in
        let rect = CGRect(origin: .zero, size: size)
        ctx.clear(rect)
        let path = circle ? CGPath(ellipseIn: rect, transform: nil) : CGPath(roundedRect: rect, cornerWidth: size.width * 0.27, cornerHeight: size.height * 0.27, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor((fill ?? color).cgColor)
        ctx.fillPath()
        if let glyph {
            let glyphSize = NSMakeSize(glyph.backingSize.width, glyph.backingSize.height)
            ctx.draw(glyph, in: CGRect(x: (size.width - glyphSize.width) / 2, y: (size.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height))
        }
    })
}

private func enableLockdown(limitToContacts: Bool, context: any AccountContextProtocol) {
    LockdownMode.isEnabled = true
    if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }
    if limitToContacts {
        let contacts: SelectivePrivacySettings = .enableContacts(enableFor: [:], disableFor: [:], enableForPremium: false, enableForBots: false)
        let limit = combineLatest(context.engine.privacy.updateSelectiveAccountPrivacySettings(type: .voiceCalls, settings: contacts), context.engine.privacy.updateSelectiveAccountPrivacySettings(type: .groupInvitations, settings: contacts), context.engine.privacy.updateNonContactChatsPrivacy(value: .requirePremium) |> map { _ in } |> then(.single(Void()))) |> take(1) |> deliverOnMainQueue
        _ = showModalProgress(signal: limit, for: context.window).start()
    }
}

private func lockdownIntro(context: any AccountContextProtocol) -> SettingsFeatureIntro? {
    let rows: [(symbols: [String], color: NSColor, title: String, text: String)] = [
        (["photo.on.rectangle.angled", "photo"], NSColor.systemBlue, PrivacyLockdownText.mediaTitle, PrivacyLockdownText.mediaText),
        (["safari", "link"], NSColor.systemTeal, PrivacyLockdownText.webTitle, PrivacyLockdownText.webText),
        (["doc.text.magnifyingglass", "doc"], NSColor.systemOrange, PrivacyLockdownText.filesTitle, PrivacyLockdownText.filesText),
    ]
    var introRows: [SettingsFeatureIntro.Row] = []
    for row in rows {
        guard let icon = lockdownIcon(row.symbols, color: row.color) else {
            return nil
        }
        introRows.append(SettingsFeatureIntro.Row(icon: icon, title: row.title, text: row.text))
    }
    let header = lockdownIcon(["lock.shield.fill", "lock.fill"], color: .white, size: 120, glyphSize: 84, fill: .clear, glyphColor: theme.colors.underSelectedColor)
    return SettingsFeatureIntro(headerImage: header, headerColor: theme.colors.accent, title: PrivacyLockdownText.introTitle, text: PrivacyLockdownText.introText, rows: introRows, toggle: nil, footer: PrivacyLockdownText.introFooter, confirmTitle: PrivacyLockdownText.enableOk, cancelTitle: nil, confirm: { _ in
        enableLockdown(limitToContacts: false, context: context)
    })
}

private func setLockdownEnabled(_ enable: Bool, context: any AccountContextProtocol) {
    if enable {
        if let show = SettingsNavigationHooks.shared.showFeatureIntro, let intro = lockdownIntro(context: context) {
            show(context, intro)
            return
        }
        verifyAlert(for: context.window, header: PrivacyLockdownText.enableTitle, information: PrivacyLockdownText.enableInfo, ok: PrivacyLockdownText.enableOk, option: PrivacyLockdownText.contactsOption, optionIsSelected: false, successHandler: { result in
            enableLockdown(limitToContacts: result == .thrid, context: context)
        })
    } else {
        confirmLockdownAction(for: context.window, title: PrivacyLockdownText.disableTitle, information: PrivacyLockdownText.disableInfo, action: PrivacyLockdownText.disableOk) { confirmed in
            if confirmed {
                LockdownMode.isEnabled = false
            }
        }
    }
}

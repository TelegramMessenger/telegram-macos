import Localization
import Cocoa
import AlertsUI
import ImageDecodeXPC
import LockdownMode
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomTelegram

private enum PrivacyLockdownText {
    static let enableTitle = L.lockdown.settingsControllerEnableTitle
    static let enableInfo = L.lockdown.introEnableInfo
    static let enableOk = L.lockdown.settingsControllerEnableOk
    static let contactsOption = L.lockdown.settingsControllerContactsOption
    static let introTitle = L.lockdown.settingsControllerIntroTitle
    static let introText = L.lockdown.settingsControllerIntroText
    static let mediaTitle = L.lockdown.introMediaTitle
    static let mediaText = L.lockdown.introMediaText
    static let webTitle = L.lockdown.settingsControllerWebTitle
    static let webText = L.lockdown.introWebText
    static let filesTitle = L.lockdown.settingsControllerFilesTitle
    static let filesText = L.lockdown.introFilesText
    static let contactsManual = L.lockdown.settingsControllerContactsManual
    static let introFooter = L.lockdown.introFooter
    static let disableTitle = L.lockdown.settingsControllerDisableTitle
    static let disableInfo = L.lockdown.introDisableInfo
    static let disableOk = L.lockdown.settingsControllerDisableOk
}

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

private func lockdownPrivacyValue(_ privacy: AccountPrivacySettings?) -> Value {
    guard let privacy else { return .null }
    return .record([
        "voiceCallsEveryone": .bool(isEveryone(privacy.voiceCalls)),
        "groupInvitationsEveryone": .bool(isEveryone(privacy.groupInvitations)),
        "nonContactChatsEverybody": .bool(privacy.globalSettings.nonContactChatsPrivacy == .everybody),
    ])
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

private final class LockdownLoomStore {
    var privacy: AccountPrivacySettings?
    let changes = ValuePromise(0, ignoreRepeated: true)
    let privacyDisposable = MetaDisposable()
    private var revision = 0

    func changed() {
        revision += 1
        changes.set(revision)
    }

    deinit {
        privacyDisposable.dispose()
    }
}

private func lockdownStateValue() -> Value {
    let rules: [Value] = LockdownMode.Category.allCases.map { category in
        return .record([
            "id": .string(category.rawValue),
            "supported": .list(category.supportedRules.map { .string($0.rawValue) }),
            "rule": .string(LockdownMode.rule(for: category).rawValue),
            "defaultRule": .string(category.defaultRule.rawValue),
        ])
    }
    return .record(["enabled": .bool(LockdownMode.isEnabled), "rules": .list(rules)])
}

enum LockdownLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = LockdownLoomStore()

        libraries.implementSource("lockdown.state") { _, _, update in
            update(lockdownStateValue())
            let observer = LockdownMode.observe { _ in
                update(lockdownStateValue())
            }
            return { NotificationCenter.default.removeObserver(observer) }
        }

        libraries.implementSource("lockdown.privacy") { _, _, update in
            let load = {
                store.privacyDisposable.set((context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { privacy in
                    store.privacy = privacy
                    store.changed()
                }))
            }
            var wasEnabled = LockdownMode.isEnabled
            if wasEnabled {
                load()
            }
            let observer = LockdownMode.observe { enabled in
                if enabled && !wasEnabled {
                    load()
                }
                wasEnabled = enabled
            }
            let disposable = store.changes.get().start(next: { _ in
                update(lockdownPrivacyValue(store.privacy))
            })
            return {
                NotificationCenter.default.removeObserver(observer)
                disposable.dispose()
            }
        }

        libraries.implementAction("lockdown.setEnabled") { args, _ in
            setLockdownEnabled(args.first?.isTruthy ?? false, context: context)
        }

        libraries.implementAction("lockdown.setRule") { args, _ in
            guard args.count == 2, let category = LockdownMode.Category(rawValue: args[0].text), let rule = LockdownMode.Rule(rawValue: args[1].text) else {
                return
            }
            LockdownMode.setRule(rule, for: category)
            if category == .rareImageFormats && LockdownMode.restrictImageFormats() {
                ImageDecodeImageIOPolicy.restrictFormats()
            }
        }

        libraries.implementAction("lockdown.setContactsOnly") { args, _ in
            guard let privacy = store.privacy else {
                return
            }
            let on = args.first?.isTruthy ?? false
            guard on != isContactsOnly(privacy) else {
                return
            }
            applyContactsOnly(on, privacy: privacy, context: context, completed: { updated in
                if let updated {
                    store.privacy = updated
                    store.changed()
                } else {
                    alert(for: context.window, info: PrivacyLockdownText.contactsManual)
                }
            })
        }

        return libraries
    }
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
        if AppActions.isRegistered(.settingsShowFeatureIntro), let intro = lockdownIntro(context: context) {
            AppActions.perform(.settingsShowFeatureIntro, context, intro)
            return
        }
        verifyAlert(for: context.window, header: PrivacyLockdownText.enableTitle, information: PrivacyLockdownText.enableInfo, ok: PrivacyLockdownText.enableOk, option: PrivacyLockdownText.contactsOption, optionIsSelected: false, successHandler: { result in
            enableLockdown(limitToContacts: result == .thrid, context: context)
        })
    } else {
        confirmLockdownAction(for: context.window, title: PrivacyLockdownText.disableTitle, information: PrivacyLockdownText.disableInfo, action: PrivacyLockdownText.disableOk, useLoomCaption: true) { confirmed in
            if confirmed {
                LockdownMode.isEnabled = false
            }
        }
    }
}

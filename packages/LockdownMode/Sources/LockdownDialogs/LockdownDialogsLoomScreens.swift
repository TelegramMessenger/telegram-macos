import Foundation
import ImageDecodeXPC
import InputDataUI
import LockdownMode
import LoomCore
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum LockdownDialogsLoomScreens {
    public static func applyImageRestriction() {
        if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }
    }
}

struct LockdownPreviousPrivacy: Codable {
    var callsEveryone: Bool, invitesEveryone: Bool, nonContactChats: GlobalPrivacySettings.NonContactChatsPrivacy
    private static func key(_ account: EnginePeer.Id) -> String { "lockdown_previous_privacy.\(account.toInt64())" }
    static func load(account: EnginePeer.Id) -> Self? { UserDefaults.settings.data(forKey: key(account)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }
    func save(account: EnginePeer.Id) { UserDefaults.settings.set(try? JSONEncoder().encode(self), forKey: Self.key(account)) }
    static func clear(account: EnginePeer.Id) { UserDefaults.settings.removeObject(forKey: key(account)) }
}

final class LockdownPage: LoomAppDataHost, LoomBoundLibrary {
    private let context: (any AccountContextProtocol)?
    private weak var screen: LoomScreenController?
    private let updates = ValuePromise<AccountPrivacySettings?>(nil)
    private var current: AccountPrivacySettings?
    var restrict = LockdownDialogsLoomScreens.applyImageRestriction

    init?(_ arguments: LoomScreenArguments) { context = arguments.context }

    func attach(_ screen: LoomScreenController) {
        self.screen = screen
        _ = screen.hostObject("lockdown") { self }
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case .lockdown:
            func send() {
                update(LoomAppData.appLockdown(enabled: LockdownMode.isEnabled, rules: LockdownMode.Category.allCases.map { category in
                    LoomAppData.lockdownRule(id: category.rawValue, supported: category.supportedRules.map(\.rawValue),
                                             rule: LockdownMode.rule(for: category).rawValue, defaultRule: category.defaultRule.rawValue)
                }))
            }
            send()
            let observer = LockdownMode.observe { _ in send() }
            return { NotificationCenter.default.removeObserver(observer) }
        case let .lockdownPrivacy(load):
            guard load == true, let engine = context?.engine else { update(.null); return {} }
            let shown = updates.get().start(next: { update(Self.privacyRecord($0)) })
            let loading = (engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { [weak self] in self?.publish($0) })
            return { shown.dispose(); loading.dispose() }
        default: return {}
        }
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .enableLockdown:
            LockdownMode.isEnabled = true
            restrict()
        case let .disableLockdown(title, text, ok):
            if let window = call.hostWindow ?? (screen?.hostWindow as? PlatformWindow) ?? context?.hostWindow {
                disableLockdownMode(for: window, title: title, information: text, action: ok)
            }
        case let .setLockdownRule(category, rule):
            guard let id = LockdownMode.Category(rawValue: category), let value = LockdownMode.Rule(rawValue: rule) else { return }
            LockdownMode.setRule(value, for: id)
            restrict()
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        guard case let .setContactsOnly(on) = request.fields, let engine = context?.engine, let privacy = current else { return call.reply(.null) }
        let currentlyContactsOnly = !Self.isEveryone(privacy.voiceCalls) && !Self.isEveryone(privacy.groupInvitations) && privacy.globalSettings.nonContactChatsPrivacy != .everybody
        guard on != currentlyContactsOnly else { return call.reply(.null) }
        guard let update = apply(on, privacy: privacy, engine: engine) else { return call.fail(.string("nothingToRestore")) }
        call.complete(update |> deliverOnMainQueue |> map { [weak self] updated in
            self?.publish(updated)
            return updated
        })
    }

    private static func isEveryone(_ settings: SelectivePrivacySettings) -> Bool {
        if case .enableEveryone = settings { return true }
        return false
    }

    private static func privacyRecord(_ privacy: AccountPrivacySettings?) -> Value {
        guard let privacy else { return .null }
        return .record(["voiceCallsEveryone": .bool(isEveryone(privacy.voiceCalls)), "groupInvitationsEveryone": .bool(isEveryone(privacy.groupInvitations)),
            "nonContactChatsEverybody": .bool(privacy.globalSettings.nonContactChatsPrivacy == .everybody)])
    }

    private func publish(_ privacy: AccountPrivacySettings) {
        current = privacy
        updates.set(privacy)
    }

    private func apply(_ enable: Bool, privacy: AccountPrivacySettings, engine: TelegramEngine) -> Signal<AccountPrivacySettings, NoError>? {
        let calls: SelectivePrivacySettings, invites: SelectivePrivacySettings, nonContact: GlobalPrivacySettings.NonContactChatsPrivacy
        if enable {
            LockdownPreviousPrivacy(callsEveryone: Self.isEveryone(privacy.voiceCalls), invitesEveryone: Self.isEveryone(privacy.groupInvitations), nonContactChats: privacy.globalSettings.nonContactChatsPrivacy).save(account: engine.account.peerId)
            let restrict: (SelectivePrivacySettings) -> SelectivePrivacySettings = {
                if case let .enableEveryone(disableFor) = $0 { return .enableContacts(enableFor: [:], disableFor: disableFor, enableForPremium: false, enableForBots: false) }
                return $0
            }
            (calls, invites) = (restrict(privacy.voiceCalls), restrict(privacy.groupInvitations))
            nonContact = privacy.globalSettings.nonContactChatsPrivacy == .everybody ? .requirePremium : privacy.globalSettings.nonContactChatsPrivacy
        } else {
            guard let previous = LockdownPreviousPrivacy.load(account: engine.account.peerId) else { return nil }
            let restore: (SelectivePrivacySettings, Bool) -> SelectivePrivacySettings = { settings, wasEveryone in
                guard wasEveryone, case let .enableContacts(_, disableFor, _, _) = settings else { return settings }
                return .enableEveryone(disableFor: disableFor)
            }
            (calls, invites) = (restore(privacy.voiceCalls, previous.callsEveryone), restore(privacy.groupInvitations, previous.invitesEveryone))
            nonContact = previous.nonContactChats
            LockdownPreviousPrivacy.clear(account: engine.account.peerId)
        }
        return combineLatest(engine.privacy.updateSelectiveAccountPrivacySettings(type: .voiceCalls, settings: calls),
            engine.privacy.updateSelectiveAccountPrivacySettings(type: .groupInvitations, settings: invites),
            engine.privacy.updateNonContactChatsPrivacy(value: nonContact) |> map { _ in } |> then(.single(Void()))
        ) |> take(1) |> mapToSignal { _ in engine.privacy.requestAccountPrivacySettings() |> take(1) }
    }
}

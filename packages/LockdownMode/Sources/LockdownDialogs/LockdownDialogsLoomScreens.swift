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

extension LockdownPreviousPrivacy {
    init(_ now: AccountPrivacySettings, earlier: Self?, limitsMessages: Bool) {
        func opens(_ rule: SelectivePrivacySettings, _ before: Bool?) -> Bool { rule.limited != rule || before == true && rule.opened != rule }
        var messages = now.globalSettings.nonContactChatsPrivacy
        if messages == .requirePremium, earlier?.nonContactChats == .everybody { messages = .everybody } else if messages == .everybody, !limitsMessages { messages = .requirePremium }
        self.init(callsEveryone: opens(now.voiceCalls, earlier?.callsEveryone), invitesEveryone: opens(now.groupInvitations, earlier?.invitesEveryone),
                  nonContactChats: messages)
    }

    func applied(_ limit: Bool, to now: AccountPrivacySettings) -> AccountPrivacySettings {
        var next = now
        if callsEveryone { next.voiceCalls = limit ? now.voiceCalls.limited : now.voiceCalls.opened }
        if invitesEveryone { next.groupInvitations = limit ? now.groupInvitations.limited : now.groupInvitations.opened }
        if nonContactChats == .everybody, now.globalSettings.nonContactChatsPrivacy == (limit ? .everybody : .requirePremium) {
            next.globalSettings.nonContactChatsPrivacy = limit ? .requirePremium : .everybody
        }
        return next
    }
}

private extension SelectivePrivacySettings {
    var limited: Self {
        guard case let .enableEveryone(disableFor) = self else { return self }
        return .enableContacts(enableFor: [:], disableFor: disableFor, enableForPremium: false, enableForBots: false)
    }
    var opened: Self {
        guard case let .enableContacts(enableFor, disableFor, false, false) = self, enableFor.isEmpty else { return self }
        return .enableEveryone(disableFor: disableFor)
    }
}

final class LockdownPage: LoomAppDataHost, LoomBoundLibrary {
    private let context: (any AccountContextProtocol)?
    private weak var screen: LoomScreenController?
    private let updates = ValuePromise<AccountPrivacySettings?>(nil)
    private static var changes: [AccountRecordId: Signal<Void, NoError>] = [:]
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
            let shown = (combineLatest(updates.get(), Self.limitsMessages(engine)) |> deliverOnMainQueue).start(next: { update(Self.privacyRecord($0, limitsMessages: $1)) })
            let loading = (Self.earlier(engine) |> mapToSignal { engine.privacy.requestAccountPrivacySettings() } |> take(1) |> deliverOnMainQueue).start(next: { [updates] in updates.set($0) })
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
        guard case let .setContactsOnly(on) = request.fields, let engine = context?.engine else { return call.reply(.null) }
        call.waiveTimeout()
        let finished = Promise<Void>(), turn = Self.earlier(engine) |> castError(String.self) |> mapToSignal { Self.limit(on, engine) |> timeout(30, queue: .mainQueue(), alternate: .fail("failed")) } |> deliverOnMainQueue
        Self.changes[engine.account.id] = finished.get() |> take(1)
        _ = turn.startStandalone(next: { [updates] in updates.set($0) }, error: { finished.set(.single(())); call.fail(.string($0)) }, completed: { finished.set(.single(())); call.reply(.null) })
    }

    private static func earlier(_ engine: TelegramEngine) -> Signal<Void, NoError> { changes[engine.account.id] ?? .single(()) }

    private static func limit(_ on: Bool, _ engine: TelegramEngine) -> Signal<AccountPrivacySettings, String> {
        let account = engine.account.peerId, privacy = engine.privacy, asked = privacy.requestAccountPrivacySettings() |> castError(String.self)
        return combineLatest(asked |> then(.fail("failed")), limitsMessages(engine) |> castError(String.self)) |> take(1) |> deliverOnMainQueue |> mapToSignal { now, limitsMessages in
            let earlier = LockdownPreviousPrivacy.load(account: account), previous = on ? LockdownPreviousPrivacy(now, earlier: earlier, limitsMessages: limitsMessages) : earlier
            if on { previous?.save(account: account) }
            guard let wanted = previous?.applied(on, to: now), wanted != now else {
                if !on { LockdownPreviousPrivacy.clear(account: account) }
                return !on && isLimited(now, limitsMessages) ? .fail("nothingToRestore") : .single(now)
            }
            var sent: [Signal<Void, NoError>] = []
            if wanted.voiceCalls != now.voiceCalls { sent.append(privacy.updateSelectiveAccountPrivacySettings(type: .voiceCalls, settings: wanted.voiceCalls)) }
            if wanted.groupInvitations != now.groupInvitations { sent.append(privacy.updateSelectiveAccountPrivacySettings(type: .groupInvitations, settings: wanted.groupInvitations)) }
            let messages = wanted.globalSettings.nonContactChatsPrivacy
            if messages != now.globalSettings.nonContactChatsPrivacy { sent.append(privacy.updateNonContactChatsPrivacy(value: messages) |> map { _ in }) }
            let saved = combineLatest(sent) |> ignoreValues |> afterCompleted { if !on { LockdownPreviousPrivacy.clear(account: account) } }
            return saved |> castError(String.self) |> map { _ in now } |> then(asked |> then(.single(wanted)) |> take(1))
        }
    }

    private static func isLimited(_ privacy: AccountPrivacySettings, _ limitsMessages: Bool) -> Bool {
        !isEveryone(privacy.voiceCalls) && !isEveryone(privacy.groupInvitations) && (!limitsMessages || privacy.globalSettings.nonContactChatsPrivacy != .everybody)
    }

    private static func limitsMessages(_ engine: TelegramEngine) -> Signal<Bool, NoError> {
        engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId), TelegramEngine.EngineData.Item.Configuration.App()) |> map { me, app in
            me?.isPremium == true || app.getBoolValue("new_noncontact_peers_require_premium_without_ownpremium", orElse: false)
        } |> distinctUntilChanged
    }

    private static func isEveryone(_ settings: SelectivePrivacySettings) -> Bool {
        if case .enableEveryone = settings { return true }
        return false
    }

    private static func privacyRecord(_ privacy: AccountPrivacySettings?, limitsMessages: Bool) -> Value {
        guard let privacy else { return .null }
        let messages = privacy.globalSettings.nonContactChatsPrivacy == .everybody
        return .record(["voiceCallsEveryone": .bool(isEveryone(privacy.voiceCalls)), "groupInvitationsEveryone": .bool(isEveryone(privacy.groupInvitations)),
            "nonContactChatsEverybody": .bool(messages), "nonContactChatsNeedPremium": .bool(messages && !limitsMessages)])
    }
}

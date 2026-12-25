import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramCore

struct LockdownPreviousPrivacy: Codable {
    var callsEveryone: Bool, invitesEveryone: Bool, nonContactChats: GlobalPrivacySettings.NonContactChatsPrivacy
    private static func key(_ account: EnginePeer.Id) -> String { "lockdown_previous_privacy.\(account.toInt64())" }
    static func load(account: EnginePeer.Id) -> Self? { UserDefaults.settings.data(forKey: key(account)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }
    func save(account: EnginePeer.Id) { UserDefaults.settings.set(try? JSONEncoder().encode(self), forKey: Self.key(account)) }
    static func clear(account: EnginePeer.Id) { UserDefaults.settings.removeObject(forKey: key(account)) }
}

final class LoomAppDataLockdownPrivacy {
    private let engine: TelegramEngine
    private let updates = ValuePromise<AccountPrivacySettings?>(nil)
    private var current: AccountPrivacySettings?
    init(engine: TelegramEngine) { self.engine = engine }
    private static func isEveryone(_ settings: SelectivePrivacySettings) -> Bool {
        if case .enableEveryone = settings { return true }
        return false
    }
    private static func record(_ privacy: AccountPrivacySettings?) -> Value {
        guard let privacy else { return .null }
        return .record(["voiceCallsEveryone": .bool(isEveryone(privacy.voiceCalls)), "groupInvitationsEveryone": .bool(isEveryone(privacy.groupInvitations)),
            "nonContactChatsEverybody": .bool(privacy.globalSettings.nonContactChatsPrivacy == .everybody),])
    }
    private func publish(_ privacy: AccountPrivacySettings) {
        current = privacy
        updates.set(privacy)
    }
    func read(load: Bool) -> AppDataSignal {
        guard load else { return .single(LoomAppDataUpdate(.null)) }
        let updates = self.updates, request = engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue
        return Signal { [weak self] subscriber in
            let shown = updates.get().start(next: { subscriber.putNext(LoomAppDataUpdate(LoomAppDataLockdownPrivacy.record($0))) })
            let loading = request.start(next: { self?.publish($0) })
            return ActionDisposable {
                shown.dispose()
                loading.dispose()
            }
        }
    }
    func setContactsOnly(_ on: Bool, call: LoomCall, complete: (Signal<AccountPrivacySettings, NoError>) -> Void) {
        guard let privacy = current else { return call.reply(.null) }
        let everyone = LoomAppDataLockdownPrivacy.isEveryone
        let currentlyContactsOnly = !everyone(privacy.voiceCalls) && !everyone(privacy.groupInvitations) && privacy.globalSettings.nonContactChatsPrivacy != .everybody
        guard on != currentlyContactsOnly else { return call.reply(.null) }
        guard let update = apply(on, privacy: privacy) else { return call.fail(.string("nothingToRestore")) }
        complete(update |> deliverOnMainQueue |> map { [weak self] updated in
            self?.publish(updated)
            return updated
        })
    }
    private func apply(_ enable: Bool, privacy: AccountPrivacySettings) -> Signal<AccountPrivacySettings, NoError>? {
        let everyone = LoomAppDataLockdownPrivacy.isEveryone
        let calls: SelectivePrivacySettings, invites: SelectivePrivacySettings, nonContact: GlobalPrivacySettings.NonContactChatsPrivacy
        if enable {
            LockdownPreviousPrivacy(callsEveryone: everyone(privacy.voiceCalls), invitesEveryone: everyone(privacy.groupInvitations), nonContactChats: privacy.globalSettings.nonContactChatsPrivacy).save(account: engine.account.peerId)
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
        let engine = self.engine
        return combineLatest(engine.privacy.updateSelectiveAccountPrivacySettings(type: .voiceCalls, settings: calls),
            engine.privacy.updateSelectiveAccountPrivacySettings(type: .groupInvitations, settings: invites),
            engine.privacy.updateNonContactChatsPrivacy(value: nonContact) |> map { _ in } |> then(.single(Void()))
        ) |> take(1) |> mapToSignal { _ in engine.privacy.requestAccountPrivacySettings() |> take(1) }
    }
}

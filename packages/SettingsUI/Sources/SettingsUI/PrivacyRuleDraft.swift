import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import InputDataUI
import AppAnalytics
import LoomCore
import LoomTelegramAPI
import TelegramEngineBackend

public final class PrivacyRuleDraft: LoomBoundLibrary, LoomPageBackend {
    private static let steps: [String: AnalyticsFlows.SettingsPrivacyRule.Step] = ["everybody": .selectEverybody, "contacts": .selectContacts, "nobody": .selectNobody]
    private let context: any AccountContextProtocol
    private let images: any LoomPeerAvatarSource, media: ProfileMedia
    private let flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>, disposables = DisposableSet()
    private var edit: PrivacyRuleEdit
    private var hasBirthday = true, uploading = false
    private var fallbackPhoto: TelegramMediaImage?
    private var push: ((LoomAppDataUpdate) -> Void)?

    public func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .privacyRule else { return nil }
        push = emit
        publish()
        return { self.push = nil }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .selectPrivacyMode(mode):
            if let step = Self.steps[mode] { flow.step(step) }
        case let .privacyExceptions(list, title): openExceptions(list, title: title, from: call)
        case let .savePrivacyRule(selection): save(selection, backend.privacyChanges)
        default: return media.perform(action, call, backend)
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if case .removeFallbackPhoto = write.fields { backend.complete(call, backend.engine.accountData.removeFallbackPhoto(reference: nil)); return true }
        return media.write(write, call, backend)
    }

    typealias Descriptor = (screen: AnalyticsScreen, rule: AnalyticsFlows.SettingsPrivacyRule.Rule?)

    static func descriptor(_ kind: SelectivePrivacySettingsKind) -> Descriptor {
        switch kind {
        case .presence: return (.settingsPrivacyLastSeen, .lastSeen)
        case .groupInvitations: return (.settingsPrivacyGroups, .groups)
        case .voiceCalls: return (.settingsPrivacyCalls, .calls)
        case .profilePhoto: return (.settingsPrivacyProfilePhoto, .profilePhoto)
        case .forwards: return (.settingsPrivacyForwards, .forwards)
        case .phoneNumber: return (.settingsPrivacyPhoneNumber, .phoneNumber)
        case .voiceMessages: return (.settingsPrivacyVoiceMessages, .voiceMessages)
        case .bio: return (.settingsPrivacyBio, .bio)
        case .birthday: return (.settingsPrivacyBirthday, .birthday)
        case .savedMusic: return (.settingsPrivacySavedMusic, nil)
        case .gifts: return (.settingsPrivacyGifts, .gifts)
        }
    }

    static func analyticsSettingChange(kind: SelectivePrivacySettingsKind, mode: PrivacyRule.Mode) -> AnalyticsSettingChange? {
        func change<T: RawRepresentable>(_ wrap: (T) -> AnalyticsSettingChange) -> AnalyticsSettingChange? where T.RawValue == String {
            T(rawValue: mode.rawValue).map(wrap)
        }

        switch kind {
        case .presence: return change(AnalyticsSettingChange.privacyLastSeen)
        case .phoneNumber: return change(AnalyticsSettingChange.privacyPhoneNumber)
        case .profilePhoto: return change(AnalyticsSettingChange.privacyProfilePhoto)
        case .forwards: return change(AnalyticsSettingChange.privacyForwards)
        case .voiceCalls: return change(AnalyticsSettingChange.privacyCalls)
        case .groupInvitations: return change(AnalyticsSettingChange.privacyGroups)
        case .voiceMessages: return change(AnalyticsSettingChange.privacyVoiceMessages)
        case .bio, .birthday, .gifts, .savedMusic: return nil
        }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = images
        screen.meta["analytics"] = .string(Self.descriptor(edit.input.kind).screen.rawValue)
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let input: PrivacyRuleInput = arguments.native("rule") else { return nil }
        self.context = context
        images = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        media = ProfileMedia(context: context)
        flow = AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>(engine: context.engine)
        edit = PrivacyRuleEdit(input)
        if let rule = Self.descriptor(input.kind).rule { flow.set(rule: rule) }
        let id = context.peerId
        let details = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: id), TelegramEngine.EngineData.Item.Peer.CachedData(id: id))
        disposables.add((details |> deliverOnMainQueue).start(next: { [weak self] birthday, cachedData in
            self?.hasBirthday = birthday != nil
            self?.fallbackPhoto = (cachedData as? CachedUserData)?.fallbackPhoto
            self?.publish()
        }))
        media.fallbackUpload = { [weak self] active in
            self?.uploading = active
            self?.publish()
        }
    }

    deinit {
        disposables.dispose()
        flow.finish(.abandoned)
    }

    private func publish() {
        var avatar: String?
        if edit.input.kind == .profilePhoto, let photo = fallbackPhoto, let user = context.myPeer as? TelegramUser {
            images.update([user.withUpdatedPhoto(photo.representations)])
            avatar = LoomPeerAvatars.name(user.id)
        }
        push?(LoomAppDataUpdate(edit.record(premium: context.isPremium, phone: (context.myPeer as? TelegramUser)?.phone, hasBirthday: hasBirthday,
                                           hasFallbackPhoto: fallbackPhoto != nil, fallbackAvatar: avatar, uploading: uploading)))
    }

    private func openExceptions(_ list: String, title: String, from call: LoomCall) {
        guard let peers = edit.peers(list) else { return }
        flow.step(list.hasSuffix("enable") ? .openAlwaysAllow : .openNeverAllow)
        PrivacyExceptions(title: title, initialPeers: peers, premiumUsers: edit.premium(list), enableForBots: edit.bots(list)) { [weak self] updated in
            guard let self else { return }
            let result = updated.filter { $0.key.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace }
            let before = Set(peers.keys), after = Set(result.keys)
            if !after.isSubset(of: before) { flow.step(.addException) }
            if !before.isSubset(of: after) { flow.step(.removeException) }
            edit.set(list, result, chosen: result.count != updated.count)
            publish()
        }.open(context, from: call)
    }

    private func save(_ selection: LoomRecord, _ sending: LoomPrivacyChanges) {
        let chosen = edit.changes(selection), kind = edit.input.kind
        guard !chosen.isEmpty else { return }
        sending.change(kind.rawValue, [(kind.path, kind.update), (\.voiceCallsP2P, .voiceCallsP2P)]) { [edit, kind] in
            $0.apply(edit.changes(selection, now: $0), to: kind)
        }
        if chosen.settings != nil, let mode = selection["setting"].flatMap({ PrivacyRule.Mode(rawValue: $0.text) }), let change = Self.analyticsSettingChange(kind: kind, mode: mode) {
            Analytics.shared.send(AnalyticsEvents.settingsChange(change))
        }
        edit.keep(chosen)
        flow.finish(.success)
    }
}

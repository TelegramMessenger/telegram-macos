import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import InputDataUI
import AppAnalytics
import LoomCore
import LoomTelegramAPI
import SettingsRules
import TelegramEngineBackend

public final class PrivacyRuleDraft: LoomBoundLibrary, LoomPageBackend {
    private let images: any LoomPeerAvatarSource, media: ProfileMedia, kind: SelectivePrivacySettingsKind
    private let observe: (@escaping (Value) -> Void) -> () -> Void
    private let select: (String) -> Void
    private let exceptions: (LoomCall, String, String) -> Void
    private let save: (LoomRecord, LoomPrivacyChanges) -> Void

    public func observe(_ read: LoomReadRequest, _: LoomCall, _: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .privacyRule else { return nil }
        return observe { emit(LoomAppDataUpdate($0)) }
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .selectPrivacyMode(mode): select(mode)
        case let .privacyExceptions(list, title): exceptions(call, list, title)
        case let .savePrivacyRule(selection): save(selection, backend.privacyChanges)
        default: return media.perform(action, call, backend)
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        media.write(write, call, backend)
    }

    private final class Store {
        var edit: PrivacyRuleEdit
        var hasBirthday = true
        var fallbackPhoto: TelegramMediaImage?
        var uploading = false
        var push: ((Value) -> Void)?
        let flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>
        let disposables = DisposableSet()

        init(_ edit: PrivacyRuleEdit, flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>) {
            (self.edit, self.flow) = (edit, flow)
        }

        deinit {
            disposables.dispose()
            flow.finish(.abandoned)
        }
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

    private static func recordExceptionSteps(_ flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>, before: Set<PeerId>, after: Set<PeerId>) {
        if !after.subtracting(before).isEmpty {
            flow.step(.addException)
        }
        if !before.subtracting(after).isEmpty {
            flow.step(.removeException)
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
        screen.meta["analytics"] = .string(Self.descriptor(kind).screen.rawValue)
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let input: PrivacyRuleInput = arguments.native("rule") ?? PrivacyRuleInput(arguments) else { return nil }
        let images = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let media = ProfileMedia(context: context)
        let kind = input.kind
        (self.images, self.media, self.kind) = (images, media, kind)
        let flow = AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>(engine: context.engine)
        if let rule = Self.descriptor(kind).rule {
            flow.set(rule: rule)
        }
        let store = Store(PrivacyRuleEdit(input), flow: flow)

        let publish: () -> Void = { [weak store] in
            guard let store else { return }
            var fallbackAvatar: String?
            if kind == .profilePhoto, let photo = store.fallbackPhoto, let user = context.myPeer as? TelegramUser {
                images.update([user.withUpdatedPhoto(photo.representations)])
                fallbackAvatar = LoomPeerAvatars.name(user.id)
            }
            store.push?(store.edit.record(premium: context.isPremium, phone: (context.myPeer as? TelegramUser)?.phone, hasBirthday: store.hasBirthday,
                                          hasFallbackPhoto: store.fallbackPhoto != nil, fallbackAvatar: fallbackAvatar, uploading: store.uploading))
        }

        let id = context.peerId
        let details = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: id), TelegramEngine.EngineData.Item.Peer.CachedData(id: id))
        store.disposables.add((details |> deliverOnMainQueue).start(next: { [weak store] birthday, cachedData in
            store?.hasBirthday = birthday != nil
            store?.fallbackPhoto = (cachedData as? CachedUserData)?.fallbackPhoto
            publish()
        }))
        media.fallbackUpload = { [weak store] active in
            store?.uploading = active
            publish()
        }
        observe = { update in
            store.push = update
            publish()
            return { store.push = nil }
        }
        select = { mode in
            switch mode {
            case "everybody": store.flow.step(.selectEverybody)
            case "contacts": store.flow.step(.selectContacts)
            case "nobody": store.flow.step(.selectNobody)
            default: break
            }
        }
        exceptions = { [store] call, list, title in
            guard let peers = store.edit.peers(list) else { return }
            store.flow.step(list.hasSuffix("enable") ? .openAlwaysAllow : .openNeverAllow)
            PrivacyExceptions(title: title, initialPeers: peers, premiumUsers: store.edit.premium(list), enableForBots: store.edit.bots(list)) { [weak store] updated in
                guard let store else { return }
                let result = updated.filter { $0.key.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace }
                Self.recordExceptionSteps(store.flow, before: Set(peers.keys), after: Set(result.keys))
                store.edit.set(list, result, chosen: result.count != updated.count)
                publish()
            }.open(context, from: call)
        }
        save = { selection, sending in
            _ = store.edit.changes(selection, in: context.engine.data).startStandalone(next: { changes in
                let privacy = context.engine.privacy, row = kind.rawValue
                if let discovery = changes.discovery { sending.send(privacy.updatePhoneNumberDiscovery(value: discovery), as: "discovery", for: [row]) }
                if let settings = changes.settings { sending.send(privacy.updateSelectiveAccountPrivacySettings(type: kind.update, settings: settings), as: row, for: [row]) }
                if let calls = changes.calls { sending.send(privacy.updateSelectiveAccountPrivacySettings(type: .voiceCallsP2P, settings: calls), as: "voiceCallsP2P", for: [row]) }
                if changes.global != nil { sending.edit(row) { [edit = store.edit] in $0 = edit.changes(selection, now: $0).global ?? $0 } }
                context.privacyStore?.updatePrivacySettings { $0.apply(changes, to: kind) }
                if changes.settings != nil, let mode = selection["setting"].flatMap({ PrivacyRule.Mode(rawValue: $0.text) }), let change = Self.analyticsSettingChange(kind: kind, mode: mode) {
                    Analytics.shared.send(AnalyticsEvents.settingsChange(change))
                }
                store.flow.finish(.success)
            })
        }
    }
}

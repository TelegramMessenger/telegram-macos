import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import InputDataUI
import AppAnalytics
import LoomCore

public final class PrivacyRuleDraft: LoomBoundLibrary {
    private let images: any LoomPeerAvatarSource, media: ProfileMedia, kind: SelectivePrivacySettingsKind
    private let observe: (@escaping (Value) -> Void) -> () -> Void
    private let select: (String) -> Void
    private let exceptions: (LoomCall, String, String) -> Void
    private let save: (LoomRecord) -> Void

    private static func draft(_ call: LoomCall) -> PrivacyRuleDraft? {
        call.ownerScreen?.hostObject("privacy.rule")
    }

    public static func observe(_ call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        draft(call)?.observe(update) ?? {}
    }

    public static func select(_ call: LoomCall, mode: String) { draft(call)?.select(mode) }
    public static func exceptions(_ call: LoomCall, list: String, title: String) {
        if let draft = draft(call) {
            draft.exceptions(call, list, title)
        } else if list == "enable", let screen = call.ownerScreen, let context = screen.account as? any AccountContextProtocol,
                  let fees: MessageFeeExceptions = screen.hostObject("feeExceptions") {
            PrivacyExceptions(title: title, initialPeers: fees.peers, feeExceptions: true) { [weak screen] peers in
                fees.peers = peers
                screen?.handle("exceptionsUpdated", [selectivePrivacyPeerUsers(peers), .bool(fees.changed)])
            }.open(context, from: call)
        }
    }
    public static func save(_ call: LoomCall, selection: LoomRecord) { draft(call)?.save(selection) }

    enum Mode: String {
        case everybody, contacts, nobody
    }

    final class Rule {
        let mode: Mode
        var allowed: [PeerId: SelectivePrivacyPeer] = [:]
        var denied: [PeerId: SelectivePrivacyPeer] = [:]
        var premium = false
        var bots = false
        var closeFriends = false

        init(_ value: SelectivePrivacySettings, p2p: Bool = false) {
            switch value {
            case let .enableEveryone(excluded):
                mode = .everybody
                denied = excluded
            case let .enableContacts(included, excluded, allowPremium, allowBots):
                mode = .contacts
                (allowed, denied) = (included, excluded)
                if !p2p { (premium, bots) = (allowPremium, allowBots) }
            case let .disableEveryone(included, friends, allowPremium, allowBots):
                mode = .nobody
                (allowed, closeFriends) = (included, friends)
                if !p2p { (premium, bots) = (allowPremium, allowBots) }
            }
        }

        func settings(_ mode: Mode) -> SelectivePrivacySettings {
            switch mode {
            case .everybody:
                return .enableEveryone(disableFor: denied)
            case .contacts:
                return .enableContacts(enableFor: allowed, disableFor: denied, enableForPremium: premium, enableForBots: bots)
            case .nobody:
                return .disableEveryone(enableFor: allowed, enableForCloseFriends: closeFriends, enableForPremium: premium, enableForBots: bots)
            }
        }
    }

    private final class Store {
        var hasBirthday = true
        var fallbackPhoto: TelegramMediaImage?
        var uploading = false
        var push: ((Value) -> Void)?
        let flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>
        let disposables = DisposableSet()

        init(flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>) {
            self.flow = flow
        }

        deinit {
            disposables.dispose()
            flow.finish(.abandoned)
        }
    }

    typealias Descriptor = (screen: AnalyticsScreen, rule: AnalyticsFlows.SettingsPrivacyRule.Rule?, update: UpdateSelectiveAccountPrivacySettingsType, path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings>)

    static func descriptor(_ kind: SelectivePrivacySettingsKind) -> Descriptor {
        switch kind {
        case .presence: return (.settingsPrivacyLastSeen, .lastSeen, .presence, \.presence)
        case .groupInvitations: return (.settingsPrivacyGroups, .groups, .groupInvitations, \.groupInvitations)
        case .voiceCalls: return (.settingsPrivacyCalls, .calls, .voiceCalls, \.voiceCalls)
        case .profilePhoto: return (.settingsPrivacyProfilePhoto, .profilePhoto, .profilePhoto, \.profilePhoto)
        case .forwards: return (.settingsPrivacyForwards, .forwards, .forwards, \.forwards)
        case .phoneNumber: return (.settingsPrivacyPhoneNumber, .phoneNumber, .phoneNumber, \.phoneNumber)
        case .voiceMessages: return (.settingsPrivacyVoiceMessages, .voiceMessages, .voiceMessages, \.voiceMessages)
        case .bio: return (.settingsPrivacyBio, .bio, .bio, \.bio)
        case .birthday: return (.settingsPrivacyBirthday, .birthday, .birthday, \.birthday)
        case .savedMusic: return (.settingsPrivacySavedMusic, nil, .savedMusic, \.savedMusic)
        case .gifts: return (.settingsPrivacyGifts, .gifts, .giftsAutoSave, \.giftsAutoSave)
        }
    }

    private static let giftFlags: [(String, TelegramDisallowedGifts)] = [("unlimited", .unlimited), ("limited", .limited), ("unique", .unique), ("premium", .premium), ("channel", .channel)]

    private static func gifts(_ gifts: TelegramDisallowedGifts) -> Value {
        .record(Dictionary(uniqueKeysWithValues: giftFlags.map { ($0, Value.bool(gifts.contains($1))) }))
    }

    private static func gifts(_ value: Value?) -> TelegramDisallowedGifts {
        guard case let .record(fields)? = value else { return [] }
        return TelegramDisallowedGifts(giftFlags.filter { fields[$0.0]?.isTruthy == true }.map { $0.1 })
    }

    private static func bool(_ value: Value?) -> Bool? {
        guard let value, value != .null else { return nil }
        return value.isTruthy
    }

    private static func recordExceptionSteps(_ flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>, before: Set<PeerId>, after: Set<PeerId>) {
        if !after.subtracting(before).isEmpty {
            flow.step(.addException)
        }
        if !before.subtracting(after).isEmpty {
            flow.step(.removeException)
        }
    }

    static func analyticsSettingChange(kind: SelectivePrivacySettingsKind, mode: Mode) -> AnalyticsSettingChange? {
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

    public func attach(_ screen: LoomScreenController) { _ = screen.hostObject("profile.media") { media } }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let input: PrivacyRuleInput = arguments.native("rule") else { return nil }
        let images = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let media = ProfileMedia(context: context)
        let (kind, current, callSettings, phoneDiscoveryEnabled, globalSettings, updated) = (input.kind, input.current, input.calls, input.discovery, input.global, input.updated)
        (self.images, self.media, self.kind) = (images, media, kind)
        let flow = AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>(engine: context.engine)
        if let rule = Self.descriptor(kind).rule {
            flow.set(rule: rule)
        }
        let store = Store(flow: flow)
        let rule = Rule(current)
        let calls = callSettings.map { Rule($0, p2p: true) }
        let initialCallSettings = calls.map { $0.settings($0.mode) }
        let initialPhoneDiscovery = phoneDiscoveryEnabled
        let initial: Value = .record([
            "setting": .string(rule.mode.rawValue),
            "p2p": calls.map { .string($0.mode.rawValue) } ?? .null,
            "discovery": phoneDiscoveryEnabled.map { .bool($0) } ?? .null,
            "hideReadTime": globalSettings.map { .bool($0.hideReadTime) } ?? .null,
            "gifts": globalSettings.map { Self.gifts($0.disallowedGifts) } ?? .null,
            "showGiftButton": globalSettings.map { .bool($0.displayGiftButton) } ?? .null,
        ])

        let publish: () -> Void = { [weak store] in
            guard let store else { return }
            let premium = context.isPremium
            var fallbackAvatar: Value = .null
            if kind == .profilePhoto, let photo = store.fallbackPhoto, let user = context.myPeer as? TelegramUser {
                images.update([user.withUpdatedPhoto(photo.representations)])
                fallbackAvatar = .string(LoomPeerAvatars.name(user.id))
            }
            store.push?(.record([
                "kind": .string(kind.rawValue), "premium": .bool(premium),
                "phone": kind == .phoneNumber ? (context.myPeer as? TelegramUser)?.phone.map { .string($0) } ?? .null : .null,
                "exceptionUsers": .record([
                    "disable": selectivePrivacyPeerUsers(rule.denied),
                    "enable": selectivePrivacyPeerUsers(rule.allowed),
                    "p2pDisable": selectivePrivacyPeerUsers(calls?.denied ?? [:]),
                    "p2pEnable": selectivePrivacyPeerUsers(calls?.allowed ?? [:]),
                ]),
                "enableForPremium": .bool(rule.premium),
                "enableForBots": .bool(rule.bots),
                "hasBirthday": .bool(store.hasBirthday),
                "hasFallbackPhoto": .bool(store.fallbackPhoto != nil),
                "fallbackAvatar": fallbackAvatar,
                "uploading": .bool(store.uploading),
                "initial": initial,
            ]))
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
            let target: Rule
            switch list {
            case "enable", "disable": target = rule
            case "p2p.enable", "p2p.disable":
                guard let calls else { return }
                target = calls
            default: return
            }
            let enable = list == "enable" || list == "p2p.enable"
            let isMain = target === rule
            let peerIds = enable ? target.allowed : target.denied
            store.flow.step(enable ? .openAlwaysAllow : .openNeverAllow)
            let premiumUsers: Bool? = enable && isMain && kind == .groupInvitations ? rule.premium : nil
            let enableForBots: Bool? = enable && isMain && kind == .gifts ? rule.bots : nil
            PrivacyExceptions(title: title, initialPeers: peerIds, premiumUsers: premiumUsers, enableForBots: enableForBots) { [weak store] updatedPeerIds in
                guard let store else { return }
                let result = updatedPeerIds.filter { $0.key.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace }
                Self.recordExceptionSteps(store.flow, before: Set(peerIds.keys), after: Set(result.keys))

                if enable {
                    target.allowed = result
                    for key in result.keys { target.denied.removeValue(forKey: key) }
                } else {
                    target.denied = result
                    for key in result.keys { target.allowed.removeValue(forKey: key) }
                }
                if enable && isMain {
                    rule.premium = updatedPeerIds[TelegramFilterCategory(category: .premiumUsers).id] != nil
                    rule.bots = updatedPeerIds[TelegramFilterCategory(category: .miniApps).id] != nil
                }
                publish()
            }.open(context, from: call)
        }
        save = { selection in
            guard let mode = selection["setting"].flatMap({ Mode(rawValue: $0.text) }) else { return }
            let callMode = selection["p2p"].flatMap { Mode(rawValue: $0.text) }
            let settings = rule.settings(mode)
            let callSettings = callMode.flatMap { calls?.settings($0) }
            let phoneDiscoveryEnabled = Self.bool(selection["discovery"])

            var updatedGlobalSettings = globalSettings
            if let hideReadTime = Self.bool(selection["hideReadTime"]) {
                updatedGlobalSettings?.hideReadTime = hideReadTime
            }
            updatedGlobalSettings?.disallowedGifts = Self.gifts(selection["gifts"])
            updatedGlobalSettings?.displayGiftButton = selection["showGiftButton"]?.isTruthy == true

            let settingsChanged = settings != current
            let callSettingsChanged = callSettings != initialCallSettings
            let phoneDiscoveryChanged = phoneDiscoveryEnabled != initialPhoneDiscovery
            let globalSettingsChanged = updatedGlobalSettings != globalSettings

            if settingsChanged || callSettingsChanged || phoneDiscoveryChanged || globalSettingsChanged {
                let privacy = context.engine.privacy
                if let phoneDiscoveryEnabled, phoneDiscoveryChanged {
                    _ = privacy.updatePhoneNumberDiscovery(value: phoneDiscoveryEnabled).startStandalone()
                }
                if settingsChanged {
                    _ = privacy.updateSelectiveAccountPrivacySettings(type: Self.descriptor(kind).update, settings: settings).startStandalone()
                }
                if let callSettings, callSettingsChanged {
                    _ = privacy.updateSelectiveAccountPrivacySettings(type: .voiceCallsP2P, settings: callSettings).startStandalone()
                }
                if let updatedGlobalSettings, globalSettingsChanged {
                    _ = privacy.updateGlobalPrivacySettings(settings: updatedGlobalSettings).startStandalone()
                }
                updated?(settings, callSettingsChanged ? callSettings : nil, phoneDiscoveryEnabled, globalSettingsChanged ? updatedGlobalSettings : nil)
                if settingsChanged, let change = Self.analyticsSettingChange(kind: kind, mode: mode) {
                    Analytics.shared.send(AnalyticsEvents.settingsChange(change))
                }
                store.flow.finish(.success)
            }
        }
    }
}

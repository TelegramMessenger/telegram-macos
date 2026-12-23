import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientAccount: LoomAppDataBackend {
    typealias Rule = (path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings>, type: UpdateSelectiveAccountPrivacySettingsType)

    private static let rules: [String: Rule] = [
        "presence": (\.presence, .presence), "groupInvitations": (\.groupInvitations, .groupInvitations), "voiceCalls": (\.voiceCalls, .voiceCalls), "profilePhoto": (\.profilePhoto, .profilePhoto),
        "forwards": (\.forwards, .forwards), "phoneNumber": (\.phoneNumber, .phoneNumber), "voiceMessages": (\.voiceMessages, .voiceMessages), "bio": (\.bio, .bio), "birthday": (\.birthday, .birthday),
        "savedMusic": (\.savedMusic, .savedMusic), "gifts": (\.giftsAutoSave, .giftsAutoSave),
    ]
    private static let giftKinds: [(String, TelegramDisallowedGifts)] = [("unlimited", .unlimited), ("limited", .limited), ("unique", .unique), ("premium", .premium), ("channel", .channel)]
    private static let reactionSources: [(String, PeerReactionNotificationSettings.Sources)] = [("everyone", .everyone), ("contacts", .contacts), ("nobody", .nobody)]

    let hub = LoomAppDataHub()
    let engine: TelegramEngine
    weak var pages: ClientPages?
    let account: Account
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let sample: Bool
    private let proxy: Signal<Value, NoError>
    private let sessions: ActiveSessionsContext
    private let web: WebSessionsContext
    private let blocked: BlockedPeersContext
    private let privacy = Promise<AccountPrivacySettings?>(nil)
    private let twoStep = Promise<Bool?>(nil)
    private let content = Promise<ContentSettingsConfiguration?>(nil)
    private let rule = Promise<Value>(.null)
    private var known: AccountPrivacySettings?
    private var listed: [RecentAccountSession] = []
    private let environment = LoomSessionEnvironment(renamed: nil, custom: nil, limit: 32, monochrome: false, language: "en")
    private var ruleKind = ""
    private let watching = DisposableSet()
    private(set) lazy var peers: ClientPeers = sample ? ClientSamplePeers(account.postbox, own: account.peerId, labels: labels) : ClientEnginePeers(engine)
    lazy var editing = ClientEditing(account, engine: engine, labels: labels, avatars: avatars, profiles: sample ? ClientSampleProfiles(account, engine) : ClientEngineProfiles(engine), birthdayRule: privacy.get() |> map { $0?.birthday })

    init(_ account: Account, labels: ClientLabels, avatars: ClientAvatars, sample: Bool, proxy: Signal<Value, NoError>) {
        (self.account, self.labels, self.avatars, self.sample, self.proxy) = (account, labels, avatars, sample, proxy)
        engine = TelegramEngine(account: account)
        sessions = engine.privacy.activeSessions()
        web = engine.privacy.webSessions()
        blocked = BlockedPeersContext(account: account, subject: .blocked)
        privacy.set(sample ? .single(ClientSample.privacy) : .single(nil) |> then(engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        content.set(.single(nil) |> then(contentSettingsConfiguration(network: account.network) |> map(Optional.init)))
        watching.add((privacy.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.known = $0 }))
        watching.add((sessions.state |> deliverOnMainQueue).start(next: { [weak self] in self?.listed = $0.sessions }))
        refreshTwoStep()
    }

    deinit { watching.dispose() }

    func setting(_ key: String) -> LoomAppSetting? { nil }

    func present(_ native: Any, for call: LoomCall) {}

    private func refreshTwoStep() {
        guard !sample else { return twoStep.set(.single(true)) }
        twoStep.set(engine.auth.twoStepVerificationConfiguration() |> map { configuration in
            if case .set = configuration { return true }
            return false
        })
    }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let values = read(request.fields) else { return {} }
        let disposable = (values |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) })
        return { disposable.dispose() }
    }

    private func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case .settingsSidebar: return sidebar()
        case let .peer(id): return Int64(id).map { people([PeerId($0)]) |> map { $0.asList?.first ?? .null } }
        case .me, .profile, .chat, .usernames, .checkUsername, .checkPublicName, .visibility: return editing.read(fields)
        case .settingsDestination: return pages?.destination.get()
        case .privacyState: return privacyState()
        case .privacyRule: return rule.get()
        case .sessions: return sample ? .single(ClientSample.sessions) : sessions.state |> map(environment.list)
        case let .session(id):
            return sample ? .single(ClientSample.session(id)) : sessions.state |> map { [environment] state in state.sessions.first { String($0.hash) == id }.map(environment.details) ?? .null }
        case .archiveSettings:
            return privacy.get() |> map { settings in
                guard let global = settings?.globalSettings else { return .null }
                return ["keepArchivedUnmuted": .bool(global.keepArchivedUnmuted), "keepArchivedFolders": .bool(global.keepArchivedFolders), "automaticallyArchiveAndMuteNonContacts": .bool(global.automaticallyArchiveAndMuteNonContacts)]
            }
        case .defaultTimer:
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.GlobalAutoremoveTimeout()) |> map { ["seconds": .int(Int($0 ?? 0))] }
        case .blockedPeers: return blockedPeers()
        case .notificationPreferences: return notifications()
        case let .config(key): return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()) |> map { ($0.data?[key] as? Bool).map { .bool($0) } ?? .null }
        case .reactionNotifications:
            return globalNotifications |> map { global in
                let sender = global.reactionSettings.hideSender
                return ["loaded": true, "messages": .string(Self.source(global)), "hideSender": .string(sender == .hide ? "hide" : sender == .show ? "show" : "default"), "sound": "default", "appTone": "default", "defaultCloud": .null]
            }
        case .info: return .single(["name": "Telegram", "version": .string(ClientApp.version), "build": "0", "channel": "PORTABLE", "liquidGlass": false, "arch": ""])
        default: return nil
        }
    }

    private var sessionCount: Signal<Int, NoError> { sample ? .single(ClientSample.sessions.fields?["sessions"]?.asList?.count ?? 0) : sessions.state |> map { $0.sessions.count } |> distinctUntilChanged }

    private func sidebar() -> Signal<Value, NoError> {
        let labels = labels, avatars = avatars
        let own = account.postbox.peerView(id: account.peerId) |> map { peerViewMainPeer($0) as? TelegramUser } |> deliverOnMainQueue
        return combineLatest(own, sessionCount, proxy) |> map { user, count, proxy in
            guard let user else { return ["ready": false] }
            func text(_ value: String?) -> Value { value.map { .string($0) } ?? .null }
            return [
                "ready": true, "g": 1, "premiumBlocked": true, "starsBlocked": true, "isPremium": false, "accounts": [], "addAccountCount": .null, "sessions": .int(count), "filters": false, "language": "", "proxy": proxy,
                "skin": ["order": ["notifications", "privacy", "sessions"]],
                "header": ["user": ["firstName": text(user.firstName), "lastName": text(user.lastName), "phone": text(user.phone)], "username": text(user.addressName), "avatar": .string(avatars.name(user)), "video": "", "markWidth": 0,
                           "verified": .bool(user.isVerified), "premium": .bool(user.isPremium)],
            ]
        }
    }

    private func privacyState() -> Signal<Value, NoError> {
        let web = sample ? Signal<Int, NoError>.single(0) : .single(0) |> then(web.state |> map { $0.sessions.count } |> distinctUntilChanged)
        let blocked: Signal<Int?, NoError> = sample ? .single(1) : .single(nil) |> then(blocked.state |> map { $0.totalCount } |> distinctUntilChanged)
        return combineLatest(combineLatest(privacy.get(), twoStep.get(), content.get()), combineLatest(web, blocked, engine.peers.recentPeers(), sessionCount)) |> map { first, second in
            let (privacy, twoStep, content) = first, (web, blocked, recent, sessions) = second
            var suggestions = true
            if case .disabled = recent { suggestions = false }
            return [
                "loaded": .bool(privacy != nil), "twoStepSet": twoStep.map { .bool($0) } ?? .null, "appStore": false, "passkeyOptions": [:], "passcode": false, "blocked": blocked.map { .int($0) } ?? .null, "security": ["sessions": .int(sessions)],
                "debug": false, "languageCode": "en", "privacy": privacy.map(Self.record) ?? .null, "canAdjustSensitiveContent": content.map { .bool($0.canAdjustSensitiveContent) } ?? .null,
                "sensitiveContentEnabled": content.map { .bool($0.sensitiveContentEnabled) } ?? .null, "suggestions": .bool(suggestions), "webSessions": .bool(web > 0), "webSessionCount": .int(web),
            ]
        }
    }

    private static func users(_ peers: [PeerId: SelectivePrivacyPeer]) -> Value { .list(peers.values.map { .int($0.userCount) }) }

    private static func record(_ privacy: AccountPrivacySettings) -> Value {
        var fields: [String: Value] = ["messageAutoremoveTimeout": privacy.messageAutoremoveTimeout.map { .int(Int($0)) } ?? .null, "accountRemovalTimeout": .int(Int(privacy.accountRemovalTimeout))]
        for (name, rule) in rules {
            let parts = ClientRule(privacy[keyPath: rule.path])
            fields[name] = ["mode": .string(parts.mode), "allowed": users(parts.allowed), "denied": users(parts.denied), "premium": .bool(parts.premium)]
        }
        switch privacy.globalSettings.nonContactChatsPrivacy {
        case .everybody: fields["messages"] = ["mode": "everyone", "price": 0]
        case .requirePremium: fields["messages"] = ["mode": "contacts", "price": 0]
        case let .paidMessages(amount): fields["messages"] = ["mode": "paid", "price": .int(Int(amount.value))]
        }
        return .record(LoomRecord(fields))
    }

    private func blockedPeers() -> Signal<Value, NoError> {
        guard sample else { return blocked.state |> map { Self.blocked($0.peers.compactMap(\.peer), loading: $0.isLoadingMore, more: $0.canLoadMore) } }
        return account.postbox.transaction { transaction in Self.blocked(ClientSample.blocked.compactMap(transaction.getPeer), loading: false, more: false) }
    }

    private static func blocked(_ peers: [Peer], loading: Bool, more: Bool) -> Value {
        ["loading": .bool(loading), "canLoadMore": .bool(more), "ids": .list(peers.map { .string(String($0.id.toInt64())) })]
    }

    func people(_ ids: [PeerId]) -> Signal<Value, NoError> {
        combineLatest(ids.map { account.postbox.peerView(id: $0) }) |> deliverOnMainQueue |> map { [labels, avatars] views in
            .list(views.compactMap { view -> Value? in
                guard let peer = peerViewMainPeer(view) else { return nil }
                let user = peer as? TelegramUser
                return ["id": .string(String(peer.id.toInt64())), "title": .string(labels.person(peer)), "status": .string(labels.status(view)), "statusColor": "secondary", "username": .string(peer.addressName ?? ""),
                        "avatar": .string(avatars.name(peer)), "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
                        "bot": .bool(user?.botInfo != nil), "user": .bool(user != nil), "group": .bool(labels.isGroup(peer)), "channel": .bool(peer is TelegramChannel && !labels.isGroup(peer))]
            })
        }
    }

    private static func source(_ settings: GlobalNotificationSettingsSet) -> String { reactionSources.first { $0.1 == settings.reactionSettings.messages }?.0 ?? "contacts" }

    private var globalNotifications: Signal<GlobalNotificationSettingsSet, NoError> {
        account.postbox.preferencesView(keys: [PreferencesKeys.globalNotifications]) |> map { $0.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self)?.effective ?? GlobalNotificationSettingsSet.defaultSettings }
    }

    private func notifications() -> Signal<Value, NoError> {
        let labels = labels, exceptions: Signal<[Value], NoError> = sample ? .single([]) : .single([]) |> then(engine.peers.notificationExceptionsList() |> map { list in
            list.settings.compactMap { id, settings -> Value? in
                guard let peer = list.peers[id]?._asPeer() else { return nil }
                let kind = peer is TelegramUser ? "user" : peer is TelegramSecretChat ? "secretChat" : peer is TelegramGroup ? "legacyGroup" : labels.isGroup(peer) ? "supergroup" : "broadcast"
                var mute = "default"
                if case .muted = settings.muteState { mute = "muted" } else if case .unmuted = settings.muteState { mute = "unmuted" }
                return ["kind": .string(kind), "mute": .string(mute), "sound": "default", "storyMute": "default", "storyHideSender": "default", "storySound": "default"]
            }
        })
        return combineLatest(globalNotifications, exceptions) |> map { global, exceptions in
            let stories = global.privateChats.storySettings.mute
            return [
                "loaded": true, "authorization": "authorized", "accountCount": 1, "allAccounts": true, "privateChatsEnabled": .bool(global.privateChats.enabled), "groupChatsEnabled": .bool(global.groupChats.enabled),
                "channelsEnabled": .bool(global.channels.enabled), "storiesMute": .string(stories == .muted ? "muted" : stories == .unmuted ? "unmuted" : "default"),
                "reactionMessages": .string(Self.source(global)), "contactsJoined": .bool(global.contactsJoined), "exceptions": .list(exceptions),
                "enabled": false, "previews": false, "tone": "none", "attention": false, "showNotificationsOutOfFocus": true, "inAppSounds": false, "badge": false, "unreadTags": [], "unreadCountCategory": "chats",
            ]
        }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        func run<T, E>(_ signal: Signal<T, E>) { let _ = signal.start() }
        switch request.fields {
        case let .openSection(id, _): pages?.section(id)
        case let .openSectionScreen(screen): if let screen { pages?.open(screen) }
        case let .openPrivacy(kind): open(kind)
        case let .openPeer(id): if let id = Int64(id) { pages?.profile(PeerId(id)) }
        case let .setUsername(name): let _ = (editing.setUsername(name) |> deliverOnMainQueue).start(error: { [weak pages, labels] in pages?.ask($0.dialog(labels)) })
        case .profileLimit: pages?.ask(ClientDialog(text: editing.aboutLimit, single: true))
        case .openBirthdayPrivacy: open("birthday")
        case .openProfileColors, .pickBirthday, .pickAvatar: pages?.unavailable()
        case .setAvatarActive, .cancelAvatar, .disposeAvatar: break
        case .refreshTwoStep: refreshTwoStep()
        case .reloadSessions: sessions.loadMore()
        case .loadBlockedPeers: blocked.loadMore()
        case let .savePrivacyRule(selection): save(selection)
        case let .setAccountTimeout(seconds):
            change { $0.accountRemovalTimeout = Int32(clamping: seconds) }
            run(engine.privacy.updateAccountRemovalTimeout(timeout: Int32(clamping: seconds)))
        case let .setSensitiveContent(on): run(updateRemoteContentSettingsConfiguration(postbox: account.postbox, network: account.network, sensitiveContentEnabled: on))
        case let .setSuggestions(on): run(engine.peers.updateRecentPeersEnabled(enabled: on))
        case let .setArchiveField(key, on): updateGlobal { settings in
            switch key {
            case "keepArchivedUnmuted": settings.keepArchivedUnmuted = on
            case "keepArchivedFolders": settings.keepArchivedFolders = on
            default: settings.automaticallyArchiveAndMuteNonContacts = on
            }
        }
        case let .setReactionNotifications(from): if let source = Self.reactionSources.first(where: { $0.0 == from })?.1 { notify { $0.reactionSettings.messages = source } }
        case .toggleReactionSender: notify { $0.reactionSettings.hideSender = $0.reactionSettings.hideSender == .hide ? .show : .hide }
        case .toggleNotification(key: "contactsJoined"): notify { $0.contactsJoined.toggle() }
        case let .toggleNotificationCategory(category): notify { settings in
            switch category {
            case "privateChats": settings.privateChats.enabled.toggle()
            case "groupChats": settings.groupChats.enabled.toggle()
            case "channels": settings.channels.enabled.toggle()
            default: settings.privateChats.storySettings.mute = settings.privateChats.storySettings.mute == .unmuted ? .default : .unmuted
            }
        }
        case .resetNotifications: run(resetPeerNotificationSettings(network: account.network))
        default: Log.note("no action: \(request.operation.rawValue)")
        }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) {
        func finish<T, E>(_ signal: Signal<T, E>, _ code: @escaping (E) -> String = { _ in "error" }) {
            let _ = (signal |> deliverOnMainQueue).start(error: { call.fail(.string(code($0))) }, completed: { call.reply(.null) })
        }
        func session(_ error: TerminateSessionError) -> String { error == .freshReset ? "freshReset" : "error" }
        if let answer = editing.write(request.fields) {
            var result = Value.null
            let _ = (answer |> deliverOnMainQueue).start(next: { result = $0 }, error: { _ in call.fail(.string("generic")) }, completed: { call.reply(result) })
            return
        }
        switch request.fields {
        case let .openSettingsHelp(kind, _):
            pages?.help(kind)
            call.reply(.null)
        case let .terminateSession(id): finish(sessions.remove(hash: Int64(id) ?? 0), session)
        case .terminateOthers: finish(sessions.removeOther(), session)
        case let .setSessionTTL(days): finish(sessions.updateAuthorizationTTL(days: Int32(clamping: days)))
        case let .setAcceptance(id, setting, accepts):
            guard let item = listed.first(where: { String($0.hash) == id }) else { return call.fail(.string("error")) }
            finish(setting == "secret" ? sessions.updateSessionAcceptsSecretChats(item, accepts: accepts) : sessions.updateSessionAcceptsIncomingCalls(item, accepts: accepts))
        case let .unblock(id): finish(blocked.remove(peerId: PeerId(Int64(id) ?? 0))) { _ in "failed" }
        case .clearDrafts: finish(engine.messages.clearCloudDraftsInteractively())
        default: call.fail(.string("unsupported"))
        }
    }

    private func change(_ update: (inout AccountPrivacySettings) -> Void) {
        guard var settings = known else { return }
        update(&settings)
        known = settings
        privacy.set(.single(settings))
    }

    private func updateGlobal(_ update: (inout GlobalPrivacySettings) -> Void) {
        change { update(&$0.globalSettings) }
        if let settings = known?.globalSettings { let _ = engine.privacy.updateGlobalPrivacySettings(settings: settings).start() }
    }

    private func notify(_ update: @escaping (inout GlobalNotificationSettingsSet) -> Void) {
        let _ = updateGlobalNotificationSettingsInteractively(postbox: account.postbox) { settings in
            var settings = settings
            update(&settings)
            return settings
        }.start()
    }

    private func open(_ kind: String) {
        guard let settings = known else { return }
        switch kind {
        case "globalTimer":
            let choices: [Int32] = [0, 86400, 604_800, 2_678_400]
            let current = settings.messageAutoremoveTimeout ?? 0
            pages?.choose(choices.map { ["id": .int(Int($0)), "title": .string($0 == 0 ? labels.text("PrivacySettings.GlobalTimer.Never") : labels.span($0)), "checked": .bool($0 == current)] }) { [weak self] pick in
                let seconds = Int32(clamping: pick.asInt ?? 0)
                self?.change { $0.messageAutoremoveTimeout = seconds == 0 ? nil : seconds }
                let _ = self?.engine.privacy.updateGlobalMessageRemovalTimeout(timeout: seconds == 0 ? nil : seconds).start()
            }
        case "messages":
            let current = settings.globalSettings.nonContactChatsPrivacy
            let choices: [(GlobalPrivacySettings.NonContactChatsPrivacy, String)] = [(.everybody, "PrivacySettings.Messages.All"), (.requirePremium, "PrivacySettings.Messages.MyContacts")]
            pages?.choose(choices.enumerated().map { ["id": .int($0.offset), "title": .string(labels.text($0.element.1)), "checked": .bool($0.element.0 == current)] }) { [weak self] pick in
                let choice = choices[pick.asInt == 1 ? 1 : 0].0
                self?.change { $0.globalSettings.nonContactChatsPrivacy = choice }
                let _ = self?.engine.privacy.updateNonContactChatsPrivacy(value: choice).start()
            }
        default:
            guard let path = Self.rules[kind]?.path else { return Log.note("no page: \(kind)") }
            ruleKind = kind
            let rule = ClientRule(settings[keyPath: path]), calls = kind == "voiceCalls" ? ClientRule(settings.voiceCallsP2P) : nil, global = settings.globalSettings
            let postbox = account.postbox, id = account.peerId
            self.rule.set(postbox.transaction { transaction -> Value in
                let user = transaction.getPeer(id) as? TelegramUser, birthday = (transaction.getPeerCachedData(peerId: id) as? CachedUserData)?.birthday
                return [
                    "kind": .string(kind), "premium": .bool(user?.isPremium == true), "phone": kind == "phoneNumber" ? user?.phone.map { .string($0) } ?? .null : .null, "enableForPremium": .bool(rule.premium), "enableForBots": .bool(rule.bots),
                    "exceptionUsers": ["disable": Self.users(rule.denied), "enable": Self.users(rule.allowed), "p2pDisable": Self.users(calls?.denied ?? [:]), "p2pEnable": Self.users(calls?.allowed ?? [:])],
                    "hasBirthday": .bool(birthday != nil), "hasFallbackPhoto": false, "fallbackAvatar": "", "uploading": false,
                    "initial": ["setting": .string(rule.mode), "p2p": calls.map { .string($0.mode) } ?? .null, "discovery": kind == "phoneNumber" ? .bool(settings.phoneDiscoveryEnabled) : .null, "hideReadTime": .bool(global.hideReadTime),
                                "gifts": .record(LoomRecord(Dictionary(uniqueKeysWithValues: Self.giftKinds.map { ($0.0, Value.bool(global.disallowedGifts.contains($0.1))) }))), "showGiftButton": .bool(global.displayGiftButton)],
                ]
            })
            pages?.open("settings.privacy.selective")
        }
    }

    private func save(_ selection: LoomRecord) {
        guard let rule = Self.rules[ruleKind], let settings = known else { return }
        func update(_ path: WritableKeyPath<AccountPrivacySettings, SelectivePrivacySettings>, _ type: UpdateSelectiveAccountPrivacySettingsType, _ mode: String?) {
            guard let mode else { return }
            let next = ClientRule(settings[keyPath: path]).settings(mode)
            guard next != settings[keyPath: path] else { return }
            change { $0[keyPath: path] = next }
            let _ = engine.privacy.updateSelectiveAccountPrivacySettings(type: type, settings: next).start()
        }
        update(rule.path, rule.type, selection["setting"]?.asString)
        if ruleKind == "voiceCalls" { update(\.voiceCallsP2P, .voiceCallsP2P, selection["p2p"]?.asString) }
        if ruleKind == "phoneNumber", let discovery = selection["discovery"], discovery != .null, discovery.isTruthy != settings.phoneDiscoveryEnabled {
            change { $0.phoneDiscoveryEnabled = discovery.isTruthy }
            let _ = engine.privacy.updatePhoneNumberDiscovery(value: discovery.isTruthy).start()
        }
        var global = settings.globalSettings
        if ruleKind == "presence", let hide = selection["hideReadTime"], hide != .null { global.hideReadTime = hide.isTruthy }
        if ruleKind == "gifts", let gifts = selection["gifts"]?.fields {
            global.disallowedGifts = TelegramDisallowedGifts(Self.giftKinds.filter { gifts[$0.0]?.isTruthy == true }.map(\.1))
            global.displayGiftButton = selection["showGiftButton"]?.isTruthy == true
        }
        if global != settings.globalSettings { updateGlobal { $0 = global } }
    }
}

struct ClientRule {
    var mode = "everybody"
    var allowed: [PeerId: SelectivePrivacyPeer] = [:]
    var denied: [PeerId: SelectivePrivacyPeer] = [:]
    var premium = false
    var bots = false
    var friends = false

    init(_ settings: SelectivePrivacySettings) {
        switch settings {
        case let .enableEveryone(excluded): denied = excluded
        case let .enableContacts(included, excluded, premium, bots): (mode, allowed, denied, self.premium, self.bots) = ("contacts", included, excluded, premium, bots)
        case let .disableEveryone(included, friends, premium, bots): (mode, allowed, self.friends, self.premium, self.bots) = ("nobody", included, friends, premium, bots)
        }
    }

    func settings(_ mode: String) -> SelectivePrivacySettings {
        switch mode {
        case "contacts": return .enableContacts(enableFor: allowed, disableFor: denied, enableForPremium: premium, enableForBots: bots)
        case "nobody": return .disableEveryone(enableFor: allowed, enableForCloseFriends: friends, enableForPremium: premium, enableForBots: bots)
        default: return .enableEveryone(disableFor: denied)
        }
    }
}

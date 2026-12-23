import ClientSession
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientAccount: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    let engine: TelegramEngine
    weak var pages: ClientPages? { didSet { folders.pages = pages } }
    var registerSticker: ((TelegramMediaFile) -> String)?
    let account: Account
    private let accounts: Signal<[ClientSession.AccountInfo], NoError>
    let labels: ClientLabels
    private let avatars: ClientAvatars
    private let sample: Bool
    private let proxy: Signal<Value, NoError>
    private let sessions: ActiveSessionsContext
    private let web: WebSessionsContext
    private let blocked: BlockedPeersContext
    private let categories: ClientNotificationCategories
    let preferences: ClientPreferences
    let stickers: ClientStickers
    private let privacy = Promise<AccountPrivacySettings?>(nil)
    private let twoStep = Promise<Bool?>(nil)
    private let content = Promise<ContentSettingsConfiguration?>(nil)
    private let rules: ClientPrivacyRules
    let folders: ClientFolderSettings
    private let passwords: any LoomPasswordRequests
    private lazy var contacts = ClientContacts(account, engine: engine, labels: labels, avatars: avatars, sample: sample)
    private var known: AccountPrivacySettings?
    private var listed: [RecentAccountSession] = []
    private var sampleWebItems = ClientSample.webSessions
    private let sampleWeb = ValuePromise(ClientSample.webSessions, ignoreRepeated: false)
    private let environment = LoomSessionEnvironment(renamed: nil, custom: nil, limit: 32, monochrome: false, language: ClientLanguage.system.identifier)
    private let watching = DisposableSet()
    lazy var groups: ClientGroups = sample ? ClientSampleGroups(account.postbox, own: account.peerId) : ClientEngineGroups(engine)
    private(set) lazy var creation = ClientCreation(self, avatars: avatars)
    private(set) lazy var peers: ClientPeers = sample ? ClientSamplePeers(account.postbox, own: account.peerId, labels: labels) : ClientEnginePeers(engine)
    private(set) lazy var topics = ClientTopicWrites(engine, store: sample ? ClientSampleTopics(account) : ClientEngineTopics(engine))
    private(set) lazy var schedule: ClientSchedule = sample ? ClientSampleSchedule(account.postbox) : ClientEngineSchedule(engine)
    lazy var editing = ClientEditing(account, engine: engine, labels: labels, avatars: avatars, profiles: sample ? ClientSampleProfiles(account, engine) : ClientEngineProfiles(engine), birthdayRule: privacy.get() |> map { $0?.birthday })

    init(_ account: Account, accounts: Signal<[ClientSession.AccountInfo], NoError>, labels: ClientLabels, avatars: ClientAvatars, sample: Bool, proxy: Signal<Value, NoError>, manager: AccountManager<TelegramAccountManagerTypes>? = nil) {
        (self.account, self.labels, self.avatars, self.sample, self.proxy) = (account, labels, avatars, sample, proxy)
        self.accounts = accounts
        engine = TelegramEngine(account: account)
        sessions = engine.privacy.activeSessions()
        web = engine.privacy.webSessions()
        blocked = BlockedPeersContext(account: account, subject: .blocked)
        categories = ClientNotificationCategories(account, engine: engine, labels: labels, avatars: avatars, sample: sample)
        preferences = ClientPreferences(account: account, engine: engine, manager: manager, sample: sample)
        stickers = ClientStickers(account: account, engine: engine, sample: sample)
        rules = ClientPrivacyRules(account, labels: labels, avatars: avatars)
        folders = ClientFolderSettings(account, engine: engine, labels: labels, avatars: avatars, requests: sample ? ClientSampleFolderLinks(engine) : LoomFolderSharingEngine(engine), store: { sample ? .complete() : $0.peers.requestUpdateChatListFilter(id: $1.id, filter: $1) })
        passwords = sample ? ClientSamplePasswords() : engine.auth
        privacy.set(sample ? .single(ClientSample.privacy) : .single(nil) |> then(engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        content.set(.single(nil) |> then(contentSettingsConfiguration(network: account.network) |> map(Optional.init)))
        watching.add((privacy.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.known = $0 }))
        watching.add((sessions.state |> deliverOnMainQueue).start(next: { [weak self] in self?.listed = $0.sessions }))
        refreshTwoStep()
    }

    deinit { watching.dispose() }

    func setting(_ key: String) -> LoomAppSetting? { stickers.setting(key) ?? preferences.setting(key) }

    func present(_ native: Any, for call: LoomCall) {
        if let peers = native as? [Peer] {
            for peer in peers { _ = avatars.name(peer) }
        } else if let files = native as? [TelegramMediaFile] {
            for file in files { _ = registerSticker?(file) }
        }
    }

    private func refreshTwoStep() {
        twoStep.set(passwords.twoStepVerificationConfiguration() |> map { configuration in
            if case .set = configuration { return true }
            return false
        })
    }

    private lazy var invites = ClientInviteLinks(account, engine: engine, avatars: avatars, sample: sample)

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        if let signal = invites.read(request.fields) {
            let disposable = (signal |> deliverOnMainQueue).start(next: emit)
            return { disposable.dispose() }
        }
        if let updates = stickers.read(request.fields) {
            let disposable = (updates |> deliverOnMainQueue).start(next: emit)
            return { disposable.dispose() }
        }
        guard let values = read(request.fields) else { return {} }
        let disposable = (values |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) })
        return { disposable.dispose() }
    }

    func startScoped(_ request: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        if case .foldersList = request.fields { return folders.startList(call, emit) }
        return start(request) { emit($0.value) }
    }

    func startScoped(_ request: LoomReadRequest, for call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        if case .folderEditorState = request.fields { return folders.startEditor(call, emit) }
        return start(request, emit)
    }

    private func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case .limits: return combineLatest(folders.limits, creation.limits) |> map { .record(LoomRecord($0.fields?.merging($1) { $1 } ?? $1)) }
        case .settingsSidebar: return sidebar()
        case let .peer(id): return Int64(id).map { people([PeerId($0)]) |> map { $0.asList?.first ?? .null } }
        case .me, .profile, .chat, .usernames, .checkUsername, .checkPublicName, .visibility: return editing.read(fields)
        case .settingsDestination: return pages?.destination.get()
        case .location: return pages?.location.get()
        case .privacyState: return privacyState()
        case .privacyRule: return rules.value
        case .sessions: return sample ? .single(ClientSample.sessions) : sessions.state |> map(environment.list)
        case let .session(id):
            return sample ? .single(ClientSample.session(id)) : sessions.state |> map { [environment] state in state.sessions.first { String($0.hash) == id }.map(environment.details) ?? .null }
        case .webSessions: return webSessionsState()
        case .archiveSettings:
            return privacy.get() |> map { settings in
                guard let global = settings?.globalSettings else { return .null }
                return ["keepArchivedUnmuted": .bool(global.keepArchivedUnmuted), "keepArchivedFolders": .bool(global.keepArchivedFolders), "automaticallyArchiveAndMuteNonContacts": .bool(global.automaticallyArchiveAndMuteNonContacts)]
            }
        case .defaultTimer: return defaultTimer |> map { ["seconds": .int(Int($0))] }
        case .blockedPeers: return blockedPeers()
        case .languages: return preferences.languages()
        case .notificationPreferences: return notifications()
        case let .config(key):
            if sample, key == "autoarchive_setting_available" { return .single(.bool(true)) }
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()) |> map { Self.configValue($0.data?[key]) }
        case .info: return .single(["name": "Telegram", "version": .string(ClientApp.version), "build": "0", "channel": "PORTABLE", "liquidGlass": false, "arch": ""])
        default: return creation.read(fields) ?? contacts.read(fields) ?? categories.read(fields) ?? topics.read(fields)
        }
    }

    var defaultTimer: Signal<Int32, NoError> {
        if sample { return privacy.get() |> map { $0?.messageAutoremoveTimeout ?? 0 } }
        return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.GlobalAutoremoveTimeout()) |> map { $0 ?? 0 }
    }

    private var sessionCount: Signal<Int, NoError> { sample ? .single(ClientSample.sessions.fields?["sessions"]?.asList?.count ?? 0) : sessions.state |> map { $0.sessions.count } |> distinctUntilChanged }

    private func sidebar() -> Signal<Value, NoError> {
        let avatars = avatars, id = account.id
        return combineLatest(queue: .mainQueue(), accounts, sessionCount, proxy, preferences.languageName) |> map { accounts, count, proxy, language in
            guard let user = accounts.first(where: { $0.account.id == id })?.user else { return ["ready": false] }
            func text(_ value: String?) -> Value { value.map { .string($0) } ?? .null }
            avatars.setAccounts(accounts)
            let rows = accounts.map { info -> Value in
                let peer = info.user
                return ["id": .string(String(info.account.id.int64)), "avatar": .string(ClientAvatars.accountName(info.account.id)),
                        "user": ["firstName": text(peer?.firstName), "lastName": text(peer?.lastName), "phone": text(peer?.phone)],
                        "testing": .bool(info.account.testingEnvironment), "premium": .bool(peer?.isPremium == true), "verified": .bool(peer?.isVerified == true), "unread": .int(info.unread), "markWidth": 0]
            }
            let premium = accounts.contains { $0.user?.isPremium == true }
            return [
                "ready": true, "g": 1, "premiumBlocked": true, "starsBlocked": true, "isPremium": .bool(user.isPremium), "accounts": .list(rows),
                "accountPicker": ["currentId": .string(String(id.int64)), "normalLimit": .int(ClientSession.normalAccountLimit), "premiumBlocked": .bool(!premium)],
                "decimalSeparator": .string(Locale.current.decimalSeparator ?? "."), "sessions": .int(count), "filters": true, "language": .string(language), "proxy": proxy,
                "skin": ["order": ["notifications", "privacy", "sessions", "filters", "language", "stickers"]],
                "header": ["user": ["firstName": text(user.firstName), "lastName": text(user.lastName), "phone": text(user.phone)], "username": text(user.addressName), "avatar": .string(avatars.name(user)), "video": "", "markWidth": 0,
                           "verified": .bool(user.isVerified), "premium": .bool(user.isPremium)],
            ]
        }
    }

    private func privacyState() -> Signal<Value, NoError> {
        if !sample, let known { privacy.set(.single(known) |> then(engine.privacy.requestAccountPrivacySettings() |> map(Optional.init))) }
        let web = sample ? sampleWeb.get() |> map(\.count) : .single(0) |> then(web.state |> map { $0.sessions.count } |> distinctUntilChanged)
        let blocked: Signal<Int?, NoError> = sample ? .single(1) : .single(nil) |> then(blocked.state |> map { $0.totalCount } |> distinctUntilChanged)
        return combineLatest(combineLatest(privacy.get(), twoStep.get(), content.get()), combineLatest(web, blocked, engine.peers.recentPeers(), sessionCount)) |> map { first, second in
            let (privacy, twoStep, content) = first, (web, blocked, recent, sessions) = second
            var suggestions = true
            if case .disabled = recent { suggestions = false }
            return [
                "loaded": .bool(privacy != nil), "twoStepSet": twoStep.map { .bool($0) } ?? .null, "appStore": false, "passkeyOptions": [:], "passcode": false, "blocked": blocked.map { .int($0) } ?? .null, "security": ["sessions": .int(sessions)],
                "debug": false, "languageCode": .string(ClientLanguage.system.identifier), "privacy": privacy.map(Self.record) ?? .null, "canAdjustSensitiveContent": content.map { .bool($0.canAdjustSensitiveContent) } ?? .null,
                "sensitiveContentEnabled": content.map { .bool($0.sensitiveContentEnabled) } ?? .null, "suggestions": .bool(suggestions), "webSessions": .bool(web > 0), "webSessionCount": .int(web),
            ]
        }
    }

    static func configValue(_ value: Any?, depth: Int = 0) -> Value {
        guard depth < 8, let value else { return .null }
        if type(of: value) == Bool.self, let flag = value as? Bool { return .bool(flag) }
        if let number = value as? NSNumber {
            if [66, 99].contains(number.objCType.pointee) { return .bool(number.boolValue) }
            let double = number.doubleValue
            if double.isFinite, double.rounded() == double, abs(double) < 9.0e15 { return .int(Int(double)) }
            return double.isFinite ? .double(double) : .null
        }
        switch value {
        case let number as Int: return .int(number)
        case let number as Int32: return .int(Int(number))
        case let number as Int64: return .int(Int(clamping: number))
        case let number as Double:
            if number.isFinite, number.rounded() == number, abs(number) < 9.0e15 { return .int(Int(number)) }
            return number.isFinite ? .double(number) : .null
        case let text as String: return .string(String(text.prefix(4096)))
        case let list as [Any]: return .list(list.prefix(256).map { configValue($0, depth: depth + 1) })
        case let record as [String: Any]:
            var fields: [String: Value] = [:]
            for (key, item) in record.prefix(256) { fields[key] = configValue(item, depth: depth + 1) }
            return .record(LoomRecord(fields))
        default: return .null
        }
    }

    static func messageSelection(_ privacy: GlobalPrivacySettings.NonContactChatsPrivacy) -> Value {
        switch privacy {
        case .everybody: return ["mode": "everyone", "price": 0, "nanos": 0]
        case .requirePremium: return ["mode": "contacts", "price": 0, "nanos": 0]
        case let .paidMessages(amount): return ["mode": "paid", "price": .int(Int(amount.value)), "nanos": .int(Int(amount.nanos))]
        }
    }

    private static func users(_ peers: [PeerId: SelectivePrivacyPeer]) -> Value { .list(peers.values.map { .int($0.userCount) }) }

    private static func record(_ privacy: AccountPrivacySettings) -> Value {
        var fields: [String: Value] = ["messageAutoremoveTimeout": privacy.messageAutoremoveTimeout.map { .int(Int($0)) } ?? .null, "accountRemovalTimeout": .int(Int(privacy.accountRemovalTimeout))]
        for (name, rule) in ClientRuleDraft.rules {
            let parts = ClientRule(privacy[keyPath: rule.path])
            fields[name] = ["mode": .string(parts.mode), "allowed": users(parts.allowed), "denied": users(parts.denied), "premium": .bool(parts.premium)]
        }
        fields["messages"] = messageSelection(privacy.globalSettings.nonContactChatsPrivacy)
        return .record(LoomRecord(fields))
    }

    private func blockedPeers() -> Signal<Value, NoError> {
        guard sample else { return blocked.state |> map { Self.blocked($0.peers.compactMap(\.peer), loading: $0.isLoadingMore, more: $0.canLoadMore) } }
        return account.postbox.transaction { transaction in Self.blocked(ClientSample.blocked.compactMap(transaction.getPeer), loading: false, more: false) }
    }

    private func webSessionsState() -> Signal<Value, NoError> {
        if sample {
            return sampleWeb.get() |> map { [avatars] items in
                let rows = items.map { item in
                    Self.webSessionItem(id: item.id, peer: item.bot, avatar: avatars.name(item.bot), domain: item.domain, browser: item.browser, platform: item.platform, ip: item.ip, region: item.region, dateActive: item.dateActive)
                }
                return ["ready": true, "loading": false, "count": .int(items.count), "items": .list(rows)]
            }
        }
        return web.state |> deliverOnMainQueue |> map { [avatars] state in
            let rows = state.sessions.compactMap { session -> Value? in
                guard let peer = state.peers[session.botId] else { return nil }
                return Self.webSessionItem(id: String(session.hash), peer: peer._asPeer(), avatar: avatars.name(peer._asPeer()), domain: session.domain, browser: session.browser, platform: session.platform, ip: session.ip, region: session.region, dateActive: session.dateActive)
            }
            return ["ready": true, "loading": .bool(state.isLoadingMore), "count": .int(state.sessions.count), "items": .list(rows)]
        }
    }

    static func webSessionItem(id: String, peer: Peer, avatar: String, domain: String, browser: String, platform: String, ip: String, region: String, dateActive: Int32) -> Value {
        var fields: [String: Value] = [
            "id": .string(id), "avatar": .string(avatar), "domain": .string(domain), "browser": .string(browser),
            "platform": .string(platform), "ip": .string(ip), "region": .string(region), "dateActive": .int(Int(dateActive)),
        ]
        if let user = peer as? TelegramUser {
            fields["user"] = [
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ]
        } else {
            fields["title"] = .string(peer.debugDisplayTitle)
        }
        return .record(LoomRecord(fields))
    }

    private static func blocked(_ peers: [Peer], loading: Bool, more: Bool) -> Value {
        ["loading": .bool(loading), "canLoadMore": .bool(more), "ids": .list(peers.map { .string(String($0.id.toInt64())) })]
    }

    func people(_ ids: [PeerId]) -> Signal<Value, NoError> {
        combineLatest(ids.map { account.postbox.peerView(id: $0) }) |> deliverOnMainQueue |> map { [labels, avatars, own = account.peerId] views in
            .list(views.compactMap { view -> Value? in
                guard let peer = peerViewMainPeer(view) else { return nil }
                let user = peer as? TelegramUser
                let kind = user.map { $0.botInfo == nil ? "user" : "bot" } ?? (labels.isGroup(peer) ? "group" : peer is TelegramChannel ? "channel" : "user")
                return ["id": .string(String(peer.id.toInt64())), "kind": .string(kind), "isSelf": .bool(peer.id == own), "presence": ["status": .string(labels.seen(view))], "title": .string(labels.person(peer)), "status": .string(labels.status(view)), "statusColor": "secondary", "username": .string(peer.addressName ?? ""),
                        "avatar": .string(avatars.name(peer)), "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
                        "bot": .bool(user?.botInfo != nil), "user": .bool(user != nil), "group": .bool(labels.isGroup(peer)), "channel": .bool(peer is TelegramChannel && !labels.isGroup(peer))]
            })
        }
    }

    private func notifications() -> Signal<Value, NoError> {
        categories.load()
        return combineLatest(categories.global, categories.exceptions) |> map { global, exceptions in
            let stories = global.privateChats.storySettings.mute
            return [
                "loaded": true, "authorization": "authorized", "accountCount": 1, "allAccounts": true, "privateChatsEnabled": .bool(global.privateChats.enabled), "groupChatsEnabled": .bool(global.groupChats.enabled),
                "channelsEnabled": .bool(global.channels.enabled), "storiesMute": .string(stories == .muted ? "muted" : stories == .unmuted ? "unmuted" : "default"),
                "reactionMessages": .string("\(global.reactionSettings.messages)"), "contactsJoined": .bool(global.contactsJoined), "exceptions": .list(exceptions),
                "enabled": false, "previews": false, "tone": "none", "attention": false, "showNotificationsOutOfFocus": true, "inAppSounds": false, "badge": false, "unreadTags": [], "unreadCountCategory": "chats",
            ]
        }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        func run<T, E>(_ signal: Signal<T, E>) { let _ = signal.start() }
        switch request.fields {
        case let .openSection(id, _): pages?.section(id)
        case let .openSectionScreen(screen): if let screen { pages?.section(screen: screen) }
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
        case let .setMessagePrivacy(selection): commitMessagePrivacy(selection)
        case let .privacyExceptions(list, title): if let pages { rules.exceptions(list, title, on: pages, sender: call.origin as? Screen) }
        case let .setAccountTimeout(seconds):
            change { $0.accountRemovalTimeout = Int32(clamping: seconds) }
            run(engine.privacy.updateAccountRemovalTimeout(timeout: Int32(clamping: seconds)))
        case let .setDefaultTimer(seconds):
            let timeout = Int32(clamping: seconds)
            change { $0.messageAutoremoveTimeout = timeout == 0 ? nil : timeout }
            if !sample { run(engine.privacy.updateGlobalMessageRemovalTimeout(timeout: timeout == 0 ? nil : timeout)) }
        case let .setSensitiveContent(on): run(updateRemoteContentSettingsConfiguration(postbox: account.postbox, network: account.network, sensitiveContentEnabled: on))
        case let .setSuggestions(on): run(engine.peers.updateRecentPeersEnabled(enabled: on))
        case let .setArchiveField(key, on): updateGlobal { settings in
            switch key {
            case "keepArchivedUnmuted": settings.keepArchivedUnmuted = on
            case "keepArchivedFolders": settings.keepArchivedFolders = on
            default: settings.automaticallyArchiveAndMuteNonContacts = on
            }
        }
        case .toggleNotification(key: "contactsJoined"): notify { $0.contactsJoined.toggle() }
        case .resetNotifications:
            categories.reset()
            run(resetPeerNotificationSettings(network: account.network))
        case let .removeLanguage(code): preferences.removeLanguage(code)
        case .toggleTranslation: preferences.toggleTranslation()
        case let .toggleIgnoredLanguage(code): preferences.toggleIgnoredLanguage(code)
        case .toggleRTL: preferences.toggleRTL()
        case .moreInviteLinks, .moreInviteImporters: invites.perform(request.fields)
        default: if !stickers.perform(request.fields), !folders.perform(request, call), !categories.perform(request.fields) { Log.note("no action: \(request.operation.rawValue)") }
        }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) {
        func finish<T, E>(_ signal: Signal<T, E>, _ code: @escaping (E) -> String = { _ in "error" }) {
            let _ = (signal |> deliverOnMainQueue).start(error: { call.fail(.string(code($0))) }, completed: { call.reply(.null) })
        }
        func session(_ error: TerminateSessionError) -> String { error == .freshReset ? "freshReset" : "error" }
        if let answer = editing.write(request.fields) ?? topics.write(request.fields) {
            var result = Value.null
            let _ = (answer |> deliverOnMainQueue).start(next: { result = $0 }, error: { _ in call.fail(.string("generic")) }, completed: { call.reply(result) })
            return
        }
        if invites.write(request.fields, call) { return }
        if let answer = stickers.write(request.fields) {
            finish(answer) { $0 }
            return
        }
        if contacts.write(request.fields, call) || creation.write(request.fields, call) { return }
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
        case let .removeWebSession(hash):
            guard let hash else { return call.fail(.string("invalid")) }
            if sample {
                sampleWebItems.removeAll { $0.id == String(hash) }
                sampleWeb.set(sampleWebItems)
                call.reply(.bool(true))
                return
            }
            let _ = (web.remove(hash: hash) |> deliverOnMainQueue).start(next: { ok in
                if ok { call.reply(.bool(true)) } else { call.fail(.string("failed")) }
            })
        case .removeAllWebSessions:
            if sample {
                sampleWebItems = []
                sampleWeb.set([])
                call.reply(.bool(true))
                return
            }
            let _ = (web.removeAll() |> deliverOnMainQueue).start(next: { ok in
                if ok { call.reply(.bool(true)) } else { call.fail(.string("failed")) }
            })
        case let .applyTimer(seconds):
            guard let pages else { return call.reply(.bool(false)) }
            let timeout = Int32(clamping: seconds)
            pages.pick(ClientPicker.Request(title: labels.text("GlobalTimer.Title"), kinds: ["contacts", "groups", "channels"], isMultiple: true), cancelled: { call.reply(.bool(false)) }) { [weak self] ids, _ in
                guard let self, !ids.isEmpty else { return call.reply(.bool(false)) }
                if !self.sample {
                    for id in ids.compactMap(Int64.init) {
                        let _ = self.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: PeerId(id), timeout: timeout == 0 ? nil : timeout).start()
                    }
                }
                call.reply(.bool(true))
            }
        case let .clearPaymentInfo(includeShipping, payment):
            if sample { return call.reply(.null) }
            let shipping: BotPaymentInfo = includeShipping ? .shippingInfo : []
            finish(engine.payments.clearBotPaymentInfo(info: payment ? shipping.union(.paymentInfo) : shipping))
        case .folderEditorSave: folders.save(call)
        case .clearDrafts: finish(engine.messages.clearCloudDraftsInteractively())
        case let .applyLanguage(code): finish(preferences.applyLanguage(code)) { $0 }
        case let .removeNotificationTone(id): categories.remove(id, call)
        case .uploadNotificationTone:
            pages?.unavailable()
            call.fail("cancelled")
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
        if kind == "twoStep" { return pages?.openTwoStep(passwords) ?? () }
        guard let settings = known else { return }
        switch kind {
        case "globalTimer":
            pages?.open("settings.autoremove")
        case "messages":
            rules.openFeeExceptions(settings)
            pages?.open("settings.privacy.messages", ["initial": ["selection": Self.messageSelection(settings.globalSettings.nonContactChatsPrivacy), "exceptionCounts": Self.users(rules.feePeers)]])
        default:
            guard rules.open(kind, settings) else { return Log.note("no page: \(kind)") }
            pages?.open("settings.privacy.selective")
        }
    }

    private func commitMessagePrivacy(_ inputSelection: LoomRecord?) {
        if let rule = inputSelection, let mode = rule["mode"]?.asString, let price = rule["price"].flatMap(LoomAppData.integer), let nanos = rule["nanos"].flatMap(LoomAppData.integer) {
            let selection: GlobalPrivacySettings.NonContactChatsPrivacy = mode == "paid" ? .paidMessages(StarsAmount(value: Int64(price), nanos: Int32(nanos))) : mode == "contacts" ? .requirePremium : .everybody
            change { $0.globalSettings.nonContactChatsPrivacy = selection }
            let _ = engine.privacy.updateNonContactChatsPrivacy(value: selection).start()
        }
        if let exceptions = rules.commitFeeExceptions() {
            change { $0.noPaidMessages = exceptions }
            let _ = engine.privacy.updateSelectiveAccountPrivacySettings(type: .noPaidMessages, settings: exceptions).start()
        }
    }

    private func save(_ selection: LoomRecord) {
        guard let draft = rules.draft, let global = known?.globalSettings else { return }
        for update in draft.changes(selection, now: global) {
            change { $0.apply(update) }
            switch update {
            case let .rule(rule, settings): let _ = engine.privacy.updateSelectiveAccountPrivacySettings(type: rule.type, settings: settings).start()
            case let .discovery(on): let _ = engine.privacy.updatePhoneNumberDiscovery(value: on).start()
            case let .global(settings): let _ = engine.privacy.updateGlobalPrivacySettings(settings: settings).start()
            }
        }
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

import ClientSession
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SettingsRules
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientAccount: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    let engine: TelegramEngine
    weak var pages: ClientPages? { didSet { (folders.pages, storage.pages) = (pages, pages) } }
    var registerSticker: ((TelegramMediaFile) -> String)?
    let account: Account
    private let accounts: Signal<[ClientSession.AccountInfo], NoError>
    let labels: ClientLabels
    private let avatars: ClientAvatars
    private let sample: Bool
    private let proxy: Signal<Value, NoError>
    let context: ClientContext
    private let manager: AccountManager<TelegramAccountManagerTypes>?
    private let settings: [LoomAppSetting]
    private let archived = ValuePromise(true, ignoreRepeated: true)
    let storage: ClientStorage
    private let appearance: ClientAppearance
    private let privacy = Promise<AccountPrivacySettings?>(nil)
    private let twoStep = Promise<Bool?>(nil)
    private let content = Promise<ContentSettingsConfiguration?>(nil)
    private let rules: ClientPrivacyRules
    let folders: ClientFolderSettings
    private let passwords: any LoomPasswordRequests
    private lazy var contacts = ClientContacts(account, engine: engine, labels: labels, avatars: avatars, sample: sample)
    private var known: AccountPrivacySettings?
    private var sampleWebItems = ClientSample.webSessions
    private let sampleWeb = ValuePromise(ClientSample.webSessions, ignoreRepeated: false)
    private let watching = DisposableSet()
    lazy var groups: ClientGroups = sample ? ClientSampleGroups(account.postbox, own: account.peerId) : ClientEngineGroups(engine)
    private(set) lazy var creation = ClientCreation(self, avatars: avatars)
    private(set) lazy var peers: ClientPeers = sample ? ClientSamplePeers(account.postbox, own: account.peerId, labels: labels) : ClientEnginePeers(engine, context.peerChannelMemberCategoriesContextsManager)
    private(set) lazy var topics = ClientTopicWrites(engine, store: sample ? ClientSampleTopics(account) : ClientEngineTopics(engine))
    lazy var joining: ClientJoining = sample ? ClientSampleJoining(account.postbox) : ClientEngineJoining(folders.backend)
    private(set) lazy var schedule: ClientSchedule = sample ? ClientSampleSchedule(account.postbox) : ClientEngineSchedule(engine)
    lazy var editing = ClientEditing(account, engine: engine, labels: labels, avatars: avatars, profiles: sample ? ClientSampleProfiles(account, engine) : nil, birthdayRule: privacy.get() |> map { $0?.birthday })

    init(_ account: Account, accounts: Signal<[ClientSession.AccountInfo], NoError>, labels: ClientLabels, avatars: ClientAvatars, sample: Bool, proxy: Signal<Value, NoError>, manager: AccountManager<TelegramAccountManagerTypes>? = nil, appearance: ClientAppearance) {
        (self.account, self.labels, self.avatars, self.sample, self.proxy, self.appearance) = (account, labels, avatars, sample, proxy, appearance)
        self.accounts = accounts
        engine = TelegramEngine(account: account)
        context = ClientContext(engine)
        self.manager = manager
        settings = manager.map { LoomAppSettingsCatalog.make(accountManager: $0, liteModeChanged: {}) } ?? []
        storage = ClientStorage(engine, manager: manager, avatars: avatars, appearance: appearance)
        rules = ClientPrivacyRules(account, labels: labels, avatars: avatars)
        folders = ClientFolderSettings(account, engine: engine, labels: labels, avatars: avatars, manager: manager, context: context, requests: sample ? ClientSampleFolderLinks(engine) : LoomFolderSharingEngine(engine), store: { sample ? .complete() : $0.peers.requestUpdateChatListFilter(id: $1.id, filter: $1) })
        passwords = sample ? ClientSamplePasswords() : engine.auth
        privacy.set(sample ? .single(ClientSample.privacy) : .single(nil) |> then(engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        content.set(.single(nil) |> then(contentSettingsConfiguration(network: account.network) |> map(Optional.init)))
        context.facts = { [weak folders] in folders?.known ?? ClientFolderSettings.Facts() }
        watching.add((privacy.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.known = $0 }))
        watching.add((engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy()) |> deliverOnMainQueue).start(next: { [weak self] in self?.known?.globalSettings = $0 }))
        refreshTwoStep()
    }

    deinit { watching.dispose() }

    func setting(_ key: String) -> LoomAppSetting? {
        key == "app.interface_scale" ? LoomAppSetting(key, .choice(["100"]), observe: { emit in emit("100"); return {} }, write: { _ in })
            : key.hasPrefix("power.") || key.hasPrefix("emoji.suggest") ? settings.first { $0.key == key } : nil
    }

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

    private(set) lazy var polls = ClientPolls(engine, labels: labels, voters: sample ? ClientSample.voters(account.postbox, own: account.peerId) : nil)
    private lazy var invites = sample ? ClientSampleInvites(account, avatars: avatars) : nil

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        if let signal = invites?.read(request.fields) ?? polls.read(request.fields) {
            let disposable = (signal |> deliverOnMainQueue).start(next: emit)
            return { disposable.dispose() }
        }
        if let updates = storage.read(request.fields) ?? (sample && request.operation == .archivedStickers ? archived.get() |> map(ClientSample.archivedPacks) : nil) {
            let disposable = (updates |> deliverOnMainQueue).start(next: emit)
            return { disposable.dispose() }
        }
        guard let values = read(request.fields) else {
            guard Self.shared.contains(request.operation) else { return {} }
            let stop = folders.backend.start(request, emit)
            if sample, request.operation == .notificationPreferences || request.operation == .notificationCategory { _ = addSampleExceptions }
            return stop
        }
        let disposable = (values |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) })
        return { disposable.dispose() }
    }

    private static let shared: Set<LoomAppDataRead> = [.config, .inviteLinks, .inviteLinkDetails, .notificationPreferences, .reactionNotifications, .notificationSounds, .notificationCategory, .notificationException, .stickerPreferences, .stickerPacks,
                                                       .featuredStickers, .archivedStickers, .languages, .sessions, .session, .webSessions, .blockedPeers, .archiveSettings, .defaultTimer, .me, .chat, .usernames, .checkUsername, .checkPublicName, .visibility]

    private lazy var addSampleExceptions: Void = {
        for id in ClientSample.exceptions.settings.keys.sorted(by: >) {
            if let request = LoomActionRequest(.keepException, [.peerKey(id)]) { folders.backend.perform(request, LoomCall { _, _ in }) }
        }
    }()

    func startScoped(_ request: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        if case .foldersList = request.fields { return folders.backend.startScoped(request, call, emit) }
        return start(request) { emit($0.value) }
    }

    func startScoped(_ request: LoomReadRequest, for call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        if case .folderEditorState = request.fields { return folders.backend.startScoped(request, for: call, emit) }
        return start(request, emit)
    }

    private func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        if let values = appearance.read(fields, account, engine) { return values }
        switch fields {
        case .limits: return combineLatest(folders.limits, creation.limits) |> map { .record(LoomRecord($0.fields?.merging($1) { $1 } ?? $1)) }
        case .settingsSidebar: return sidebar()
        case let .settingsCatalog(mode): return pages?.settingsCatalog(mode)
        case let .peer(id): return Int64(id).map { people([PeerId($0)]) |> map { $0.asList?.first ?? .null } }
        case .profile, .checkUsername, .checkPublicName: return editing.read(fields)
        case .settingsDestination: return pages?.destination.get()
        case .location: return pages?.location.get()
        case .privacyState: return privacyState()
        case .privacyRule: return rules.value
        case .sessions where sample: return .single(ClientSample.sessions)
        case let .session(id) where sample: return .single(ClientSample.session(id))
        case let .visibility(id) where sample: return ClientSampleProfiles.visibility(account, PeerId(Int64(id) ?? 0))
        case .webSessions where sample: return sampleWeb.get() |> map(webSessions)
        case .blockedPeers where sample: return .single(["loading": false, "canLoadMore": false, "ids": .list(ClientSample.blocked.map { .string(String($0.toInt64())) })])
        case .locale: return .single(["language": .string(SystemLanguage.current.identifier), "decimalSeparator": .string(SystemLanguage.current.locale.decimalSeparator ?? ".")])
        case .countries: return .single(ClientPhone.list)
        case .config(key: "autoarchive_setting_available") where sample: return .single(.bool(true))
        case .info: return .single(["name": "Telegram", "version": .string(ClientApp.version), "build": "0", "channel": "PORTABLE", "liquidGlass": false, "arch": ""])
        default: return creation.read(fields) ?? contacts.read(fields) ?? topics.read(fields)
        }
    }

    var languages: Signal<Value, NoError> {
        Signal { [folders] subscriber in ActionDisposable(action: LoomReadRequest(.languages, []).map { folders.backend.start($0) { subscriber.putNext($0.value) } } ?? {}) }
    }

    private var languageName: Signal<String, NoError> {
        combineLatest(SystemLanguage.applied(manager), engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.LocalizationList())) |> map { applied, list in
            if let name = applied?.localizedName, !name.isEmpty { return name }
            let code = applied?.languageCode ?? SystemLanguage.current.code
            return (list.availableOfficialLocalizations + list.availableSavedLocalizations).first { $0.languageCode == code }?.localizedTitle ?? ""
        }
    }

    func applyLanguage(_ code: String) -> Signal<Void, DownloadAndApplyLocalizationError> {
        guard let manager else { return .fail(.generic) }
        guard sample else { return engine.localization.downloadAndApplyLocalization(accountManager: manager, languageCode: code) }
        let name = ClientSample.languages.first { $0.languageCode == code }?.localizedTitle ?? "", component = LocalizationComponent(languageCode: code, localizedName: name, localization: Localization(version: 0, entries: []), customPluralizationCode: nil)
        return manager.transaction { $0.updateSharedData(SharedDataKeys.localizationSettings) { _ in PreferencesEntry(LocalizationSettings(primaryComponent: component, secondaryComponent: nil)) } } |> castError(DownloadAndApplyLocalizationError.self)
    }

    private var sessionCount: Signal<Int, NoError> { sample ? .single(ClientSample.sessions.fields?["sessions"]?.asList?.count ?? 0) : context.activeSessionsContext.state |> map { $0.sessions.count } |> distinctUntilChanged }

    private func sidebar() -> Signal<Value, NoError> {
        let avatars = avatars, id = account.id
        return combineLatest(queue: .mainQueue(), accounts, sessionCount, proxy, languageName) |> map { accounts, count, proxy, language in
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
                "decimalSeparator": .string(SystemLanguage.current.locale.decimalSeparator ?? "."), "sessions": .int(count), "filters": true, "language": .string(language), "proxy": proxy,
                "skin": ["order": ["notifications", "privacy", "data", "sessions", "appearance", "filters", "language", "stickers"]],
                "header": ["user": ["firstName": text(user.firstName), "lastName": text(user.lastName), "phone": text(user.phone)], "username": text(user.addressName), "avatar": .string(avatars.name(user)), "video": "", "markWidth": 0,
                           "verified": .bool(user.isVerified), "premium": .bool(user.isPremium)],
            ]
        }
    }

    private func privacyState() -> Signal<Value, NoError> {
        if !sample, let known { privacy.set(.single(known) |> then(engine.privacy.requestAccountPrivacySettings() |> map(Optional.init))) }
        let web = sample ? sampleWeb.get() |> map(\.count) : .single(0) |> then(context.webSessions.state |> map { $0.sessions.count } |> distinctUntilChanged)
        let blocked: Signal<Int?, NoError> = sample ? .single(1) : .single(nil) |> then(context.blockedPeersContext.state |> map { $0.totalCount } |> distinctUntilChanged)
        return combineLatest(combineLatest(privacy.get(), twoStep.get(), content.get()), combineLatest(web, blocked, engine.peers.recentPeers(), sessionCount)) |> map { first, second in
            let (privacy, twoStep, content) = first, (web, blocked, recent, sessions) = second
            var suggestions = true
            if case .disabled = recent { suggestions = false }
            return [
                "loaded": .bool(privacy != nil), "twoStepSet": twoStep.map { .bool($0) } ?? .null, "appStore": false, "passkeyOptions": [:], "passcode": false, "blocked": blocked.map { .int($0) } ?? .null, "security": ["sessions": .int(sessions)],
                "debug": false, "languageCode": .string(SystemLanguage.current.identifier), "privacy": privacy.map(\.loomRecord) ?? .null, "canAdjustSensitiveContent": content.map { .bool($0.canAdjustSensitiveContent) } ?? .null,
                "sensitiveContentEnabled": content.map { .bool($0.sensitiveContentEnabled) } ?? .null, "suggestions": .bool(suggestions), "webSessions": .bool(web > 0), "webSessionCount": .int(web),
            ]
        }
    }

    private func webSessions(_ items: [ClientSample.WebSession]) -> Value {
        ["ready": true, "loading": false, "count": .int(items.count), "items": .list(items.map { item in
            LoomAppDataInviteRecords.peerName(EnginePeer(item.bot), id: Int64(item.id) ?? 0, avatar: avatars.name(item.bot), fields: [
                "domain": .string(item.domain), "browser": .string(item.browser), "platform": .string(item.platform), "ip": .string(item.ip), "region": .string(item.region), "dateActive": .int(Int(item.dateActive))])
        })]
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

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        func run<T, E>(_ signal: Signal<T, E>) { let _ = signal.start() }
        if polls.perform(request.fields, call) { return }
        switch request.fields {
        case let .openSection(id, _): pages?.section(id)
        case let .searchSettings(isSearching, query, hasFocus): if !hasFocus { pages?.searchLostFocus(isSearching, query) }
        case let .openSectionScreen(screen): if let screen { pages?.section(screen: screen) }
        case let .openPrivacy(kind): openPrivacy(kind)
        case let .openPeer(id): if let id = Int64(id) { pages?.profile(PeerId(id)) }
        case let .setUsername(name):
            guard let change = editing.setUsername(name) else { return folders.backend.perform(request, call) }
            let _ = (change |> deliverOnMainQueue).start(error: { [weak pages, labels] in pages?.ask($0.dialog(labels)) })
        case .profileLimit: pages?.ask(ClientDialog(text: editing.aboutLimit, single: true))
        case .openBirthdayPrivacy: openPrivacy("birthday")
        case .pickBirthday: pages?.pickBirthday(call)
        case .openProfileColors, .pickAvatar: pages?.unavailable()
        case .setAvatarActive, .cancelAvatar, .disposeAvatar: break
        case .clearRecentSettings: engine.clearRecentSettingsSearchItems()
        case .refreshTwoStep: refreshTwoStep()
        case let .previewWallpaper(id), let .applyWallpaper(id):
            appearance.choose(wallpaper: id)
            pages?.closeModal()
        case .importWallpaper: pages?.unavailable()
        case let .savePrivacyRule(selection): save(selection)
        case let .setMessagePrivacy(selection): commitMessagePrivacy(selection)
        case let .privacyExceptions(list, title): if let pages { rules.exceptions(list, title, on: pages, sender: call.origin as? Screen) }
        case let .setAccountTimeout(seconds):
            change { $0.accountRemovalTimeout = Int32(clamping: seconds) }
            run(engine.privacy.updateAccountRemovalTimeout(timeout: Int32(clamping: seconds)))
        case .setNotificationTone, .playNotificationTone, .toggleNotification, .setReactionNotifications, .toggleReactionSender, .resetNotifications, .toggleNotificationCategory, .toggleImportantStories, .toggleCategoryPreviews,
             .muteException, .muteExceptionUntil, .setExceptionStories, .setExceptionSender, .setExceptionPreviews, .keepException, .removeExceptions, .saveException, .setStickerSuggestion, .setStickerLoop, .togglePackOrder,
             .removeLanguage, .toggleTranslation, .toggleIgnoredLanguage, .toggleRTL, .reloadSessions, .loadBlockedPeers, .setDefaultTimer, .setSensitiveContent, .setSuggestions, .setArchiveField: folders.backend.perform(request, call)
        case .moreInviteLinks, .moreInviteImporters: if !sample { folders.backend.perform(request, call) }
        default: if !appearance.perform(request.fields, call), !storage.perform(request), !folders.perform(request, call) { Log.note("no action: \(request.operation.rawValue)") }
        }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) {
        func finish<T, E>(_ signal: Signal<T, E>, _ code: @escaping (E) -> String = { _ in "error" }) {
            let _ = (signal |> deliverOnMainQueue).start(error: { call.fail(.string(code($0))) }, completed: { call.reply(.null) })
        }
        if let answer = editing.write(request.fields) ?? topics.write(request.fields) {
            var result = Value.null
            let _ = (answer |> deliverOnMainQueue).start(next: { result = $0 }, error: { call.fail(.string($0 == .text("Login.FloodWait") ? "flood" : "generic")) }, completed: { call.reply(result) })
            return
        }
        if invites?.write(request.fields, call) == true || appearance.write(request.fields, call) || storage.write(request, call) { return }
        if contacts.write(request.fields, call) || creation.write(request.fields, call) { return }
        switch request.fields {
        case let .openSetting(id, _): pages?.openSetting(id, call) ?? call.reply()
        case let .openSettingsHelp(kind, _):
            pages?.help(kind)
            call.reply(.null)
        case let .removeWebSession(hash) where sample:
            sampleWebItems.removeAll { $0.id == hash.map(String.init) }
            sampleWeb.set(sampleWebItems)
            call.reply(.bool(true))
        case .removeAllWebSessions where sample:
            sampleWebItems = []
            sampleWeb.set([])
            call.reply(.bool(true))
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
        case .clearPaymentInfo where sample: call.reply(.null)
        case let .joinInvite(hash): joining.join(hash, call)
        case .removeArchivedStickerPack where sample:
            archived.set(false)
            call.reply(.null)
        case .folderEditorSave, .foldersSidebarAllMuted, .createInviteLink, .editInviteLink, .revokeInviteLink, .deleteInviteLink, .deleteRevokedInviteLinks, .removeNotificationTone, .removeStickerPack, .reorderStickerPacks, .removeArchivedStickerPack,
             .terminateSession, .terminateOthers, .setSessionTTL, .setAcceptance, .unblock, .removeWebSession, .removeAllWebSessions, .clearPaymentInfo, .clearDrafts,
             .updateProfile, .setBirthday, .setUsernameActive, .reorderUsernames, .setVisibility, .revokePublicName: folders.backend.write(request, call)
        case let .applyLanguage(code): finish(applyLanguage(code))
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

    func openPrivacy(_ kind: String) {
        if kind == "twoStep" { return pages?.openTwoStep(passwords) ?? () }
        guard let settings = known else { return }
        switch kind {
        case "globalTimer":
            pages?.open("settings.autoremove")
        case "messages":
            rules.openFeeExceptions(settings)
            pages?.open("settings.privacy.messages", ["initial": ["selection": settings.globalSettings.nonContactChatsPrivacy.loomSelection, "exceptionCounts": selectivePrivacyPeerUsers(rules.feePeers)]])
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
        let changes = draft.changes(selection, now: global), kind = draft.input.kind
        change { $0.apply(changes, to: kind) }
        changes.send(kind, to: engine.privacy)
    }
}

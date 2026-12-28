import AppAnalytics
import FeatureNavigation
import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramUtils

enum NotificationTones {
    static func id(_ sound: PeerMessageSound) -> String {
        switch sound {
        case .none: return "none"
        case .`default`: return "default"
        case let .bundledClassic(id): return "classic.\(id)"
        case let .bundledModern(id): return "modern.\(id)"
        case let .cloud(id): return "cloud.\(id)"
        }
    }

    static func sound(_ id: String) -> PeerMessageSound? {
        let parts = id.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        switch (parts[0], parts.count > 1 ? parts[1] : nil) {
        case ("default", nil): return .default
        case ("none", nil): return PeerMessageSound.none
        case ("modern", let value?): return Int32(value).map { .bundledModern(id: $0) }
        case ("classic", let value?): return Int32(value).map { .bundledClassic(id: $0) }
        case ("cloud", let value?): return Int64(value).map { .cloud(fileId: $0) }
        default: return nil
        }
    }

    static func legacy(_ sound: PeerMessageSound, saved: [NotificationSoundList.NotificationSound]?) -> Value {
        guard case let .cloud(fileId) = sound, let legacy = getCloudLegacySound(id: fileId) else { return .null }
        return ["index": .integer(legacy.id), "category": .string("\(legacy.category)"), "saved": .bool(saved?.contains { $0.file.fileId.id == fileId } == true)]
    }

    static func file(_ file: TelegramMediaFile) -> Value {
        ["fileName": file.fileName.map(Value.string) ?? .null, "id": .string(id(.cloud(fileId: file.fileId.id))), "voice": .bool(file.isVoice)]
    }
}

final class NotificationExceptions {
    struct Exception { let peer: EnginePeer, settings: TelegramPeerNotificationSettings }
    private static var saved: [PeerId: (list: NotificationExceptionsList, peerIds: [PeerId])] = [:]
    private static var open: [PeerId: () -> NotificationExceptions?] = [:]

    private let context: any AccountContextProtocol, list = Promise<NotificationExceptionsList?>(nil), peerIds = ValuePromise<[PeerId]>([], ignoreRepeated: true)
    private let disposable = MetaDisposable()
    let inAppSounds = ValuePromise(FastSettings.inAppSounds, ignoreRepeated: true)
    private var currentList: NotificationExceptionsList?, currentIds: [PeerId] = [], changes = 0, refused = false

    static func shared(_ context: any AccountContextProtocol) -> NotificationExceptions {
        if let current = open[context.peerId]?() { return current }
        let created = NotificationExceptions(context)
        open[context.peerId] = { [weak created] in created }
        return created
    }

    private init(_ context: any AccountContextProtocol) {
        self.context = context
        if let saved = Self.saved[context.peerId] { apply(saved.list, saved.peerIds) }
        disposable.set((context.engine.peers.notificationExceptionsList() |> deliverOnMainQueue).start(next: { [weak self] list in
            if let self { apply(list, Self.merged(currentIds, adding: list.settings.keys)) }
        }))
    }

    deinit { disposable.dispose() }

    static func merged(_ current: [PeerId], adding incoming: Dictionary<PeerId, TelegramPeerNotificationSettings>.Keys) -> [PeerId] {
        let known = Set(current)
        return current + incoming.filter { !known.contains($0) }
    }

    private func apply(_ list: NotificationExceptionsList?, _ ids: [PeerId]) {
        (currentList, currentIds) = (list, ids)
        if let list {
            Self.saved[context.peerId] = (list, ids)
            self.list.set(.single(list))
        }
        peerIds.set(ids)
    }

    func add(_ peerId: PeerId) { apply(currentList, [peerId] + currentIds.filter { $0 != peerId }) }
    func removeAll() { apply(currentList, []) }

    var state: Signal<(exceptions: [Exception], loaded: Bool, session: RecentAccountSession?, inAppSounds: Bool), NoError> {
        let context = self.context, visibility = HiddenChatsContext.context(for: context.account).visibility
        let exceptions = peerIds.get() |> mapToSignal { [list] peerIds -> Signal<[Exception], NoError> in
            if peerIds.isEmpty { return .single([]) }
            let key: PostboxViewKey = .peerNotificationSettings(peerIds: Set(peerIds))
            let peers = context.engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
            return combineLatest(context.account.postbox.combinedView(keys: [key]), peers, list.get(), visibility) |> map { view, peers, list, visibility in
                let settings = (view.views[key] as? PeerNotificationSettingsView)?.notificationSettings
                return peerIds.compactMap { id in
                    guard id != context.peerId, visibility.isVisible(id), let peer = peers[id].flatMap({ $0 }) ?? list?.peers[id], !peer.isDeleted else { return nil }
                    return (settings?[id] as? TelegramPeerNotificationSettings ?? list?.settings[id]).map { Exception(peer: peer, settings: $0) }
                }
            }
        }
        return combineLatest(queue: .mainQueue(), exceptions, list.get(), session, inAppSounds.get()) |> map { ($0, $1 != nil, $2, $3) }
    }

    private var session: Signal<RecentAccountSession?, NoError> { context.activeSessionsContext.state |> map { $0.sessions.first(where: \.isCurrent) } |> distinctUntilChanged }

    func toggle(_ flag: AccountSessionFlags) {
        _ = (session |> take(1)).start(next: { [self, sessions = context.activeSessionsContext] session in
            guard let session else { return }
            let accepts = !session.flags.contains(flag), answered = { [self] (error: Bool) in
                (changes, refused) = (changes - 1, refused || error)
                if changes == 0 && refused { sessions.loadMore() }
                refused = refused && changes > 0
                if error { LoomAppUI.info(L.unscoped.unknownError, for: context.window) }
            }
            changes += 1
            _ = (flag == .acceptsSecretChats ? sessions.updateSessionAcceptsSecretChats(session, accepts: accepts) : sessions.updateSessionAcceptsIncomingCalls(session, accepts: accepts)).start(error: { _ in answered(true) }, completed: { answered(false) })
        })
    }
}

final class NotificationPage: LoomAppDataHost, LoomBoundLibrary {
    typealias Global = GlobalNotificationSettingsSet
    private let context: any AccountContextProtocol
    private lazy var exceptions = NotificationExceptions.shared(context)
    private var avatars: (any LoomPeerAvatarSource)?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }

    func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("notifications") { self }
        avatars = LoomPeerAvatars.make(account: context.account, fallback: screen.images)
        screen.images = avatars
    }

    static func settings(_ category: String) -> WritableKeyPath<Global, MessageNotificationSettings> {
        category == "groupChats" ? \.groupChats : category == "channels" ? \.channels : \.privateChats
    }
    static func sound(_ category: String) -> WritableKeyPath<Global, PeerMessageSound> {
        category == "stories" ? \.privateChats.storySettings.sound : settings(category).appending(path: \.sound)
    }

    private var global: Signal<Global, NoError> { globalNotificationSettings(postbox: context.account.postbox) }
    private var inApp: Signal<InAppNotificationSettings, NoError> { appNotificationSettings(accountManager: context.sharedContext.accountManager) }
    var authorization: Signal<NotificationAuthorizationStatus, NoError> { Signal<NotificationAuthorizationStatus, NoError>.single(.authorized) |> then(AppActions.perform(.notificationAuthorizationStatus, context) ?? .complete()) |> distinctUntilChanged }
    private var maxSaved: Signal<Int, NoError> {
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()) |> map { NotificationSoundSettings.extract(from: $0).maxSavedCount } |> distinctUntilChanged
    }
    private func change(_ f: @escaping (inout Global) -> Void) {
        _ = updateGlobalNotificationSettingsInteractively(postbox: context.account.postbox) { value in
            var value = value
            f(&value)
            return value
        }.start()
    }
    private func changeInApp(_ f: @escaping (InAppNotificationSettings) -> InAppNotificationSettings) {
        _ = updateInAppNotificationSettingsInteractively(accountManager: context.sharedContext.accountManager, f).start()
    }
    private func peerSettings(_ id: PeerId) -> Signal<TelegramPeerNotificationSettings, NoError> {
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.NotificationSettings(id: id)) |> map { $0._asNotificationSettings() }
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let engine = context.engine, sounds = engine.peers.notificationSoundList()
        let values: Signal<Value, NoError>
        switch request.fields {
        case .notificationPreferences:
            let accounts = context.sharedContext.activeAccountsWithInfo |> map { $0.accounts.count } |> distinctUntilChanged
            values = combineLatest(queue: .mainQueue(), inApp, global, exceptions.state, accounts, authorization, sounds) |> map(Self.preferences)
        case .reactionNotifications:
            values = combineLatest(queue: .mainQueue(), global |> map(\.reactionSettings) |> distinctUntilChanged, inApp, sounds) |> map(Self.reactions)
        case let .notificationCategory(category):
            let recent: Signal<[EnginePeer], NoError> = category != "stories" ? .single([]) :
                combineLatest(engine.peers.recentPeers(), HiddenChatsContext.context(for: context.account).visibility) |> map { recent, visibility in
                    guard case let .peers(peers) = recent else { return [] }
                    return peers.map(EnginePeer.init).filter { visibility.isVisible($0.id) }
                }
            values = combineLatest(queue: .mainQueue(), global, inApp, sounds, exceptions.state, recent) |> map { [weak self] global, inApp, list, state, recent in
                self?.avatars?.update((recent + state.exceptions.map(\.peer)).map { $0._asPeer() })
                return Self.category(category, global, inApp.tone, list, state.exceptions, loaded: state.loaded, automatic: recent)
            }
        case let .notificationException(peer, category):
            guard let id = Int64(peer).map(PeerId.init) else { return {} }
            let visible = HiddenChatsContext.context(for: context.account).visibility |> map { [own = context.peerId] in id == own || $0.isVisible(id) } |> distinctUntilChanged
            values = combineLatest(queue: .mainQueue(), peerSettings(id), global |> take(1), inApp |> take(1), sounds, maxSaved, visible) |> map { settings, global, inApp, list, maxSaved, visible in
                visible ? Self.exception(category, settings, global, inApp.tone, list?.sounds, maxSaved: maxSaved) : .null
            }
        case let .notificationSounds(target):
            guard let tone = tone(target ?? [:])?.current else { return {} }
            update(["ready": true, "tone": .null, "cloud": .null, "maxSavedCount": 0])
            values = combineLatest(queue: .mainQueue(), tone, sounds, maxSaved) |> map { tone, list, maxSaved in
                ["ready": true, "tone": .string(NotificationTones.id(tone)), "toneLegacy": NotificationTones.legacy(tone, saved: list?.sounds), "defaultCloud": Self.defaultCloud,
                 "maxSavedCount": .int(maxSaved), "cloud": Self.cloud(list?.sounds)]
            }
        default: return {}
        }
        return values.start(next: update).dispose
    }

    private func tone(_ target: LoomRecord) -> (current: Signal<PeerMessageSound, NoError>, save: (PeerMessageSound) -> Void)? {
        let peers = context.engine.peers, category = target["category"]?.asString ?? ""
        switch target["kind"]?.asString {
        case "app": return (inApp |> map(\.tone), { [weak self] sound in self?.changeInApp { $0.with(\.tone, sound) } })
        case "reactions": return (global |> map(\.reactionSettings.sound), { [weak self] sound in self?.change { $0.reactionSettings.sound = sound } })
        case "category":
            let path = Self.sound(category)
            return (global |> map { $0[keyPath: path] }, { [weak self] sound in self?.change { $0[keyPath: path] = sound } })
        case "peer":
            guard let id = target["peer"]?.asString.flatMap(Int64.init).map(PeerId.init) else { return nil }
            if category == "stories" { return (peerSettings(id) |> map(\.storySettings.sound), { _ = peers.updatePeerStorySoundInteractive(peerId: id, sound: $0).start() }) }
            return (peerSettings(id) |> map(\.messageSound), { _ = peers.updatePeerNotificationSoundInteractive(peerId: id, threadId: nil, sound: $0).start() })
        default: return nil
        }
    }

    private func play(_ sound: PeerMessageSound) {
        guard sound != .default, sound != .none else { return }
        let (engine, postbox) = (context.engine, context.account.postbox)
        _ = (engine.peers.notificationSoundList() |> take(1) |> mapToSignal { fileNameForNotificationSound(engine: engine, sound: sound, list: $0?.sounds) }
            |> deliverOnMainQueue).start(next: { if let resource = $0 { SoundEffectPlay.play(postbox: postbox, resource: resource) } })
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        let peers = context.engine.peers
        switch request.fields {
        case let .toggleNotification(key): toggle(key)
        case let .setReactionNotifications(from):
            if let from = [PeerReactionNotificationSettings.Sources.everyone, .contacts, .nobody].first(where: { "\($0)" == from }) { change { $0.reactionSettings.messages = from } }
        case .toggleReactionSender: change { $0.reactionSettings.hideSender = $0.reactionSettings.hideSender == .hide ? .show : .hide }
        case .resetNotifications:
            exceptions.removeAll()
            change { $0 = .defaultSettings }
            let unset = TelegramPeerNotificationSettings(muteState: .default, messageSound: .default, displayPreviews: .default, storySettings: .default)
            _ = context.account.postbox.transaction { $0.updateCurrentPeerNotificationSettings(($0.getAllPeerNotificationSettings() ?? [:]).mapValues { _ in unset }); $0.resetAllPeerNotificationSettings(unset) }.start()
            _ = resetPeerNotificationSettings(network: context.account.network).start()
        case .toggleNotificationCategory("stories"): change { $0.privateChats.storySettings.mute = $0.privateChats.storySettings.mute == .unmuted ? .default : .unmuted }
        case let .toggleNotificationCategory(category): change { $0[keyPath: Self.settings(category)].enabled.toggle() }
        case .toggleImportantStories: change { $0.privateChats.storySettings.mute = $0.privateChats.storySettings.mute == .muted ? .default : .muted }
        case .toggleCategoryPreviews("stories"): change { $0.privateChats.storySettings.hideSender = $0.privateChats.storySettings.hideSender == .hide ? .show : .hide }
        case let .toggleCategoryPreviews(category): change { $0[keyPath: Self.settings(category)].displayPreviews.toggle() }
        case let .removeExceptions(category, ids):
            let ids = ids.compactMap { Int64($0.text).map(PeerId.init) }
            _ = (category == "stories" ? peers.removeCustomStoryNotificationSettings(peerIds: ids) : peers.removeCustomNotificationSettings(peerIds: ids)).start()
        case let .setNotificationTone(target, id):
            guard let tone = tone(target), let sound = NotificationTones.sound(id) else { return }
            play(sound)
            _ = (tone.current |> take(1) |> deliverOnMainQueue).start(next: { current in
                if (current == .none) != (sound == .none) { Analytics.shared.send(AnalyticsEvents.settingsChange(.notificationsSound(sound != .none ? .enabled : .disabled))) }
                tone.save(sound)
            })
        case let .playNotificationTone(id): NotificationTones.sound(id).map(play)
        case let .muteException(peer, seconds): visible(peer) { page, id in page.mute(id, .init(seconds: seconds)) }
        case let .muteExceptionUntil(peer, timestamp):
            let change = PeerMuteRules.Change.until(Date(timeIntervalSince1970: TimeInterval(timestamp)))
            if change != .unmute { visible(peer) { page, id in page.mute(id, change) } }
        case let .setExceptionStories(peer, muted): visible(peer) { $0.save($1, stories: true, mute: !muted) }
        case let .setExceptionSender(peer, hide): visible(peer) { $0.save($1, stories: true, previews: !hide) }
        case let .setExceptionPreviews(peer, show): visible(peer) { _, id in _ = peers.updatePeerDisplayPreviewsSetting(peerId: id, threadId: nil, displayPreviews: show ? .show : .hide).start() }
        case let .keepException(peer): visible(peer) { $0.exceptions.add($1) }
        case let .saveException(peer, category, mute, previews, sound):
            visible(peer) { $0.save($1, stories: category == "stories", mute: mute.isEmpty ? nil : mute == "on", previews: previews.isEmpty ? nil : previews == "on", tone: NotificationTones.sound(sound)) }
        default: break
        }
    }

    private func visible(_ peer: String, _ f: @escaping (NotificationPage, PeerId) -> Void) {
        guard let id = Int64(peer).map(PeerId.init) else { return }
        _ = (HiddenChatsContext.context(for: context.account).visibility |> take(1) |> deliverOnMainQueue).start(next: { [weak self] visibility in
            if let self, id == self.context.peerId || visibility.isVisible(id) { f(self, id) }
        })
    }

    private func mute(_ id: PeerId, _ change: PeerMuteRules.Change) { _ = context.engine.peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: change.muteInterval).start() }

    private func save(_ id: PeerId, stories: Bool, mute: Bool? = nil, previews: Bool? = nil, tone: PeerMessageSound? = nil) {
        let peers = context.engine.peers
        if mute == nil && previews == nil && tone == nil { return }
        if stories {
            if let mute { _ = peers.updatePeerStoriesMutedSetting(peerId: id, mute: mute ? .unmuted : .muted).start() }
            if let previews { _ = peers.updatePeerStoriesHideSenderSetting(peerId: id, hideSender: previews ? .show : .hide).start() }
            if let tone { _ = peers.updatePeerStorySoundInteractive(peerId: id, sound: tone).start() }
        } else {
            if let on = mute { self.mute(id, on ? .unmute : .forever) }
            if let previews { _ = peers.updatePeerDisplayPreviewsSetting(peerId: id, threadId: nil, displayPreviews: previews ? .show : .hide).start() }
            if let tone { _ = peers.updatePeerNotificationSoundInteractive(peerId: id, threadId: nil, sound: tone).start() }
        }
        exceptions.add(id)
    }

    private func toggle(_ key: String) {
        func toggleTag(_ tag: EnginePeerSummaryCounterTags) { changeInApp { $0.with(\.totalUnreadCountIncludeTags, $0.totalUnreadCountIncludeTags.symmetricDifference(tag)) } }
        switch key {
        case "allAccounts": changeInApp { $0.with(\.notifyAllAccounts, !$0.notifyAllAccounts) }
        case "enabled": changeInApp { $0.with(\.enabled, !$0.enabled) }
        case "previews": changeInApp { $0.with(\.displayPreviews, !$0.displayPreviews) }
        case "attention": changeInApp { $0.with(\.requestUserAttention, !$0.requestUserAttention) }
        case "inFocus": changeInApp { $0.with(\.showNotificationsOutOfFocus, !$0.showNotificationsOutOfFocus) }
        case "badge": changeInApp { $0.with(\.badgeEnabled, !$0.badgeEnabled) }
        case "groups": toggleTag(.group)
        case "channels": toggleTag(.channel)
        case "countMessages": changeInApp { $0.with(\.totalUnreadCountDisplayCategory, $0.totalUnreadCountDisplayCategory == .messages ? .chats : .messages) }
        case "inAppSounds":
            FastSettings.toggleInAppSouds(!FastSettings.inAppSounds)
            exceptions.inAppSounds.set(FastSettings.inAppSounds)
        case "contactsJoined": change { $0.contactsJoined.toggle() }
        case "secretChats": exceptions.toggle(.acceptsSecretChats)
        case "calls": exceptions.toggle(.acceptsIncomingCalls)
        default: break
        }
    }

    static func chooseToneFile(for window: PlatformWindow, _ done: @escaping (String?) -> Void) {
        FeatureFilePanelsHooks.filePanel(with: ["mp3", "m4a"], allowMultiple: false, canChooseDirectories: false, for: window) { done($0?.first) }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        call.waiveTimeout()
        let context = self.context, engine = context.engine
        switch request.fields {
        case .uploadNotificationTone:
            Self.chooseToneFile(for: context.window) { path in
                guard let path else { return call.reply("") }
                _ = (engine.data.get(TelegramEngine.EngineData.Item.Configuration.App()) |> deliverOnMainQueue).start(next: { config in
                    let maxSize = Int(NotificationSoundSettings.extract(from: config).maxSize)
                    Queue.concurrentDefaultQueue().async {
                        let handle = FileHandle(forReadingAtPath: path)
                        let data: Data? = handle.flatMap { handle in
                            if #available(macOS 10.15.4, *) { return (try? handle.read(upToCount: maxSize)).map { $0 ?? Data() } }
                            return handle.readData(ofLength: maxSize)
                        }
                        Queue.mainQueue().async {
                            guard let data else { return call.reply("") }
                            guard data.count < maxSize else {
                                SettingsNotices.show("info", ["toneSize", .int(maxSize)], context: context)
                                return call.reply("")
                            }
                            call.complete(engine.peers.uploadNotificationSound(title: (path as NSString).lastPathComponent, data: data), value: { .string(NotificationTones.id(.cloud(fileId: $0.file.fileId.id))) })
                        }
                    }
                })
            }
        case let .removeNotificationTone(id):
            call.complete(engine.peers.notificationSoundList() |> take(1) |> castError(UploadNotificationSoundError.self) |> mapToSignal { list -> Signal<Never, UploadNotificationSoundError> in
                guard let file = list?.sounds.first(where: { NotificationTones.id(.cloud(fileId: $0.file.fileId.id)) == id })?.file else { return .complete() }
                return engine.peers.removeNotificationSound(file: .standalone(media: file))
            })
        default: call.fail("unsupported")
        }
    }
}

extension NotificationPage {
    static let defaultCloud = Value.string(NotificationTones.id(defaultCloudPeerNotificationSound))

    static func mute(_ state: PeerMuteState, now: Int32 = PeerMuteRules.serverNow()) -> (name: String, until: Int32?) {
        switch PeerMuteRules.state(state) {
        case .followDefault: return ("default", nil)
        case let .mutedUntil(until) where until > now: return ("muted", until)
        case .on, .mutedUntil: return ("unmuted", nil)
        }
    }
    static func kind(_ peer: EnginePeer) -> String {
        switch peer {
        case .user: return "user"
        case .secretChat: return "secretChat"
        case .legacyGroup: return "legacyGroup"
        case let .channel(channel): return channel.isChannel ? "broadcast" : "supergroup"
        case .community: return "community"
        }
    }
    static func cloud(_ sounds: [NotificationSoundList.NotificationSound]?) -> Value { sounds.map { .list($0.map { NotificationTones.file($0.file) }) } ?? .null }
    static func file(_ sound: PeerMessageSound, _ list: NotificationSoundList?) -> Value {
        guard case let .cloud(id) = sound, let file = list?.sounds.first(where: { $0.file.fileId.id == id }) else { return .null }
        return NotificationTones.file(file.file)
    }
    static func exception(_ exception: NotificationExceptions.Exception) -> Value {
        let settings = exception.settings, story = settings.storySettings
        return ["kind": .string(kind(exception.peer)), "mute": .string(mute(settings.muteState).name), "sound": .string(NotificationTones.id(settings.messageSound)), "previews": .string("\(settings.displayPreviews)"),
                "storyHideSender": .string("\(story.hideSender)"), "storyMute": .string("\(story.mute)"), "storySound": .string(NotificationTones.id(story.sound))]
    }
    static func preferences(_ settings: InAppNotificationSettings, _ global: Global, _ state: (exceptions: [NotificationExceptions.Exception], loaded: Bool, session: RecentAccountSession?, inAppSounds: Bool),
                            _ accountCount: Int, _ authorization: NotificationAuthorizationStatus, _ list: NotificationSoundList?) -> Value {
        let tags = settings.totalUnreadCountIncludeTags
        return ["loaded": true, "authorization": .string("\(authorization)"), "accountCount": .int(accountCount), "allAccounts": .bool(settings.notifyAllAccounts), "enabled": .bool(settings.enabled),
                "previews": .bool(settings.displayPreviews), "tone": .string(NotificationTones.id(settings.tone)), "toneLegacy": NotificationTones.legacy(settings.tone, saved: list?.sounds),
                "file": file(settings.tone, list), "attention": .bool(settings.requestUserAttention), "showNotificationsOutOfFocus": .bool(settings.showNotificationsOutOfFocus),
                "inAppSounds": .bool(state.inAppSounds), "badge": .bool(settings.badgeEnabled), "unreadTags": .list((tags.contains(.group) ? ["group"] : []) + (tags.contains(.channel) ? ["channel"] : [])),
                "unreadCountCategory": .string("\(settings.totalUnreadCountDisplayCategory)"), "contactsJoined": .bool(global.contactsJoined),
                "session": state.session.map { ["acceptsSecretChats": .bool($0.flags.contains(.acceptsSecretChats)), "acceptsIncomingCalls": .bool($0.flags.contains(.acceptsIncomingCalls))] } ?? .null,
                "privateChatsEnabled": .bool(global.privateChats.enabled), "groupChatsEnabled": .bool(global.groupChats.enabled), "channelsEnabled": .bool(global.channels.enabled),
                "storiesMute": .string("\(global.privateChats.storySettings.mute)"), "reactionMessages": .string("\(global.reactionSettings.messages)"), "exceptions": .list(state.exceptions.map(exception))]
    }
    static func reactions(_ settings: PeerReactionNotificationSettings, _ inApp: InAppNotificationSettings, _ list: NotificationSoundList?) -> Value {
        ["loaded": true, "messages": .string("\(settings.messages)"), "hideSender": .string("\(settings.hideSender)"), "sound": .string(NotificationTones.id(settings.sound)),
         "soundLegacy": NotificationTones.legacy(settings.sound, saved: list?.sounds), "appTone": .string(NotificationTones.id(inApp.tone)),
         "appToneLegacy": NotificationTones.legacy(inApp.tone, saved: list?.sounds), "defaultCloud": defaultCloud, "file": file(settings.sound, list)]
    }
    static func category(_ category: String, _ global: Global, _ appTone: PeerMessageSound, _ list: NotificationSoundList?, _ exceptions: [NotificationExceptions.Exception], loaded: Bool, automatic: [EnginePeer]) -> Value {
        let settings = global[keyPath: self.settings(category)], story = settings.storySettings, sound = global[keyPath: self.sound(category)]
        func peer(_ peer: EnginePeer) -> [String: Value] { ["id": .string("\(peer.id.toInt64())"), "title": .string(peer._asPeer().displayTitle)] }
        return ["ready": true, "loaded": .bool(loaded), "category": .string(category), "now": .int(Int(PeerMuteRules.serverNow())), "enabled": .bool(settings.enabled),
                "storyMute": .string("\(story.mute)"), "hideSender": .string("\(story.hideSender)"), "displayPreviews": .bool(settings.displayPreviews), "tone": .string(NotificationTones.id(sound)),
                "toneLegacy": NotificationTones.legacy(sound, saved: list?.sounds), "appTone": .string(NotificationTones.id(appTone)), "appToneLegacy": NotificationTones.legacy(appTone, saved: list?.sounds),
                "defaultCloud": defaultCloud, "file": file(sound, list), "automatic": .list(automatic.map { .record(LoomRecord(peer($0))) }),
                "exceptions": .list(exceptions.map { exception in
                    let settings = exception.settings, mute = mute(settings.muteState)
                    return .record(LoomRecord(peer(exception.peer).merging([
                        "kind": .string(kind(exception.peer)), "mute": .string(mute.name), "muteUntil": mute.until.map(Value.integer) ?? .null, "tone": .string(NotificationTones.id(settings.messageSound)),
                        "previews": .string("\(settings.displayPreviews)"), "hideSender": .string("\(settings.storySettings.hideSender)"), "storyMute": .string("\(settings.storySettings.mute)"),
                        "storySound": .string(NotificationTones.id(settings.storySettings.sound))]) { $1 }))
                })]
    }
    static func exception(_ category: String, _ settings: TelegramPeerNotificationSettings, _ global: Global, _ appTone: PeerMessageSound, _ sounds: [NotificationSoundList.NotificationSound]?, maxSaved: Int) -> Value {
        let inherited = global[keyPath: self.settings(category)], mute = mute(settings.muteState), categoryTone = global[keyPath: sound(category)]
        let tone = category == "stories" ? settings.storySettings.sound : settings.messageSound
        return ["ready": true, "now": .int(Int(PeerMuteRules.serverNow())), "mute": .string(mute.name), "muteUntil": mute.until.map(Value.integer) ?? .null, "storyMute": .string("\(settings.storySettings.mute)"),
                "enabled": .bool(inherited.enabled), "categoryStoryMute": .string("\(inherited.storySettings.mute)"), "displayPreviews": .string("\(settings.displayPreviews)"),
                "hideSender": .string("\(settings.storySettings.hideSender)"), "categoryDisplayPreviews": .bool(inherited.displayPreviews), "categoryHideSender": .string("\(inherited.storySettings.hideSender)"),
                "tone": .string(NotificationTones.id(tone)), "toneLegacy": NotificationTones.legacy(tone, saved: sounds), "categoryTone": .string(NotificationTones.id(categoryTone)),
                "categoryToneLegacy": NotificationTones.legacy(categoryTone, saved: sounds), "defaultCloud": defaultCloud, "appTone": .string(NotificationTones.id(appTone)),
                "appToneLegacy": NotificationTones.legacy(appTone, saved: sounds), "maxSaved": .int(maxSaved), "cloud": cloud(sounds)]
    }
}

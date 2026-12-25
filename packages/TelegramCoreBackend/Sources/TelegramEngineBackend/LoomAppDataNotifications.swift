import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources

enum LoomNotificationTones {
    static func id(_ sound: PeerMessageSound) -> String {
        switch sound {
        case .none: return "none"
        case .`default`: return "default"
        case let .bundledClassic(id): return "classic.\(id)"
        case let .bundledModern(id): return "modern.\(id)"
        case let .cloud(id): return "cloud.\(id)"
        }
    }
    static func sound(_ id: String?, exactReservedIds: Bool = false) -> PeerMessageSound? {
        guard let id else { return nil }
        let parts = id.split(separator: ".", maxSplits: 1)
        switch (parts.first, parts.count > 1 ? parts[1] : nil) {
        case ("default"?, nil) where !exactReservedIds || id == "default": return .default
        case ("none"?, nil) where !exactReservedIds || id == "none": return PeerMessageSound.none
        case ("modern"?, let value?): return Int32(value).map { .bundledModern(id: $0) }
        case ("classic"?, let value?): return Int32(value).map { .bundledClassic(id: $0) }
        case ("cloud"?, let value?): return Int64(value).map { .cloud(fileId: $0) }
        default: return nil
        }
    }
    private static let cloudFileShape = LoomShape.of(sorted: ["fileName", "id", "voice"])
    static func legacy(_ sound: PeerMessageSound, saved: [NotificationSoundList.NotificationSound]?) -> Value {
        guard case let .cloud(fileId) = sound, let legacy = getCloudLegacySound(id: fileId) else { return .null }
        let category: String = switch legacy.category {
        case .modern: "modern"
        case .classic: "classic"
        }
        return [ "index": .integer(legacy.id), "category": .string(category), "saved": .bool(saved?.contains(where: { $0.file.fileId.id == fileId }) == true)]
    }
    static func cloudFiles(_ sounds: [NotificationSoundList.NotificationSound]?) -> Value { sounds.map { .list($0.map(cloudFile)) } ?? .null }
    static func cloudFile(_ sound: NotificationSoundList.NotificationSound) -> Value {
        .record(LoomRecord(shape: cloudFileShape, values: [ .optionalString(sound.file.fileName),
            .string(id(.cloud(fileId: sound.file.fileId.id))), .bool(sound.file.isVoice)]))
    }
}

extension TelegramEngine {
    func loomNotificationPreferences() -> Signal<GlobalNotificationSettingsSet, NoError> { globalNotificationSettings(postbox: account.postbox) }
    func loomUpdateNotificationPreferences(_ update: @escaping (inout GlobalNotificationSettingsSet) -> Void) {
        _ = updateGlobalNotificationSettingsInteractively(postbox: account.postbox) { settings in
            var settings = settings
            update(&settings)
            return settings
        }.start()
    }
    func loomPeerNotificationSettings(_ peerId: PeerId) -> Signal<TelegramPeerNotificationSettings, NoError> {
        let key: PostboxViewKey = .peerNotificationSettings(peerIds: Set([peerId]))
        return account.postbox.combinedView(keys: [key]) |> map { view in
            ((view.views[key] as? PeerNotificationSettingsView)?.notificationSettings[peerId] as? TelegramPeerNotificationSettings) ?? .defaultSettings
        }
    }
}

final class LoomAppDataNotifications {
    private enum Target {
        case app, reactions, category(String), peer(PeerId, stories: Bool)

        init?(_ value: Value) {
            guard case let .record(fields) = value else { return nil }
            switch fields["kind"]?.asString {
            case "app": self = .app
            case "reactions": self = .reactions
            case "category": self = .category(fields["category"]?.asString ?? "")
            case "peer":
                guard let id = fields["peer"]?.asString.flatMap(Int64.init) else { return nil }
                self = .peer(PeerId(id), stories: fields["category"]?.asString == "stories")
            default: return nil
            }
        }
    }
    private let engine: TelegramEngine, hooks: LoomAppDataAccountHooks
    private weak var sharedScreens: LoomNotificationScreens?
    init(engine: TelegramEngine, hooks: LoomAppDataAccountHooks) { (self.engine, self.hooks) = (engine, hooks) }
    private var maxSavedCount: Signal<Int, NoError> {
        engine.data.subscribe(EngineItem.Configuration.App()) |> map { NotificationSoundSettings.extract(from: $0).maxSavedCount } |> distinctUntilChanged
    }
    static func messageSettings(_ settings: GlobalNotificationSettingsSet, _ category: String) -> MessageNotificationSettings {
        switch category {
        case "groupChats": return settings.groupChats
        case "channels": return settings.channels
        default: return settings.privateChats
        }
    }
    static func updateMessageSettings(_ settings: inout GlobalNotificationSettingsSet, _ category: String, _ f: (inout MessageNotificationSettings) -> Void) {
        switch category {
        case "groupChats": f(&settings.groupChats)
        case "channels": f(&settings.channels)
        default: f(&settings.privateChats)
        }
    }
    private func tone(_ target: Target) -> Signal<PeerMessageSound, NoError> {
        switch target {
        case .app:
            guard let accountManager = hooks.accountManager else { return .single(.default) }
            return appNotificationSettings(accountManager: accountManager) |> map { $0.tone }
        case .reactions: return engine.loomNotificationPreferences() |> map { $0.reactionSettings.sound } |> distinctUntilChanged
        case let .category(category): return engine.loomNotificationPreferences() |> map { settings in
                let messageSettings = Self.messageSettings(settings, category)
                return category == "stories" ? messageSettings.storySettings.sound : messageSettings.sound
            }
        case let .peer(peerId, stories): return engine.loomPeerNotificationSettings(peerId) |> map { stories ? $0.storySettings.sound : $0.messageSound }
        }
    }
    func sounds(_ target: Value) -> AppDataSignal {
        guard let target = Target(target) else { return .single(.emptyUpdate) }
        let placeholder: Value = ["ready": true, "tone": .null, "cloud": .null, "maxSavedCount": 0]
        return .single(LoomAppDataUpdate(placeholder)) |> then(combineLatest(tone(target), engine.peers.notificationSoundList(), maxSavedCount) |> map { tone, list, maxSaved in
            LoomAppDataUpdate(.record(["ready": true, "tone": .string(LoomNotificationTones.id(tone)), "toneLegacy": LoomNotificationTones.legacy(tone, saved: list?.sounds),
                "defaultCloud": .string(LoomNotificationTones.id(defaultCloudPeerNotificationSound)), "maxSavedCount": .int(maxSaved),
                "cloud": LoomNotificationTones.cloudFiles(list?.sounds)]))
        })
    }
    func setTone(_ targetValue: Value, _ id: String) {
        guard let target = Target(targetValue), let sound = LoomNotificationTones.sound(id) else { return }
        play(sound)
        let engine = self.engine, accountManager = hooks.accountManager, soundToggled = hooks.soundToggled
        _ = (tone(target) |> take(1) |> deliverOnMainQueue).start(next: { current in
            if (current == .none) != (sound == .none) { soundToggled(sound != .none) }
            switch target {
            case .app: if let accountManager { _ = updateInAppNotificationSettingsInteractively(accountManager: accountManager, { $0.withUpdatedTone(sound) }).start() }
            case .reactions: engine.loomUpdateNotificationPreferences { $0.reactionSettings.sound = sound }
            case let .category(category):
                engine.loomUpdateNotificationPreferences { settings in
                    Self.updateMessageSettings(&settings, category) { messageSettings in
                        if category == "stories" { messageSettings.storySettings.sound = sound } else { messageSettings.sound = sound }
                    }
                }
            case let .peer(peerId, stories):
                if stories { _ = engine.peers.updatePeerStorySoundInteractive(peerId: peerId, sound: sound).start() } else { _ = engine.peers.updatePeerNotificationSoundInteractive(peerId: peerId, threadId: nil, sound: sound).start() }
            }
        })
    }
    func play(_ id: String) { LoomNotificationTones.sound(id, exactReservedIds: true).map(play) }
    private func play(_ sound: PeerMessageSound) {
        guard sound != .default, sound != .none else { return }
        let postbox = engine.account.postbox, playSound = hooks.playSound
        _ = (engine.peers.notificationSoundList() |> take(1) |> mapToSignal { list in
            fileNameForNotificationSound(postbox: postbox, sound: sound, defaultSound: nil, list: list?.sounds)
        } |> deliverOnMainQueue).start(next: { resource in resource.map(playSound) })
    }
    func upload(_ call: LoomCall) {
        call.waiveTimeout()
        let engine = self.engine, toneTooLarge = hooks.toneTooLarge
        let maxSize = engine.data.get(EngineItem.Configuration.App()) |> map { Int(NotificationSoundSettings.extract(from: $0).maxSize) }
        hooks.chooseToneFiles(call) { files in
            _ = (maxSize |> deliverOnMainQueue).start(next: { maxSize in
                var uploads: [Signal<NotificationSoundList.NotificationSound, UploadNotificationSoundError>] = []
                for file in files {
                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: file)) else { continue }
                    if data.count < maxSize {
                        uploads.append(engine.peers.uploadNotificationSound(title: (file as NSString).lastPathComponent, data: data))
                    } else { toneTooLarge(maxSize, call) }
                }
                guard !uploads.isEmpty else { return call.reply("") }
                call.onCancel((combineLatest(uploads) |> take(1) |> deliverOnMainQueue).start(next: { values in
                    call.reply(.string(values.first.map { LoomNotificationTones.id(.cloud(fileId: $0.file.fileId.id)) } ?? ""))
                }, error: { _ in call.fail("failed") }, completed: { call.reply() }).dispose)
            })
        }
    }
    func remove(_ id: String, _ call: LoomCall) {
        call.waiveTimeout()
        let engine = self.engine
        call.onCancel((engine.peers.notificationSoundList() |> take(1) |> castError(UploadNotificationSoundError.self) |> mapToSignal { list -> Signal<Never, UploadNotificationSoundError> in
            guard let file = list?.sounds.first(where: { LoomNotificationTones.id(.cloud(fileId: $0.file.fileId.id)) == id })?.file else { return .complete() }
            return engine.peers.removeNotificationSound(file: .standalone(media: file))
        } |> deliverOnMainQueue).start(error: { _ in call.fail("failed") }, completed: { call.reply() }).dispose)
    }
}

struct LoomNotificationException { let peer: EnginePeer, settings: TelegramPeerNotificationSettings }

private struct CachedNotificationExceptions { var list: NotificationExceptionsList?, peerIds: [PeerId] }
private let cachedNotificationExceptions = Atomic<[PeerId: CachedNotificationExceptions]>(value: [:])

final class LoomNotificationExceptions {
    private let engine: TelegramEngine, visibility: Signal<LoomTelegramReadVisibility, NoError>, peerIds = ValuePromise<[PeerId]>([], ignoreRepeated: true)
    private let peerIdsValue = Atomic<[PeerId]>(value: []), serverList = Promise<NotificationExceptionsList?>(nil)
    private let loadedPromise = ValuePromise<Bool>(false, ignoreRepeated: true), disposable = MetaDisposable(), accountPeerId: PeerId
    init(engine: TelegramEngine, visibility: Signal<LoomTelegramReadVisibility, NoError>) {
        (self.engine, self.visibility) = (engine, visibility)
        self.accountPeerId = engine.account.peerId
        if let cached = cachedNotificationExceptions.with({ $0[engine.account.peerId] }), let list = cached.list {
            self.serverList.set(.single(list))
            self.updatePeerIds { _ in cached.peerIds }
            self.loadedPromise.set(true)
        }
        self.disposable.set((engine.peers.notificationExceptionsList() |> deliverOnMainQueue).start(next: { [weak self] list in self?.apply(list) }))
    }
    deinit { disposable.dispose() }
    static func mergedPeerIds(_ current: [PeerId], adding incoming: Dictionary<PeerId, TelegramPeerNotificationSettings>.Keys) -> [PeerId] {
        if incoming.isEmpty { return current }
        if current.isEmpty { return Array(incoming) }
        var result = current
        if current.count < 64 || incoming.count < 64 { for id in incoming where !current.contains(id) { result.append(id) } } else {
            if current.count == incoming.count && current.allSatisfy(incoming.contains) { return current }
            let known = Set(current)
            for id in incoming where !known.contains(id) { result.append(id) }
        }
        return result
    }
    static func remainingPeerIds(_ current: [PeerId], afterResetOf snapshot: [PeerId]) -> [PeerId] {
        if current.isEmpty || current == snapshot { return [] }
        if snapshot.isEmpty { return current }
        var remaining: [PeerId] = []
        remaining.reserveCapacity(max(0, current.count - snapshot.count))
        for id in current where !snapshot.contains(id) { remaining.append(id) }
        return remaining
    }
    private func apply(_ list: NotificationExceptionsList) {
        serverList.set(.single(list))
        _ = cachedNotificationExceptions.modify { current in
            var current = current
            current[accountPeerId, default: CachedNotificationExceptions(list: nil, peerIds: [])].list = list
            return current
        }
        updatePeerIds { current in Self.mergedPeerIds(current, adding: list.settings.keys) }
        loadedPromise.set(true)
    }
    private func updatePeerIds(_ f: ([PeerId]) -> [PeerId]) {
        let peerIds = peerIdsValue.modify(f)
        _ = cachedNotificationExceptions.modify { current in
            var current = current
            current[accountPeerId, default: CachedNotificationExceptions(list: nil, peerIds: [])].peerIds = peerIds
            return current
        }
        self.peerIds.set(peerIds)
    }
    func add(_ peerId: PeerId) { updatePeerIds { current in [peerId] + current.filter { $0 != peerId } } }
    func removeAll() {
        let snapshot = peerIdsValue.with { $0 }
        updatePeerIds { current in Self.remainingPeerIds(current, afterResetOf: snapshot) }
    }
    var loaded: Signal<Bool, NoError> { loadedPromise.get() }
    var exceptions: Signal<[LoomNotificationException], NoError> {
        let engine = self.engine, postbox = engine.account.postbox, accountPeerId = self.accountPeerId, serverList = self.serverList.get()
        return peerIds.get() |> mapToSignal { [visibility] peerIds -> Signal<[LoomNotificationException], NoError> in
            if peerIds.isEmpty { return .single([]) }
            let key: PostboxViewKey = .peerNotificationSettings(peerIds: Set(peerIds))
            let settings = postbox.combinedView(keys: [key]) |> map { view -> [PeerId: TelegramPeerNotificationSettings] in
                let values = (view.views[key] as? PeerNotificationSettingsView)?.notificationSettings ?? [:]
                var result: [PeerId: TelegramPeerNotificationSettings] = [:]
                for (peerId, value) in values { if let value = value as? TelegramPeerNotificationSettings { result[peerId] = value } }
                return result
            }
            let peers = engine.data.subscribe(EngineDataMap(peerIds.map { EngineItem.Peer.Peer(id: $0) }))
            return combineLatest(settings, peers, serverList, visibility) |> map { settings, peers, serverList, visibility in
                var result: [LoomNotificationException] = []
                for peerId in peerIds where peerId != accountPeerId && visibility.isVisible(peerId) {
                    guard let peer = peers[peerId].flatMap({ $0 }) ?? serverList?.peers[peerId], !peer.isDeleted else { continue }
                    if let value = settings[peerId] ?? serverList?.settings[peerId] { result.append(LoomNotificationException(peer: peer, settings: value)) }
                }
                return result
            }
        }
    }
}

final class LoomNotificationScreens {
    struct Session: Equatable {
        var session: RecentAccountSession?
        var acceptSecretChats = false, acceptCalls = false
    }
    let exceptions: LoomNotificationExceptions, inAppSounds = ValuePromise(FastSettings.inAppSounds, ignoreRepeated: true)
    private let sessionPromise = ValuePromise(Session(), ignoreRepeated: true), sessionValue = Atomic(value: Session()), activeSessions: ActiveSessionsContext?
    private let disposable = MetaDisposable()
    init(engine: TelegramEngine, visibility: Signal<LoomTelegramReadVisibility, NoError>, activeSessions: ActiveSessionsContext?) {
        (self.exceptions, self.activeSessions) = (LoomNotificationExceptions(engine: engine, visibility: visibility), activeSessions)
        if let activeSessions {
            disposable.set(activeSessions.state.start(next: { [weak self] state in
                self?.updateSession { current in
                    current.session = state.sessions.first(where: { $0.isCurrent })
                    current.acceptCalls = current.session?.flags.contains(.acceptsIncomingCalls) ?? false
                    current.acceptSecretChats = current.session?.flags.contains(.acceptsSecretChats) ?? false
                }
            }))
        }
    }
    deinit { disposable.dispose() }
    var session: Signal<Session, NoError> { sessionPromise.get() }
    private func updateSession(_ f: (inout Session) -> Void) {
        sessionPromise.set(sessionValue.modify { current in
            var current = current
            f(&current)
            return current
        })
    }
    func toggleSecretChats() {
        updateSession { $0.acceptSecretChats.toggle() }
        let current = sessionValue.with { $0 }
        if let session = current.session, let activeSessions { _ = activeSessions.updateSessionAcceptsSecretChats(session, accepts: current.acceptSecretChats).start() }
    }
    func toggleCalls() {
        updateSession { $0.acceptCalls.toggle() }
        let current = sessionValue.with { $0 }
        if let session = current.session, let activeSessions { _ = activeSessions.updateSessionAcceptsIncomingCalls(session, accepts: current.acceptCalls).start() }
    }
    func toggleInAppSounds() {
        let value = !FastSettings.inAppSounds
        FastSettings.toggleInAppSouds(value)
        inAppSounds.set(value)
    }
}

enum LoomNotificationRecords {
    private static let exceptionShape = LoomShape.of(sorted: ["kind", "mute", "sound", "storyHideSender", "storyMute", "storySound"])
    static let reactionSources: [String: PeerReactionNotificationSettings.Sources] = ["everyone": .everyone, "contacts": .contacts, "nobody": .nobody]
    static func name(_ source: PeerReactionNotificationSettings.Sources) -> String { reactionSources.first { $0.value == source }?.key ?? "" }
    /// How an exception's mute reads in the list: a mute that has run out reads as "unmuted", which is what the engine makes of it.
    static func mute(_ state: PeerMuteState, serverNow: Int32 = PeerMuteRules.serverNow()) -> (name: String, until: Int32?) {
        switch PeerMuteRules.state(state) {
        case .followDefault: return ("default", nil)
        case .on: return ("unmuted", nil)
        case let .mutedUntil(until): return until > serverNow ? ("muted", until) : ("unmuted", nil)
        }
    }
    static func name(_ mute: PeerStoryNotificationSettings.Mute) -> String {
        switch mute {
        case .default: return "default"
        case .muted: return "muted"
        case .unmuted: return "unmuted"
        }
    }
    static func name(_ previews: PeerNotificationDisplayPreviews) -> String {
        switch previews {
        case .default: return "default"
        case .show: return "show"
        case .hide: return "hide"
        }
    }
    static func name(_ hideSender: PeerStoryNotificationSettings.HideSender) -> String {
        switch hideSender {
        case .default: return "default"
        case .show: return "show"
        case .hide: return "hide"
        }
    }
    static func kind(_ peer: EnginePeer) -> String {
        switch peer {
        case .user: return "user"
        case .secretChat: return "secretChat"
        case .legacyGroup: return "legacyGroup"
        case let .channel(channel): if case .broadcast = channel.info { return "broadcast" }
            return "supergroup"
        case .community: return "community"
        }
    }
    static func soundFile(_ sound: PeerMessageSound, in list: NotificationSoundList?) -> Value {
        guard case let .cloud(id) = sound, let file = list?.sounds.first(where: { $0.file.fileId.id == id }) else { return .null }
        return LoomNotificationTones.cloudFile(file)
    }
    static func exception(_ exception: LoomNotificationException) -> Value {
        let settings = exception.settings
        return .record(LoomRecord(shape: exceptionShape, values: [ .string(kind(exception.peer)),
            .string(mute(settings.muteState).name), .string(LoomNotificationTones.id(settings.messageSound)),
            .string(name(settings.storySettings.hideSender)), .string(name(settings.storySettings.mute)),
            .string(LoomNotificationTones.id(settings.storySettings.sound))]))
    }
    static func preferences(settings: InAppNotificationSettings, global: GlobalNotificationSettingsSet, exceptions: [LoomNotificationException], accountCount: Int,
                            authorization: String, soundList: NotificationSoundList?, session: LoomNotificationScreens.Session, inAppSounds: Bool) -> Value {
        let unreadTags = settings.totalUnreadCountIncludeTags.compactMap { tag -> Value? in
            switch tag {
            case .group: return "group"
            case .channel: return "channel"
            default: return nil
            }
        }
        let currentSession = session.session.map { _ in
            Value.record(["acceptsSecretChats": .bool(session.acceptSecretChats), "acceptsIncomingCalls": .bool(session.acceptCalls)])
        }
        return [ "loaded": true, "authorization": .string(authorization), "accountCount": .int(accountCount),
            "allAccounts": .bool(settings.notifyAllAccounts), "enabled": .bool(settings.enabled),
            "previews": .bool(settings.displayPreviews), "tone": .string(LoomNotificationTones.id(settings.tone)),
            "toneLegacy": LoomNotificationTones.legacy(settings.tone, saved: soundList?.sounds),
            "file": soundFile(settings.tone, in: soundList), "attention": .bool(settings.requestUserAttention),
            "showNotificationsOutOfFocus": .bool(settings.showNotificationsOutOfFocus), "inAppSounds": .bool(inAppSounds),
            "badge": .bool(settings.badgeEnabled), "unreadTags": .list(unreadTags),
            "unreadCountCategory": .string(String(describing: settings.totalUnreadCountDisplayCategory)),
            "contactsJoined": .bool(global.contactsJoined), "session": currentSession ?? .null,
            "privateChatsEnabled": .bool(global.privateChats.enabled), "groupChatsEnabled": .bool(global.groupChats.enabled),
            "channelsEnabled": .bool(global.channels.enabled), "storiesMute": .string(name(global.privateChats.storySettings.mute)),
            "reactionMessages": .string(name(global.reactionSettings.messages)), "exceptions": .list(exceptions.map(exception))]
    }
    static func reactions(_ settings: PeerReactionNotificationSettings, inApp: InAppNotificationSettings, soundList: NotificationSoundList?) -> Value {
        ["loaded": true, "messages": .string(name(settings.messages)),
            "hideSender": .string(String(describing: settings.hideSender)), "sound": .string(LoomNotificationTones.id(settings.sound)),
            "soundLegacy": LoomNotificationTones.legacy(settings.sound, saved: soundList?.sounds),
            "appTone": .string(LoomNotificationTones.id(inApp.tone)), "appToneLegacy": LoomNotificationTones.legacy(inApp.tone, saved: soundList?.sounds),
            "defaultCloud": .string(LoomNotificationTones.id(defaultCloudPeerNotificationSound)), "file": soundFile(settings.sound, in: soundList)]
    }
    static func category(_ category: String, settings: GlobalNotificationSettingsSet, inAppTone: PeerMessageSound, soundList: NotificationSoundList?,
                         exceptions: [LoomNotificationException], loaded: Bool, automatic: [EnginePeer], records: LoomAppDataRecords) -> Value {
        let messageSettings = LoomAppDataNotifications.messageSettings(settings, category), story = messageSettings.storySettings
        let sound = category == "stories" ? story.sound : messageSettings.sound
        return .record(["ready": true, "loaded": .bool(loaded), "category": .string(category),
            "now": .int(Int(Date().timeIntervalSince1970)), "enabled": .bool(messageSettings.enabled),
            "storyMute": .string(name(story.mute)), "hideSender": .string(name(story.hideSender)),
            "displayPreviews": .bool(messageSettings.displayPreviews), "tone": .string(LoomNotificationTones.id(sound)),
            "toneLegacy": LoomNotificationTones.legacy(sound, saved: soundList?.sounds), "appTone": .string(LoomNotificationTones.id(inAppTone)),
            "appToneLegacy": LoomNotificationTones.legacy(inAppTone, saved: soundList?.sounds),
            "defaultCloud": .string(LoomNotificationTones.id(defaultCloudPeerNotificationSound)), "file": soundFile(sound, in: soundList),
            "exceptions": .list(exceptions.map { exception in
                let settings = exception.settings, mute = mute(settings.muteState)
                return records.namedPeer(exception.peer, id: exception.peer.id.toInt64(), fields: ["kind": .string(kind(exception.peer)), "mute": .string(mute.name),
                    "muteUntil": .optionalInt(mute.until), "tone": .string(LoomNotificationTones.id(settings.messageSound)),
                    "previews": .string(name(settings.displayPreviews)), "hideSender": .string(name(settings.storySettings.hideSender)),
                    "storyMute": .string(name(settings.storySettings.mute)), "storySound": .string(LoomNotificationTones.id(settings.storySettings.sound))])
            }), "automatic": .list(automatic.map { records.namedPeer($0, id: $0.id.toInt64()) })])
    }
    static func exception(_ category: String, settings: TelegramPeerNotificationSettings, global: GlobalNotificationSettingsSet, inAppTone: PeerMessageSound,
                          sounds: [NotificationSoundList.NotificationSound]?, maxSaved: Int) -> Value {
        let categorySettings = LoomAppDataNotifications.messageSettings(global, category), mute = mute(settings.muteState), isStories = category == "stories"
        let tone = isStories ? settings.storySettings.sound : settings.messageSound
        let categoryTone = isStories ? categorySettings.storySettings.sound : categorySettings.sound
        return [ "ready": true, "now": .int(Int(Date().timeIntervalSince1970)), "mute": .string(mute.name),
            "muteUntil": .optionalInt(mute.until), "storyMute": .string(name(settings.storySettings.mute)),
            "enabled": .bool(categorySettings.enabled), "categoryStoryMute": .string(name(categorySettings.storySettings.mute)),
            "displayPreviews": .string(name(settings.displayPreviews)), "hideSender": .string(name(settings.storySettings.hideSender)),
            "categoryDisplayPreviews": .bool(categorySettings.displayPreviews), "categoryHideSender": .string(name(categorySettings.storySettings.hideSender)),
            "tone": .string(LoomNotificationTones.id(tone)), "toneLegacy": LoomNotificationTones.legacy(tone, saved: sounds),
            "categoryTone": .string(LoomNotificationTones.id(categoryTone)), "categoryToneLegacy": LoomNotificationTones.legacy(categoryTone, saved: sounds),
            "defaultCloud": .string(LoomNotificationTones.id(defaultCloudPeerNotificationSound)), "appTone": .string(LoomNotificationTones.id(inAppTone)),
            "appToneLegacy": LoomNotificationTones.legacy(inAppTone, saved: sounds), "maxSaved": .int(maxSaved), "cloud": LoomNotificationTones.cloudFiles(sounds)]
    }
}

extension LoomAppDataNotifications {
    private var screens: LoomNotificationScreens {
        if let sharedScreens { return sharedScreens }
        let screens = LoomNotificationScreens(engine: engine, visibility: hooks.visibility, activeSessions: hooks.context?.activeSessionsContext)
        sharedScreens = screens
        return screens
    }
    private func holding(_ f: @escaping (LoomNotificationScreens) -> AppDataSignal) -> AppDataSignal {
        Signal { [weak self] subscriber in
            guard let self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let screens = self.screens, disposable = f(screens).start(next: subscriber.putNext, completed: subscriber.putCompletion)
            return ActionDisposable {
                disposable.dispose()
                withExtendedLifetime(screens) {}
            }
        }
    }
    private var inAppSettings: Signal<InAppNotificationSettings, NoError> {
        guard let accountManager = hooks.accountManager else { return .single(.defaultSettings) }
        return appNotificationSettings(accountManager: accountManager)
    }
    func preferences() -> AppDataSignal {
        let engine = self.engine, inApp = inAppSettings, accounts = hooks.activeAccounts |> map { $0.count } |> distinctUntilChanged
        let authorization = hooks.notificationAuthorization |> distinctUntilChanged
        return holding { screens in
            let base = combineLatest(queue: .mainQueue(), inApp, engine.loomNotificationPreferences(), screens.exceptions.exceptions, accounts, authorization, engine.peers.notificationSoundList())
            return combineLatest(queue: .mainQueue(), base, screens.session, screens.inAppSounds.get()) |> map { base, session, inAppSounds in
                let (settings, global, exceptions, accountCount, authorization, soundList) = base
                return LoomAppDataUpdate(LoomNotificationRecords.preferences(settings: settings, global: global, exceptions: exceptions, accountCount: accountCount,
                    authorization: authorization, soundList: soundList, session: session, inAppSounds: inAppSounds))
            }
        }
    }
    func reactions() -> AppDataSignal {
        let reactions = engine.loomNotificationPreferences() |> map { $0.reactionSettings } |> distinctUntilChanged
        return combineLatest(queue: .mainQueue(), reactions, inAppSettings, engine.peers.notificationSoundList()) |> map { settings, inApp, list in
            LoomAppDataUpdate(LoomNotificationRecords.reactions(settings, inApp: inApp, soundList: list))
        }
    }
    func category(_ category: String, _ records: LoomAppDataRecords) -> AppDataSignal {
        let engine = self.engine, inApp = inAppSettings
        let automaticPeers: Signal<[EnginePeer], NoError>
        if category == "stories" {
            automaticPeers = combineLatest(engine.peers.recentPeers(), hooks.visibility) |> map { recentPeers, visibility in
                guard case let .peers(peers) = recentPeers else { return [] }
                return peers.map(EnginePeer.init).filter { visibility.isVisible($0.id) }
            }
        } else { automaticPeers = .single([]) }
        return holding { screens in
            combineLatest(queue: .mainQueue(), engine.loomNotificationPreferences(), inApp, engine.peers.notificationSoundList(), screens.exceptions.exceptions, screens.exceptions.loaded, automaticPeers)
            |> map { settings, inApp, soundList, exceptions, loaded, automatic in
                var peers: [PeerId: Peer] = [:]
                for exception in exceptions { peers[exception.peer.id] = exception.peer._asPeer() }
                for peer in automatic { peers[peer.id] = peer._asPeer() }
                let record = LoomNotificationRecords.category(category, settings: settings, inAppTone: inApp.tone, soundList: soundList, exceptions: exceptions, loaded: loaded, automatic: automatic, records: records)
                return LoomAppDataUpdate(record, native: Array(peers.values))
            }
        }
    }
    func exception(_ peerId: PeerId, _ category: String) -> AppDataSignal {
        let settings = engine.loomPeerNotificationSettings(peerId), global = engine.loomNotificationPreferences() |> take(1)
        return combineLatest(queue: .mainQueue(), settings, global, inAppSettings |> take(1), engine.peers.notificationSoundList(), maxSavedCount) |> map { settings, global, inApp, list, maxSaved in
            LoomAppDataUpdate(LoomNotificationRecords.exception(category, settings: settings, global: global, inAppTone: inApp.tone, sounds: list?.sounds, maxSaved: maxSaved))
        }
    }
    func perform(_ requestAction: LoomActionRequest) {
        switch requestAction.fields {
        case .toggleNotification(let inputKey): toggle(inputKey)
        case .setReactionNotifications(let inputFrom):
            guard let from = LoomNotificationRecords.reactionSources[inputFrom] else { return }
            engine.loomUpdateNotificationPreferences { $0.reactionSettings.messages = from }
        case .toggleReactionSender:
            engine.loomUpdateNotificationPreferences { $0.reactionSettings.hideSender = $0.reactionSettings.hideSender == .hide ? .show : .hide }
        case .resetNotifications:
            sharedScreens?.exceptions.removeAll()
            _ = resetPeerNotificationSettings(network: engine.account.network).start()
        case .toggleNotificationCategory(let category):
            updateCategory(category) { settings in
                if category == "stories" { settings.storySettings.mute = settings.storySettings.mute == .unmuted ? .default : .unmuted } else { settings.enabled = !settings.enabled }
            }
        case .toggleImportantStories(let inputCategory): updateCategory(inputCategory) { $0.storySettings.mute = $0.storySettings.mute == .muted ? .default : .muted }
        case .toggleCategoryPreviews(let category):
            updateCategory(category) { settings in
                if category == "stories" { settings.storySettings.hideSender = settings.storySettings.hideSender == .hide ? .show : .hide } else { settings.displayPreviews = !settings.displayPreviews }
            }
        case .removeExceptions(let inputCategory, let inputIds):
            let ids = (inputIds).compactMap { Int64($0.text).map(PeerId.init) }
            guard !ids.isEmpty else { return }
            if inputCategory == "stories" { _ = engine.peers.removeCustomStoryNotificationSettings(peerIds: ids).start() } else { _ = engine.peers.removeCustomNotificationSettings(peerIds: ids).start() }
        case .muteException(let key, _), .muteExceptionUntil(let key, _), .setExceptionStories(let key, _), .setExceptionSender(let key, _), .setExceptionPreviews(let key, _), .keepException(let key), .saveException(let key, _, _, _, _):
            guard let id = Int64(key).map(PeerId.init) else { return }
            let engine = self.engine
            _ = (hooks.visibility |> take(1) |> deliverOnMainQueue).start(next: { [weak self] visibility in
                guard id == engine.account.peerId || visibility.isVisible(id) else { return }
                self?.perform(on: id, requestAction)
            })
        default: break
        }
    }
    private func perform(on id: PeerId, _ requestAction: LoomActionRequest) {
        let peers = engine.peers
        switch requestAction.fields {
        case .muteException(_, let seconds):
            _ = peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: PeerMuteRules.Change(seconds: seconds).muteInterval).start()
        case .muteExceptionUntil(_, let timestamp):
            let interval = Int32(clamping: timestamp - Int(Date().timeIntervalSince1970))
            if interval > 0 { _ = peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: interval).start() }
        case .setExceptionStories(_, let inputMuted):
            sharedScreens?.exceptions.add(id)
            _ = peers.updatePeerStoriesMutedSetting(peerId: id, mute: inputMuted ? .muted : .unmuted).start()
        case .setExceptionSender(_, let inputHide):
            sharedScreens?.exceptions.add(id)
            _ = peers.updatePeerStoriesHideSenderSetting(peerId: id, hideSender: inputHide ? .hide : .show).start()
        case .setExceptionPreviews(_, let inputShow): _ = peers.updatePeerDisplayPreviewsSetting(peerId: id, threadId: nil, displayPreviews: inputShow ? .show : .hide).start()
        case .keepException: sharedScreens?.exceptions.add(id)
        case .saveException(_, let inputCategory, let inputMute, let inputPreviews, let inputSound):
            save(id, stories: inputCategory == "stories", mute: inputMute, previews: inputPreviews, tone: LoomNotificationTones.sound(inputSound.isEmpty ? nil : inputSound, exactReservedIds: true))
        default: return
        }
    }
    private func save(_ id: PeerId, stories: Bool, mute: String, previews: String, tone: PeerMessageSound?) {
        let peers = engine.peers
        if stories {
            if !mute.isEmpty { _ = peers.updatePeerStoriesMutedSetting(peerId: id, mute: mute == "on" ? .unmuted : .muted).start() }
            if !previews.isEmpty { _ = peers.updatePeerStoriesHideSenderSetting(peerId: id, hideSender: previews == "on" ? .show : .hide).start() }
            if let tone { _ = peers.updatePeerStorySoundInteractive(peerId: id, sound: tone).start() }
        } else {
            if !mute.isEmpty { _ = peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: (mute == "on" ? PeerMuteRules.Change.unmute : .forever).muteInterval).start() }
            if !previews.isEmpty { _ = peers.updatePeerDisplayPreviewsSetting(peerId: id, threadId: nil, displayPreviews: previews == "on" ? .show : .hide).start() }
            if let tone { _ = peers.updatePeerNotificationSoundInteractive(peerId: id, threadId: nil, sound: tone).start() }
        }
        if !mute.isEmpty || !previews.isEmpty || tone != nil { sharedScreens?.exceptions.add(id) }
    }
    private func updateCategory(_ category: String, _ f: @escaping (inout MessageNotificationSettings) -> Void) {
        engine.loomUpdateNotificationPreferences { settings in Self.updateMessageSettings(&settings, category, f) }
    }
    private func toggle(_ key: String) {
        guard let accountManager = hooks.accountManager else { return }
        func update(_ f: @escaping (InAppNotificationSettings) -> InAppNotificationSettings) {
            _ = updateInAppNotificationSettingsInteractively(accountManager: accountManager, f).start()
        }
        func toggleTag(_ tag: EnginePeerSummaryCounterTags) {
            update { value in
                var tags = value.totalUnreadCountIncludeTags
                if tags.contains(tag) { tags.remove(tag) } else { tags.insert(tag) }
                return value.withUpdatedTotalUnreadCountIncludeTags(tags)
            }
        }
        switch key {
        case "allAccounts": update { $0.withUpdatedNotifyAllAccounts(!$0.notifyAllAccounts) }
        case "enabled": update { $0.withUpdatedEnables(!$0.enabled) }
        case "previews": update { $0.withUpdatedDisplayPreviews(!$0.displayPreviews) }
        case "attention": update { $0.withUpdatedRequestUserAttention(!$0.requestUserAttention) }
        case "inFocus": update { $0.withUpdatedSnoof(!$0.showNotificationsOutOfFocus) }
        case "badge": update { $0.withUpdatedBadgeEnabled(!$0.badgeEnabled) }
        case "groups": toggleTag(.group)
        case "channels": toggleTag(.channel)
        case "countMessages": update { $0.withUpdatedTotalUnreadCountDisplayCategory($0.totalUnreadCountDisplayCategory == .messages ? .chats : .messages) }
        case "inAppSounds": (sharedScreens ?? screens).toggleInAppSounds()
        case "contactsJoined": engine.loomUpdateNotificationPreferences { $0.contactsJoined = !$0.contactsJoined }
        case "secretChats": sharedScreens?.toggleSecretChats()
        case "calls": sharedScreens?.toggleCalls()
        default: break
        }
    }
}

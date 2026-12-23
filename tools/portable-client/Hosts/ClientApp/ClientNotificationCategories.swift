import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

enum ClientTone {
    static func id(_ sound: PeerMessageSound) -> String {
        switch sound {
        case .none: return "none"
        case .default: return "default"
        case let .bundledModern(id): return "modern.\(id)"
        case let .bundledClassic(id): return "classic.\(id)"
        case let .cloud(id): return "cloud.\(id)"
        }
    }

    static func sound(_ id: String) -> PeerMessageSound? {
        if id == "none" { return PeerMessageSound.none }
        if id == "default" { return .default }
        let parts = id.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, let number = Int64(parts[1]) else { return nil }
        switch parts[0] {
        case "modern": return Int32(exactly: number).map { .bundledModern(id: $0) }
        case "classic": return Int32(exactly: number).map { .bundledClassic(id: $0) }
        case "cloud": return .cloud(fileId: number)
        default: return nil
        }
    }

    static func legacy(_ sound: PeerMessageSound, _ saved: [TelegramMediaFile]) -> Value {
        guard case let .cloud(id) = sound, let old = getCloudLegacySound(id: id) else { return .null }
        return ["index": .int(Int(old.id)), "category": .string("\(old.category)"), "saved": .bool(saved.contains { $0.fileId.id == id })]
    }

    static func file(_ file: TelegramMediaFile) -> Value {
        ["id": .string(id(.cloud(fileId: file.fileId.id))), "fileName": file.fileName.map { .string($0) } ?? .null, "voice": .bool(file.isVoice)]
    }
}

struct ClientTones {
    let saved: [TelegramMediaFile]
    let app: PeerMessageSound

    var files: Value { .list(saved.map(ClientTone.file)) }

    func file(_ sound: PeerMessageSound) -> Value { saved.first { sound == .cloud(fileId: $0.fileId.id) }.map(ClientTone.file) ?? .null }

    func facts(_ name: String, _ sound: PeerMessageSound) -> [String: Value] {
        [name: .string(ClientTone.id(sound)), name + "Legacy": ClientTone.legacy(sound, saved), "defaultCloud": .string(ClientTone.id(defaultCloudPeerNotificationSound)), "appTone": .string(ClientTone.id(app)), "appToneLegacy": ClientTone.legacy(app, saved)]
    }
}

extension GlobalNotificationSettingsSet {
    subscript(category: String) -> MessageNotificationSettings {
        get { category == "groupChats" ? groupChats : category == "channels" ? channels : privateChats }
        set {
            switch category {
            case "groupChats": groupChats = newValue
            case "channels": channels = newValue
            default: privateChats = newValue
            }
        }
    }

    func tone(_ category: String) -> PeerMessageSound { category == "stories" ? self[category].storySettings.sound : self[category].sound }

    mutating func apply(_ action: LoomActionRequest.Fields) -> Bool {
        switch action {
        case .toggleNotificationCategory("stories"): self["stories"].storySettings.mute = self["stories"].storySettings.mute == .unmuted ? .default : .unmuted
        case let .toggleNotificationCategory(category): self[category].enabled.toggle()
        case let .toggleImportantStories(category): self[category].storySettings.mute = self[category].storySettings.mute == .muted ? .default : .muted
        case .toggleCategoryPreviews("stories"): self["stories"].storySettings.hideSender = self["stories"].storySettings.hideSender == .hide ? .show : .hide
        case let .toggleCategoryPreviews(category): self[category].displayPreviews.toggle()
        case .setReactionNotifications("everyone"): reactionSettings.messages = .everyone
        case .setReactionNotifications("contacts"): reactionSettings.messages = .contacts
        case .setReactionNotifications("nobody"): reactionSettings.messages = .nobody
        case .toggleReactionSender: reactionSettings.hideSender = reactionSettings.hideSender == .hide ? .show : .hide
        case let .setNotificationTone(target, id):
            guard let sound = ClientTone.sound(id) else { return false }
            switch (target["kind"]?.asString, target["category"]?.asString) {
            case ("reactions", _): reactionSettings.sound = sound
            case ("category", "stories"): self["stories"].storySettings.sound = sound
            case let ("category", category?): self[category].sound = sound
            default: return false
            }
        default: return false
        }
        return true
    }
}

struct ClientNotificationException {
    let peer: Peer
    let settings: TelegramPeerNotificationSettings
}

struct ClientNotificationExceptions {
    enum Change: Equatable {
        case mute(Int32), previews(PeerNotificationDisplayPreviews), sound(PeerMessageSound)
        case stories(PeerStoryNotificationSettings.Mute), sender(PeerStoryNotificationSettings.HideSender), storySound(PeerMessageSound)
    }

    private(set) var ids: [PeerId] = []
    private(set) var stored: [PeerId: ClientNotificationException] = [:]
    private(set) var loaded = false

    mutating func load(_ list: NotificationExceptionsList) {
        let known = Set(ids)
        ids += list.settings.keys.filter { !known.contains($0) }.sorted()
        stored = list.settings.reduce(into: [:]) { result, item in result[item.key] = list.peers[item.key].map { ClientNotificationException(peer: $0._asPeer(), settings: item.value) } }
        loaded = true
    }

    mutating func add(_ id: PeerId) { if !ids.contains(id) { ids.append(id) } }

    mutating func reset() { (ids, stored) = ([], [:]) }

    func resolved(_ settings: [PeerId: TelegramPeerNotificationSettings], _ peers: [PeerId: Peer], own: PeerId) -> [ClientNotificationException] {
        ids.compactMap { id in
            guard id != own, let peer = peers[id] ?? stored[id]?.peer, !peer.isDeleted, let settings = settings[id] ?? stored[id]?.settings else { return nil }
            return ClientNotificationException(peer: peer, settings: settings)
        }
    }

    static func changes(_ action: LoomActionRequest.Fields) -> (peer: PeerId, changes: [Change])? {
        func made(_ peer: String, _ changes: [Change]) -> (peer: PeerId, changes: [Change])? { Int64(peer).map { (PeerId($0), changes) } }
        switch action {
        case let .muteException(peer, seconds): return made(peer, [.mute(Int32(clamping: seconds))])
        case let .setExceptionPreviews(peer, show): return made(peer, [.previews(show ? .show : .hide)])
        case let .setExceptionStories(peer, muted): return made(peer, [.stories(muted ? .muted : .unmuted)])
        case let .setExceptionSender(peer, hide): return made(peer, [.sender(hide ? .hide : .show)])
        case let .keepException(peer): return made(peer, [])
        case let .saveException(peer, category, mute, previews, sound):
            let stories = category == "stories"
            let first: Change? = mute.isEmpty ? nil : stories ? .stories(mute == "on" ? .unmuted : .muted) : .mute(mute == "on" ? 0 : .max)
            let second: Change? = previews.isEmpty ? nil : stories ? .sender(previews == "on" ? .show : .hide) : .previews(previews == "on" ? .show : .hide)
            return made(peer, [first, second, ClientTone.sound(sound).map { stories ? .storySound($0) : .sound($0) }].compactMap { $0 })
        case let .setNotificationTone(target, id):
            guard target["kind"]?.asString == "peer", let peer = target["peer"]?.asString, let sound = ClientTone.sound(id) else { return nil }
            return made(peer, [target["category"]?.asString == "stories" ? .storySound(sound) : .sound(sound)])
        default: return nil
        }
    }
}

final class ClientNotificationCategories {
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let server: Signal<NotificationExceptionsList, NoError>
    private let list = Promise(ClientNotificationExceptions())
    private var known = ClientNotificationExceptions() { didSet { list.set(.single(known)) } }
    private let loading = MetaDisposable()
    private let manager: ClientAlertSettings.Manager
    private let sample: Bool
    let global: Signal<GlobalNotificationSettingsSet, NoError>

    init(_ account: Account, engine: TelegramEngine, labels: ClientLabels, avatars: ClientAvatars, manager: ClientAlertSettings.Manager, sample: Bool) {
        (self.account, self.engine, self.labels, self.avatars, self.manager, self.sample) = (account, engine, labels, avatars, manager, sample)
        server = sample ? .single(ClientSample.exceptions) : engine.peers.notificationExceptionsList()
        global = account.postbox.preferencesView(keys: [PreferencesKeys.globalNotifications]) |> map { $0.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self)?.effective ?? .defaultSettings }
    }

    deinit { loading.dispose() }

    func load() {
        if sample, known.loaded { return }
        loading.set((server |> deliverOnMainQueue).start(next: { [weak self] in self?.known.load($0) }))
    }

    func reset() {
        loading.set(nil)
        known.reset()
    }

    private var listed: Signal<(exceptions: [ClientNotificationException], loaded: Bool), NoError> {
        let postbox = account.postbox, own = account.peerId
        return list.get() |> mapToSignal { known in
            let key = PostboxViewKey.peerNotificationSettings(peerIds: Set(known.ids))
            return combineLatest(postbox.combinedView(keys: [key]), postbox.multiplePeersView(known.ids)) |> map { views, peers in
                let settings = (views.views[key] as? PeerNotificationSettingsView)?.notificationSettings.compactMapValues { $0 as? TelegramPeerNotificationSettings }
                return (known.resolved(settings ?? [:], peers.peers, own: own), known.loaded)
            }
        }
    }

    private var tones: Signal<ClientTones, NoError> {
        combineLatest(engine.peers.notificationSoundList(), appNotificationSettings(accountManager: manager)) |> map { ClientTones(saved: $0?.sounds.map(\.file) ?? [], app: $1.tone) }
    }

    private var limit: Signal<Value, NoError> { engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()) |> map { .int(NotificationSoundSettings.extract(from: $0).maxSavedCount) } }

    var device: Signal<[String: Value], NoError> {
        combineLatest(ClientAlertSettings.fields(manager), tones) |> map { fields, tones in fields.merging(tones.facts("tone", tones.app)) { $1 }.merging(["file": tones.file(tones.app)]) { $1 } }
    }

    var exceptions: Signal<[Value], NoError> { listed |> map { [labels] in $0.exceptions.map { .record(LoomRecord(Self.record($0, labels))) } } }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case let .notificationCategory(name): return category(name)
        case let .notificationException(peer, category): return Int64(peer).map { exception(PeerId($0), category) }
        case let .notificationSounds(target): return sounds(target)
        case .reactionNotifications:
            return combineLatest(global, tones) |> map { global, tones in
                let settings = global.reactionSettings
                return .record(LoomRecord(tones.facts("sound", settings.sound).merging(["loaded": true, "messages": .string("\(settings.messages)"), "hideSender": .string("\(settings.hideSender)"), "file": tones.file(settings.sound)]) { $1 }))
            }
        default: return nil
        }
    }

    func perform(_ action: LoomActionRequest.Fields) -> Bool {
        if case let .removeExceptions(category, ids) = action {
            let peers = ids.compactMap { $0.asString.flatMap(Int64.init) }.map { PeerId($0) }
            let _ = (category == "stories" ? engine.peers.removeCustomStoryNotificationSettings(peerIds: peers) : engine.peers.removeCustomNotificationSettings(peerIds: peers)).start()
        } else if let (peer, changes) = ClientNotificationExceptions.changes(action) {
            known.add(peer)
            for change in changes { let _ = request(change, peer).start() }
        } else {
            var probe = GlobalNotificationSettingsSet.defaultSettings
            guard probe.apply(action) else { return false }
            let _ = updateGlobalNotificationSettingsInteractively(postbox: account.postbox) { settings in
                var settings = settings
                _ = settings.apply(action)
                return settings
            }.start()
        }
        return true
    }

    func remove(_ tone: String, _ call: LoomCall) {
        let peers = engine.peers
        let removing = tones |> take(1) |> castError(UploadNotificationSoundError.self) |> mapToSignal { tones -> Signal<Never, UploadNotificationSoundError> in
            guard let file = tones.saved.first(where: { ClientTone.id(.cloud(fileId: $0.fileId.id)) == tone }) else { return .complete() }
            return peers.removeNotificationSound(file: .standalone(media: file))
        }
        call.waiveTimeout()
        call.onCancel((removing |> deliverOnMainQueue).start(error: { _ in call.fail("failed") }, completed: { call.reply() }).dispose)
    }

    private func request(_ change: ClientNotificationExceptions.Change, _ id: PeerId) -> Signal<Void, NoError> {
        let peers = engine.peers
        switch change {
        case let .mute(seconds): return peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: seconds)
        case let .previews(previews): return peers.updatePeerDisplayPreviewsSetting(peerId: id, threadId: nil, displayPreviews: previews)
        case let .sound(sound): return peers.updatePeerNotificationSoundInteractive(peerId: id, threadId: nil, sound: sound)
        case let .stories(mute): return peers.updatePeerStoriesMutedSetting(peerId: id, mute: mute)
        case let .sender(sender): return peers.updatePeerStoriesHideSenderSetting(peerId: id, hideSender: sender)
        case let .storySound(sound): return peers.updatePeerStorySoundInteractive(peerId: id, sound: sound)
        }
    }

    private func settings(_ id: PeerId) -> Signal<TelegramPeerNotificationSettings, NoError> {
        let key = PostboxViewKey.peerNotificationSettings(peerIds: [id])
        let stored = known.stored[id]?.settings ?? TelegramPeerNotificationSettings(muteState: .default, messageSound: .default, displayPreviews: .default, storySettings: .default)
        return account.postbox.combinedView(keys: [key]) |> map { ($0.views[key] as? PeerNotificationSettingsView)?.notificationSettings[id] as? TelegramPeerNotificationSettings ?? stored }
    }

    private static func mute(_ state: PeerMuteState) -> [String: Value] {
        switch state {
        case .default: return ["mute": "default"]
        case .unmuted: return ["mute": "unmuted"]
        case let .muted(until): return ["mute": "muted", "muteUntil": .int(Int(until))]
        }
    }

    private static func record(_ exception: ClientNotificationException, _ labels: ClientLabels) -> [String: Value] {
        let settings = exception.settings, stories = settings.storySettings, kind = labels.kind(exception.peer), sound = Value.string(ClientTone.id(settings.messageSound)), sender = Value.string("\(stories.hideSender)")
        return mute(settings.muteState).merging([
            "id": .string(String(exception.peer.id.toInt64())), "title": .string(labels.person(exception.peer)), "kind": .string(["group": "legacyGroup", "channel": "broadcast"][kind] ?? kind), "tone": sound, "sound": sound,
            "previews": .string("\(settings.displayPreviews)"), "storyMute": .string("\(stories.mute)"), "hideSender": sender, "storyHideSender": sender, "storySound": .string(ClientTone.id(stories.sound)),
        ]) { $1 }
    }

    private func category(_ name: String) -> Signal<Value, NoError> {
        let labels = labels, avatars = avatars
        let recent: Signal<[Peer], NoError> = name != "stories" ? .single([]) : engine.peers.recentPeers() |> map {
            if case let .peers(peers) = $0 { return peers }
            return []
        }
        return combineLatest(global, tones, listed, recent) |> deliverOnMainQueue |> map { global, tones, listed, recent in
            let settings = global[name], stories = settings.storySettings, tone = global.tone(name)
            for peer in listed.exceptions.map(\.peer) + recent { _ = avatars.name(peer) }
            return .record(LoomRecord(tones.facts("tone", tone).merging([
                "ready": true, "loaded": .bool(listed.loaded), "category": .string(name), "now": .int(Int(Date().timeIntervalSince1970)), "enabled": .bool(settings.enabled), "displayPreviews": .bool(settings.displayPreviews),
                "storyMute": .string("\(stories.mute)"), "hideSender": .string("\(stories.hideSender)"), "file": tones.file(tone),
                "exceptions": .list(listed.exceptions.map { .record(LoomRecord(Self.record($0, labels))) }),
                "automatic": .list(recent.map { ["id": .string(String($0.id.toInt64())), "title": .string(labels.person($0))] }),
            ]) { $1 }))
        }
    }

    private func exception(_ id: PeerId, _ category: String) -> Signal<Value, NoError> {
        combineLatest(settings(id) |> take(1), global |> take(1), tones, limit) |> map { settings, global, tones, limit in
            let isStories = category == "stories", stories = settings.storySettings, shared = global[category]
            let own = tones.facts("tone", isStories ? stories.sound : settings.messageSound), inherited = tones.facts("categoryTone", global.tone(category))
            return .record(LoomRecord(own.merging(inherited) { $1 }.merging(Self.mute(settings.muteState)) { $1 }.merging([
                "ready": true, "now": .int(Int(Date().timeIntervalSince1970)), "enabled": .bool(shared.enabled), "displayPreviews": .string("\(settings.displayPreviews)"), "categoryDisplayPreviews": .bool(shared.displayPreviews),
                "storyMute": .string("\(stories.mute)"), "categoryStoryMute": .string("\(shared.storySettings.mute)"), "hideSender": .string("\(stories.hideSender)"), "categoryHideSender": .string("\(shared.storySettings.hideSender)"),
                "maxSaved": limit, "cloud": tones.files,
            ]) { $1 }))
        }
    }

    private func sounds(_ target: LoomRecord?) -> Signal<Value, NoError> {
        let category = target?["category"]?.asString ?? "", tone: Signal<PeerMessageSound, NoError>
        switch target?["kind"]?.asString {
        case "reactions": tone = global |> map(\.reactionSettings.sound)
        case "category": tone = global |> map { $0.tone(category) }
        case "peer": tone = target?["peer"]?.asString.flatMap(Int64.init).map { settings(PeerId($0)) |> map { category == "stories" ? $0.storySettings.sound : $0.messageSound } } ?? .single(.default)
        default: tone = tones |> map(\.app)
        }
        return combineLatest(tone, tones, limit) |> map { tone, tones, limit in
            .record(LoomRecord(tones.facts("tone", tone).merging(["ready": true, "maxSavedCount": limit, "cloud": tones.files]) { $1 }))
        }
    }
}

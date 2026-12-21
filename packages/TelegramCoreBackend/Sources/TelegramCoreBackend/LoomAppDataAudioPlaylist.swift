import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountHooks {
    public typealias AudioPlaylistScopeInfo = (
        chat: (peerId: PeerId, index: MessageIndex, messages: [Message], filter: ((Message) -> Bool)?)?,
        profile: (peer: EnginePeer, selected: TelegramMediaFile, music: ProfileSavedMusicContext)?,
        setLookup: (@escaping (String) -> Message?, @escaping (String) -> FileMediaReference?) -> Void
    )
    public typealias AudioPlaylistHost = (
        scope: (LoomCall) -> AudioPlaylistScopeInfo?,
        musicHistory: (LoomCall, PeerId, MessageIndex, Int, Bool) -> Signal<(loading: Bool, earlier: MessageIndex?, later: MessageIndex?, messages: [Message]), NoError>,
        expandMessages: ([Message]) -> [Message], audioFile: (Message) -> TelegramMediaFile?,
        musicText: (TelegramMediaFile) -> (title: String, artist: String), hasArtwork: (TelegramMediaFile) -> Bool,
        observePlayback: (LoomCall, @escaping (Value) -> Void) -> () -> Void,
        scrollToTrack: (LoomCall, Double, String, Double) -> Void, control: (LoomCall, String, Value, TelegramMediaFile?) -> Void,
        seek: (LoomCall, Double) -> Void, searchArtist: (LoomCall, String) -> Void,
        sendToSelf: (TelegramMediaFile) -> Void, currentSavedReference: (LoomCall, String) -> FileMediaReference?
    )
}

final class LoomAudioPlaylistStore { var sessions: [ObjectIdentifier: LoomAudioPlaylistSession] = [:] }

final class LoomAudioPlaylistSession {
    private struct PageRequest: Equatable { let index: MessageIndex, upper: Bool }
    private let engine: TelegramEngine, host: LoomAppDataAccountHooks.AudioPlaylistHost, scope: LoomAppDataAccountHooks.AudioPlaylistScopeInfo
    private let location = ValuePromise<PageRequest>(ignoreRepeated: true)
    private let movablePeer: PeerReference?
    private var earlier: MessageIndex?, later: MessageIndex?, request: PageRequest?
    private var messages: [String: Message] = [:], profileFiles: [String: TelegramMediaFile] = [:]

    init(engine: TelegramEngine, host: LoomAppDataAccountHooks.AudioPlaylistHost, scope: LoomAppDataAccountHooks.AudioPlaylistScopeInfo) {
        (self.engine, self.host, self.scope) = (engine, host, scope)
        if let p = scope.profile, p.peer.id == engine.account.peerId { movablePeer = PeerReference(p.peer._asPeer()) } else { movablePeer = nil }
        scope.setLookup({ [weak self] in self?.messages[$0] }, { [weak self] in self?.profileReference($0) })
    }

    static func messageKey(_ id: MessageId) -> String { "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)" }
    static func profileKey(_ file: TelegramMediaFile) -> String { "\(file.fileId.namespace)_\(file.fileId.id)" }

    func file(_ id: String) -> TelegramMediaFile? { profileFiles[id] ?? messages[id].flatMap(host.audioFile) }

    func profileReference(_ id: String) -> FileMediaReference? {
        guard let p = scope.profile, let file = file(id) ?? (Self.profileKey(p.selected) == id ? p.selected : nil) else { return nil }
        return PeerReference(p.peer._asPeer()).map { .savedMusic(peer: $0, media: file) } ?? .standalone(media: file)
    }

    func observeTracks(_ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        if let chat = scope.chat {
            if !chat.messages.isEmpty {
                emit(record(chat.messages, mode: "chat", anchor: Self.messageKey(chat.index.id)))
                return {}
            }
            let initialAnchor = Self.messageKey(chat.index.id), host = self.host
            requestPage(chat.index, upper: true)
            let sig = location.get() |> mapToSignal { page in
                host.musicHistory(call, chat.peerId, page.index, 50, page.upper)
            } |> deliverOnMainQueue
            return sig.start(next: { [weak self] update in
                guard let self else { return }
                if update.loading {
                    (self.earlier, self.later) = (nil, nil)
                    emit(self.record([], mode: "chat", anchor: ""))
                } else {
                    (self.earlier, self.later) = (update.earlier, update.later)
                    let filtered = update.messages.filter { chat.filter?($0) ?? true }
                    emit(self.record(filtered, mode: "chat", anchor: initialAnchor))
                }
            }).dispose
        }
        if let profile = scope.profile {
            let mode = profile.peer.id == engine.account.peerId ? "own" : "profile"
            let title = Self.compactTitle(profile.peer._asPeer()), anchor = Self.profileKey(profile.selected)
            return (profile.music.state |> deliverOnMainQueue).start(next: { [weak self] state in
                guard let self else { return }
                let files = state.files.isEmpty && state.count == nil ? [profile.selected] : state.files
                self.profileFiles = Dictionary(files.map { (Self.profileKey($0), $0) }, uniquingKeysWith: { first, _ in first })
                let tracks = files.map { self.track($0, id: Self.profileKey($0), message: nil) }
                emit(self.queue(tracks, mode: mode, title: title, anchor: anchor))
            }).dispose
        }
        emit(.null)
        return {}
    }

    private static func compactTitle(_ peer: Peer) -> String {
        switch peer {
        case let user as TelegramUser: return [user.firstName, user.lastName, user.phone].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        case let channel as TelegramChannel: return channel.title
        case let group as TelegramGroup: return group.title
        case let community as TelegramCommunity: return community.title
        default: return ""
        }
    }

    private func record(_ items: [Message], mode: String, anchor: String) -> Value {
        messages.removeAll(keepingCapacity: true)
        let tracks = host.expandMessages(items).compactMap { message -> Value? in
            guard let file = message.media.first as? TelegramMediaFile else { return nil }
            let id = Self.messageKey(message.id)
            if messages[id] == nil { messages[id] = message }
            return track(file, id: id, message: message)
        }
        return queue(tracks, mode: mode, title: "", anchor: anchor)
    }

    private func track(_ file: TelegramMediaFile, id: String, message: Message?) -> Value {
        let (title, artist) = host.musicText(file)
        return .record([
            "id": .string(id), "saveId": .string(String(file.fileId.id)), "music": .bool(file.isMusic),
            "title": .string(title), "artist": .string(artist), "timestamp": message.map { .int(Int($0.timestamp)) } ?? .null,
            "namespace": message.map { .int(Int($0.id.namespace)) } ?? .null, "message": message.map { .int(Int($0.id.id)) } ?? .null,
            "peer": message.map { .int(Int($0.id.peerId.toInt64())) } ?? .null,
            "duration": file.duration.flatMap { Int(exactly: $0.rounded(.towardZero)) }.map(Value.int) ?? .null,
            "size": file.size.map { .int(Int($0)) } ?? .null, "hasArtwork": .bool(message == nil || host.hasArtwork(file)),
        ])
    }

    private func queue(_ tracks: [Value], mode: String, title: String, anchor: String) -> Value {
        .record([
            "items": .list(tracks), "mode": .string(mode), "title": .string(title), "anchor": .string(anchor),
            "movable": .bool(movablePeer != nil), "hasEarlier": .bool(earlier != nil), "hasLater": .bool(later != nil),
        ])
    }

    func page(_ direction: String) {
        if scope.chat != nil {
            if direction == "top", let later { requestPage(later, upper: true) }
            else if direction == "bottom", let earlier { requestPage(earlier, upper: false) }
        } else if let profile = scope.profile, direction == "bottom" {
            profile.music.loadMore()
        }
    }

    private func requestPage(_ index: MessageIndex, upper: Bool) {
        let next = PageRequest(index: index, upper: upper)
        guard request != next else { return }
        request = next
        location.set(next)
    }

    func setSaved(id: String, add: Bool, fromRow: Bool, call: LoomCall) {
        let reference = fromRow ? (profileReference(id) ?? file(id).map { .standalone(media: $0) }) : host.currentSavedReference(call, id)
        guard let reference else { return }
        if let music = scope.profile?.music {
            if add { _ = music.addMusic(file: reference).start() }
            else { _ = music.removeMusic(file: reference).start() }
        } else if add { _ = engine.peers.addSavedMusic(file: reference).start() }
        else { _ = engine.peers.removeSavedMusic(file: reference).start() }
    }

    func move(track: String, after: String?) {
        guard let profile = scope.profile, let movablePeer, let file = profileFiles[track], track != after else { return }
        var afterFile: FileMediaReference?
        if let after { guard let f = profileFiles[after] else { return }; afterFile = .savedMusic(peer: movablePeer, media: f) }
        _ = profile.music.addMusic(file: .savedMusic(peer: movablePeer, media: file), afterFile: afterFile).start()
    }
}

extension LoomAppDataAccountBackend {
    func audioPlaylistSavedIds() -> AppDataSignal {
        engine.peers.savedMusicIds() |> deliverOnMainQueue |> map { ids in
            LoomAppDataUpdate(.list((ids ?? []).map { .string(String($0)) }))
        }
    }

    func startAudioPlaylist(_ read: LoomAppDataRead, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let host = hooks.audioPlaylistHost() else { emit(.null); return {} }
        if read == .audioPlaylistPlayback { return host.observePlayback(call, emit) }
        guard let origin = call.origin, let scope = host.scope(call) else { emit(.null); return {} }
        let key = ObjectIdentifier(origin), store = audioPlaylistStore
        let session = LoomAudioPlaylistSession(engine: engine, host: host, scope: scope)
        store.sessions[key] = session
        let stop = session.observeTracks(call, emit)
        return {
            stop()
            if store.sessions[key] === session { store.sessions[key] = nil }
        }
    }

    func performAudioPlaylistAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = hooks.audioPlaylistHost() else { return }
        let session = call.origin.flatMap { audioPlaylistStore.sessions[ObjectIdentifier($0)] }
        switch requestAction.fields {
        case .audioPlaylistScrollToTrack(let top, let inputCenterId, let inputRowHeight):
            host.scrollToTrack(call, top, inputCenterId, inputRowHeight)
        case .audioPlaylistControl(let cmd, let inputReveal):
            let file = cmd == "track" ? session?.file(inputReveal.text) : nil
            host.control(call, cmd, inputReveal, file)
        case .audioPlaylistSeek(let inputProgress):
            host.seek(call, inputProgress)
        case .audioPlaylistSearchArtist(let inputArtist): host.searchArtist(call, inputArtist)
        case .audioPlaylistPage(let inputDirection): session?.page(inputDirection)
        case .audioPlaylistSetSaved(let inputId, let inputAdd, let inputFromRow): session?.setSaved(id: inputId, add: inputAdd, fromRow: inputFromRow, call: call)
        case .audioPlaylistSendToSelf(let inputTrack):
            if let file = session?.file(inputTrack) { host.sendToSelf(file) }
        case .audioPlaylistMove(let inputTrack, let inputAfter): session?.move(track: inputTrack, after: inputAfter)
        default: break
        }
    }
}

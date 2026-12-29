import ChatHistoryModel
import Colors
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramMediaResources

final class AudioPlaylistPage: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol, player: APController
    private let chat: EngineMessage.Index?, profile: (peer: EnginePeer, selected: TelegramMediaFile, music: ProfileSavedMusicContext)?, movablePeer: PeerReference?
    private let location = ValuePromise<EngineMessage.Index>(ignoreRepeated: true)
    private var earlier: EngineMessage.Index?, later: EngineMessage.Index?
    private var messages: [String: (message: EngineRawMessage, original: EngineMessage.Index)] = [:], files: [String: TelegramMediaFile] = [:]

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let player: APController = arguments.native("player") else { return nil }
        let opened: (EnginePeer, TelegramMediaFile)? = arguments.native("profile")
        (self.context, self.player) = (context, player)
        if player is APChatMusicController, case let .song(message)? = player.currentSong?.entry {
            (chat, profile) = (EngineMessage.Index(message), nil)
        } else if let player = player as? APProfileSavedController, let (peer, file) = opened ?? player.currentSong?.mediaFile.map({ (player.peer, $0) }) {
            (chat, profile) = (nil, (peer, file, player.profileMusicContext))
        } else { return nil }
        movablePeer = profile.flatMap { $0.peer.id == context.peerId ? PeerReference($0.peer._asPeer()) : nil }
    }

    static func profileKey(_ file: TelegramMediaFile) -> String { "\(file.fileId.namespace)_\(file.fileId.id)" }
    private func image(_ reference: FileMediaReference, scale: CGFloat) -> LoomMessageImages.Source {
        let file = reference.media
        let preview: TelegramMediaImageRepresentation
        if let largest = largestImageRepresentation(file.previewRepresentations) { preview = largest } else {
            let (title, performer) = file.musicText
            let resource = ExternalMusicAlbumArtResource(title: title, performer: performer, isThumbnail: false)
            preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 512, height: 512), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        }
        return LoomMessageImages.file(account: context.account, reference: reference.withMedia(file.withUpdatedPreviewRepresentations([preview])), scale: scale)
    }

    private func palette(_ peer: EnginePeer) -> Value {
        let colors = peer.profileColor.map { context.peerNameColors.getProfile($0) }, name = peer.emojiStatus.flatMap { _ in peer.nameColor?.profileColors(context) }
        func color(_ value: PlatformColor?) -> Value { value.map { .int(Int($0.rgb)) } ?? .null }
        var gift: Value = .null
        if case let .starGift(_, _, _, _, pattern, inner, outer, _, _)? = peer.emojiStatus?.content {
            gift = ["inner": .int(Int(UInt32(bitPattern: inner))), "outer": .int(Int(UInt32(bitPattern: outer))), "pattern": .string(String(pattern))]
        }
        return ["main": color(colors?.main), "secondary": color(colors?.secondary), "nameMain": color(name?.main), "nameSecondary": color(name?.secondary), "gift": gift,
                "background": peer.profileBackgroundEmojiId.map { .string(String($0)) } ?? .null, "status": peer.emojiStatus.map { .string(String($0.fileId)) } ?? .null]
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = audioPlayerLibraries { [player] in player }
        screen.libraries = libraries
        libraries.bind.audioPlayer.playback { [context, player] emit in AudioPlaybackObserver(player, peerId: context.peerId, update: { emit($0) }, completed: { _ in emit(.null) }).detach }
        let images = LoomImagePipeline()
        LoomMessageImages.register(images, prefix: "playlist-artwork:") { [weak self, context] name, scale in
            guard let message = self?.messages[String(name.dropFirst("playlist-artwork:".count))]?.message, let file = audioMessageFile(message), let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            return .single(LoomMessageImages.file(account: context.account, reference: peerMediaMusicArtworkReference(file, message: EngineMessage(message), resource: resource), scale: scale))
        }
        LoomMessageImages.register(images, prefix: "playlist-cover:") { [weak self, player] name, scale in
            guard let song = player.currentSong, case .song = song.entry else { return .single(nil) }
            guard let resource = song.coverResource, name == "playlist-cover:\(resource.id.stringRepresentation)", let reference = song.fileReference else { return .single(nil) }
            return .single(self?.image(reference, scale: scale))
        }
        LoomMessageImages.register(images, prefix: "profile-artwork:") { [weak self, player] name, scale in
            let id = String(name.dropFirst("profile-artwork:".count))
            if case let .savedMusic(reference, _)? = player.currentSong?.entry, Self.profileKey(reference.media) == id { return .single(self?.image(reference, scale: scale)) }
            return .single(self.flatMap { page in page.reference(id).map { page.image($0, scale: scale) } })
        }
        LoomMessageImages.register(images, prefix: "music-pattern:") { [context] name, scale in
            guard let fileId = Int64(name.dropFirst("music-pattern:".count)) else { return .single(nil) }
            return context.engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { files in
                files[fileId].map { LoomMessageImages.emoji(postbox: context.account.postbox, file: $0, scale: scale) }
            }
        }
        screen.images = images
        if let profile { screen.state["palette"] = palette(profile.peer) } else { screen.state["chatQueue"] = true }
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("audioPlaylist") { self } }

    private func file(_ id: String) -> TelegramMediaFile? { files[id] ?? (messages[id]?.message).flatMap(audioMessageFile) }

    private func reference(_ id: String) -> FileMediaReference? {
        guard let profile, let file = file(id) ?? (Self.profileKey(profile.selected) == id ? profile.selected : nil) else { return nil }
        return PeerReference(profile.peer._asPeer()).map { .savedMusic(peer: $0, media: file) } ?? .standalone(media: file)
    }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        if case .audioPlaylistSavedIds = request.fields { return (context.engine.peers.savedMusicIds() |> deliverOnMainQueue).start(next: { update(.list(($0 ?? []).map { .string(String($0)) })) }).dispose }
        if let chat, let player = player as? APChatMusicController {
            let anchor = LoomMediaImages.key(chat.id)
            if !player.messages.isEmpty {
                update(queue(player.messages, anchor: anchor))
                return {}
            }
            let filter = player.messageFilter
            location.set(chat)
            return (location.get() |> mapToSignal { index in
                let anchor = EngineMessageHistoryAnchorIndex.message(index)
                return player.account.viewTracker.aroundMessageHistoryViewForLocation(player.chatLocationInput, index: anchor, anchorIndex: anchor, count: 50, fixedCombinedReadStates: nil, tag: .tag(.music), orderStatistics: [], additionalData: [])
            } |> deliverOnMainQueue).start(next: { [weak self] view, _, _ in
                guard let self else { return }
                (earlier, later) = (view.earlierId, view.laterId)
                update(queue(view.entries.map(\.message).filter { filter?($0) ?? true }, anchor: anchor))
            }).dispose
        }
        guard let profile else { return {} }
        let anchor = Self.profileKey(profile.selected), title = profile.peer._asPeer().compactDisplayTitle
        return (profile.music.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else { return }
            let shown = state.files.isEmpty && state.count == nil ? [profile.selected] : state.files
            files = Dictionary(shown.map { (Self.profileKey($0), $0) }, uniquingKeysWith: { first, _ in first })
            update(queue(shown.map { self.track($0, id: Self.profileKey($0)) }, mode: movablePeer == nil ? "profile" : "own", title: title, anchor: anchor))
        }).dispose
    }

    private func queue(_ items: [EngineRawMessage], anchor: String) -> Value {
        messages.removeAll(keepingCapacity: true)
        var rows: [Value] = []
        for original in items {
            let entries = original.media.isEmpty ? expandSharedMusicMessages([original]) : [original]
            for message in entries {
                guard let file = message.media.first as? TelegramMediaFile else { continue }
                let id = LoomMediaImages.key(message.id)
                if messages[id] == nil { messages[id] = (message, EngineMessage.Index(original)) }
                rows.append(track(file, id: id, message: message))
            }
        }
        return queue(rows, mode: "chat", title: "", anchor: anchor)
    }

    private func track(_ file: TelegramMediaFile, id: String, message: EngineRawMessage? = nil) -> Value {
        let (title, artist) = file.musicText
        func int<T: BinaryInteger>(_ value: T?) -> Value { value.map { .int(Int($0)) } ?? .null }
        return ["id": .string(id), "saveId": .string(String(file.fileId.id)), "music": .bool(file.isMusic), "title": .string(title), "artist": .string(artist),
                "timestamp": int(message?.timestamp), "namespace": int(message?.id.namespace), "message": int(message?.id.id), "peer": int(message?.id.peerId.toInt64()),
                "duration": int(file.duration.flatMap { Int(exactly: $0.rounded(.towardZero)) }), "size": int(file.size), "hasArtwork": .bool(message == nil || peerMediaMusicArtworkResource(file) != nil)]
    }

    private func queue(_ tracks: [Value], mode: String, title: String, anchor: String) -> Value {
        ["items": .list(tracks), "mode": .string(mode), "title": .string(title), "anchor": .string(anchor),
         "movable": .bool(movablePeer != nil), "hasEarlier": .bool(earlier != nil), "hasLater": .bool(later != nil)]
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .audioPlaylistScrollToTrack(let top, let id, let rowHeight): scroll(call.origin as? LoomView, to: id, top: top, rowHeight: rowHeight)
        case .audioPlaylistPlay(let id):
            if let row = messages[id], player.account === context.account, APController.current(context) === player {
                player.playFromPlaylist(row.message, original: row.original)
            } else if let file = files[id] { _ = player.playOrPause(profileFileId: file.fileId) }
        case .audioPlaylistSearchArtist(let artist): (player.context.mainShell ?? context.mainShell)?.focusSearch(animated: true, text: artist)
        case .audioPlaylistPage(let direction):
            if chat == nil { if direction == "bottom" { profile?.music.loadMore() } }
            else if let index = direction == "top" ? later : earlier { location.set(index) }
        case .audioPlaylistSetSaved(let id, let add, let fromRow):
            let playing = player.currentSong?.fileReference.flatMap { String($0.media.fileId.id) == id ? $0 : nil }
            guard let reference = fromRow ? reference(id) ?? file(id).map({ .standalone(media: $0) }) : playing else { return }
            if !add { _ = profile?.music.removeMusic(file: reference).start() ?? context.engine.peers.removeSavedMusic(file: reference).start() }
            else { _ = ((profile?.music.addMusic(file: reference) ?? context.engine.peers.addSavedMusic(file: reference)) |> deliverOnMainQueue).start(error: { [window = context.window] _ in LoomAppUI.toast(L.unscoped.unknownError, for: window) }) }
        case .audioPlaylistSendToSelf(let id): if let file = file(id) { _ = Sender.enqueue(media: file, context: context, peerId: context.peerId, replyId: nil, threadId: nil).start() }
        case .audioPlaylistMove(let id, let after):
            guard let profile, let movablePeer, let file = files[id], id != after else { return }
            let target = after.flatMap { files[$0] }
            guard after == nil || target != nil else { return }
            context.sayIfRefused(profile.music.addMusic(file: .savedMusic(peer: movablePeer, media: file), afterFile: target.map { .savedMusic(peer: movablePeer, media: $0) }))
        default: break
        }
    }

    private func scroll(_ view: LoomView?, to id: String, top: Double, rowHeight: Double) {
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            view.updateNow()
            guard !view.reveal(id: id, flash: false), let scroll = view.firstScroll() else { return }
            let geometry = LoomRevealGeometry(viewport: scroll.frame.height, insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom, contentHeight: scroll.contentSize.height, scale: view.window?.backingScaleFactor ?? 2)
            if let target = geometry.centeredOffset(rowY: CGFloat(top), rowHeight: CGFloat(rowHeight)) { view.scroll(scroll, toOffset: target, animated: true) }
        }
    }
}

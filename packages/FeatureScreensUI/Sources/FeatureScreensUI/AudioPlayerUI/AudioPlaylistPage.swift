import ChatHistoryModel
import Colors
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramMediaResources
import TelegramUtils

final class AudioPlaylistPage: LoomAppDataHost, LoomBoundLibrary {
    private struct Request: Equatable { let index: MessageIndex, upper: Bool }
    private let context: any AccountContextProtocol, player: APController
    private let chat: MessageIndex?, profile: (peer: EnginePeer, selected: TelegramMediaFile, music: ProfileSavedMusicContext)?, movablePeer: PeerReference?
    private let location = ValuePromise<Request>(ignoreRepeated: true)
    private var earlier: MessageIndex?, later: MessageIndex?
    private var messages: [String: Message] = [:], files: [String: TelegramMediaFile] = [:]

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let player: APController = arguments.native("player") else { return nil }
        let opened: (EnginePeer, TelegramMediaFile)? = arguments.native("profile")
        (self.context, self.player) = (context, player)
        if player is APChatMusicController, case let .song(message)? = player.currentSong?.entry {
            (chat, profile) = (MessageIndex(message), nil)
        } else if let player = player as? APProfileSavedController, let (peer, file) = opened ?? player.currentSong?.mediaFile.map({ (player.peer, $0) }) {
            (chat, profile) = (nil, (peer, file, player.profileMusicContext))
        } else { return nil }
        movablePeer = profile.flatMap { $0.peer.id == context.peerId ? PeerReference($0.peer._asPeer()) : nil }
    }

    static func profileKey(_ file: TelegramMediaFile) -> String { "\(file.fileId.namespace)_\(file.fileId.id)" }
    static func savedReference(_ song: APSongItem) -> FileMediaReference? {
        switch song.entry {
        case let .song(message): return audioMessageFile(message).map { .message(message: MessageReference(message), media: $0) }
        case let .savedMusic(reference, _): return reference
        case .single: return nil
        }
    }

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

    private func palette(_ peer: Peer) -> Value {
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
            guard let message = self?.messages[String(name.dropFirst("playlist-artwork:".count))], let file = audioMessageFile(message), let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            return .single(LoomMessageImages.file(account: context.account, reference: peerMediaMusicArtworkReference(file, message: message, resource: resource), scale: scale))
        }
        LoomMessageImages.register(images, prefix: "playlist-cover:") { [weak self, player] name, scale in
            guard let song = player.currentSong else { return .single(nil) }
            if case .savedMusic = song.entry { return .single(nil) }
            guard let resource = song.coverResource, name == "playlist-cover:\(resource.id.stringRepresentation)", let reference = Self.savedReference(song) ?? song.coverFileMediaReference else { return .single(nil) }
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
        if let profile { screen.state["palette"] = palette(profile.peer._asPeer()) } else { screen.state["chatQueue"] = true }
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("audioPlaylist") { self } }

    private func file(_ id: String) -> TelegramMediaFile? { files[id] ?? messages[id].flatMap(audioMessageFile) }

    private func reference(_ id: String) -> FileMediaReference? {
        guard let profile, let file = file(id) ?? (Self.profileKey(profile.selected) == id ? profile.selected : nil) else { return nil }
        return PeerReference(profile.peer._asPeer()).map { .savedMusic(peer: $0, media: file) } ?? .standalone(media: file)
    }

    func observe(_: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        if let chat, let player = player as? APChatMusicController {
            let anchor = LoomMediaImages.key(chat.id)
            if !player.messages.isEmpty {
                update(queue(player.messages, anchor: anchor))
                return {}
            }
            let filter = player.messageFilter
            location.set(Request(index: chat, upper: true))
            return (location.get() |> mapToSignal { [context] page in
                let index = MessageHistoryAnchorIndex.message(page.index)
                return chatHistoryViewForLocation(.Navigation(index: index, anchorIndex: index, count: 50, side: page.upper ? .upper : .lower), context: context, chatLocation: .peer(chat.id.peerId),
                                                  fixedCombinedReadStates: nil, tag: .tag(.music), additionalData: [], chatLocationInput: player.chatLocationInput)
            } |> deliverOnMainQueue).start(next: { [weak self] history in
                guard let self else { return }
                guard case let .HistoryView(view, _, _, _) = history else {
                    (earlier, later) = (nil, nil)
                    return update(queue([], anchor: ""))
                }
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

    private func queue(_ items: [Message], anchor: String) -> Value {
        messages.removeAll(keepingCapacity: true)
        return queue(expandSharedMusicMessages(items).compactMap { message in
            guard let file = message.media.first as? TelegramMediaFile else { return nil }
            let id = LoomMediaImages.key(message.id)
            if messages[id] == nil { messages[id] = message }
            return track(file, id: id, message: message)
        }, mode: "chat", title: "", anchor: anchor)
    }

    private func track(_ file: TelegramMediaFile, id: String, message: Message? = nil) -> Value {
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
        case .audioPlaylistPlay(let id): if let file = file(id) { _ = player.playOrPause(profileFileId: file.fileId) }
        case .audioPlaylistSearchArtist(let artist): (player.context.mainShell ?? context.mainShell)?.focusSearch(animated: true, text: artist)
        case .audioPlaylistPage(let direction):
            if chat == nil { if direction == "bottom" { profile?.music.loadMore() } }
            else if let index = direction == "top" ? later : earlier { location.set(Request(index: index, upper: direction == "top")) }
        case .audioPlaylistSetSaved(let id, let add, let fromRow):
            let playing = player.currentSong.flatMap(Self.savedReference).flatMap { String($0.media.fileId.id) == id ? $0 : nil }
            guard let reference = fromRow ? reference(id) ?? file(id).map({ .standalone(media: $0) }) : playing else { return }
            if let music = profile?.music { _ = add ? music.addMusic(file: reference).start() : music.removeMusic(file: reference).start() }
            else { _ = add ? context.engine.peers.addSavedMusic(file: reference).start() : context.engine.peers.removeSavedMusic(file: reference).start() }
        case .audioPlaylistSendToSelf(let id): if let file = file(id) { _ = Sender.enqueue(media: file, context: context, peerId: context.peerId, replyId: nil, threadId: nil).start() }
        case .audioPlaylistMove(let id, let after):
            guard let profile, let movablePeer, let file = files[id], id != after else { return }
            let target = after.flatMap { files[$0] }
            guard after == nil || target != nil else { return }
            _ = profile.music.addMusic(file: .savedMusic(peer: movablePeer, media: file), afterFile: target.map { .savedMusic(peer: movablePeer, media: $0) }).start()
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

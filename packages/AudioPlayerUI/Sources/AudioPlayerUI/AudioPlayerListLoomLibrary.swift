import AudioPlayerCore
import Cocoa
import InAppSettings
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import LottiePlayer
import TelegramMediaImages
import TelegramMediaResources
import TelegramUtils

enum AudioPlayerListLoomLibrary {
    static func make(context: any AccountContextProtocol, player: APController?, source: AudioPlayerListSource, messageFilter: ((Message) -> Bool)?) -> (document: String, state: [String: Value], libraries: LoomLibraries, images: LoomImagePipeline, layers: LoomHostedLayerFactory?) {
        let session = Session(context: context, player: player, source: source)
        let libraries = LoomLibraries([LoomTelegramLibraries.audioPlaylist])
        let playPause: AudioTransportLayer?
        if case .chat = source {
            playPause = AudioTransportLayer(renderSize: NSMakeSize(46, 46))
        } else {
            playPause = nil
        }

        libraries.implementSource("audioPlaylist.tracks") { _, _, update in
            let disposable = session.tracks(messageFilter: messageFilter).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("audioPlaylist.playback") { _, _, update in
            let observer = PlaybackObserver(player: player, playPause: playPause, update: update)
            return { observer.detach() }
        }
        libraries.implementSource("audioPlaylist.savedIds") { _, _, update in
            let disposable = (context.engine.peers.savedMusicIds() |> deliverOnMainQueue).start(next: { ids in
                update(.list((ids ?? []).sorted().map { .string(String($0)) }))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("audioPlaylist.scrollPosition") { args, _, update in
            update(args.first ?? .int(0))
            return {}
        }
        libraries.implementAction("audioPlaylist.scrollToTrack") { args, call in
            guard let view = call.origin as? LoomView, let rowTop = args.first?.asDouble else { return }
            let centerId = args[1].asString
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                view.updateNow()
                guard let scroll = view.firstScroll() else { return }
                if let centerId {
                    if !view.reveal(id: centerId, flash: false) {
                        let geometry = LoomRevealGeometry(viewport: scroll.frame.height, insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom, contentHeight: scroll.contentSize.height, scale: view.window?.backingScaleFactor ?? 2)
                        if let target = geometry.centeredOffset(rowY: CGFloat(rowTop), rowHeight: 50) {
                            view.scroll(scroll, toOffset: target, animated: true)
                        }
                    }
                } else {
                    view.scroll(scroll, toOffset: CGFloat(rowTop), animated: false)
                }
            }
        }
        libraries.implementAction("audioPlaylist.control") { args, call in
            guard let player, let command = args.first?.asString else { return }
            switch command {
            case "previous":
                guard player.prev() else { return }
            case "next":
                guard player.next() else { return }
            case "playPause":
                _ = player.playOrPause()
                return
            case "order":
                player.nextOrderState()
                return
            case "shuffle":
                player.toggleShuffle()
                return
            case "repeat":
                player.nextRepeatState()
                return
            case "track":
                if let id = args[1].asString, let message = session.messages[id], let file = audioMessageFile(message) {
                    _ = player.playOrPause(profileFileId: file.fileId)
                }
                return
            case "volume":
                if let fraction = args[1].asDouble, fraction.isFinite {
                    let volume = Float(min(1, max(0, fraction)))
                    FastSettings.setVolumeRate(volume)
                    player.volume = volume
                }
                return
            default:
                return
            }
            if args[1].isTruthy, let song = player.currentSong {
                switch song.entry {
                case let .song(message):
                    call.send("steppedToTrack", [.string(LoomMediaImages.key(message.id))])
                case let .savedMusic(reference, _):
                    call.send("steppedToTrack", [.string(profileKey(reference.media))])
                case .single:
                    break
                }
            }
        }
        libraries.implementAction("audioPlaylist.seek") { args, _ in
            guard let progress = args.first?.asDouble, progress.isFinite else { return }
            player?.set(trackProgress: Float(min(1, max(0, progress))))
        }
        libraries.implementAction("audioPlaylist.searchArtist") { args, _ in
            guard let player, let artist = args.first?.asString else { return }
            AudioPlayerUIHooks.shared.focusSearch(player.context, artist)
        }
        libraries.implementAction("audioPlaylist.page") { args, _ in
            guard let direction = args.first?.asString else { return }
            session.page(direction)
        }
        libraries.implementAction("audioPlaylist.setSaved") { args, _ in
            session.setSaved(id: args[0].text, add: args[1].isTruthy, fromRow: args[2].isTruthy)
        }
        libraries.implementAction("audioPlaylist.sendToSelf") { args, _ in
            guard let id = args.first?.asString, let message = session.messages[id], let file = audioMessageFile(message) else { return }
            AudioPlayerUIHooks.shared.enqueueMedia(file, context, context.peerId)
        }
        libraries.implementAction("audioPlaylist.move") { args, _ in
            session.move(track: args[0].text, after: args[1].asString)
        }
        let images = LoomImagePipeline()
        LoomMessageImages.register(images, prefix: "playlist-artwork:") { name, scale in
            let id = String(name.dropFirst("playlist-artwork:".count))
            guard let message = session.messages[id], let file = audioMessageFile(message),
                  let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            let reference = peerMediaMusicArtworkReference(file, message: message, resource: resource)
            return .single(LoomMessageImages.file(account: context.account, reference: reference, scale: scale))
        }
        LoomMessageImages.register(images, prefix: "playlist-cover:") { name, scale in
            guard let song = player?.currentSong else { return .single(nil) }
            if case .savedMusic = song.entry { return .single(nil) }
            guard let resource = song.coverResource, name == "playlist-cover:\(resource.id.stringRepresentation)",
                  let reference = song.coverFileMediaReference else { return .single(nil) }
            return .single(LoomMessageImages.file(account: song.account, reference: reference, scale: scale))
        }
        LoomMessageImages.register(images, prefix: "profile-artwork:") { name, scale in
            let id = String(name.dropFirst("profile-artwork:".count))
            guard let reference = session.profileReference(id) else { return .single(nil) }
            let file = reference.media
            let coverReference: FileMediaReference
            if let preview = largestImageRepresentation(file.previewRepresentations) {
                coverReference = reference.withMedia(file.withUpdatedPreviewRepresentations([preview]))
            } else {
                let (title, performer) = file.musicText
                let resource = ExternalMusicAlbumArtResource(title: title, performer: performer, isThumbnail: false)
                let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 512, height: 512), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                coverReference = reference.withMedia(file.withUpdatedPreviewRepresentations([preview]))
            }
            return .single(LoomMessageImages.file(account: context.account, reference: coverReference, scale: scale))
        }
        LoomMessageImages.register(images, prefix: "music-pattern:") { name, scale in
            guard let fileId = Int64(name.dropFirst("music-pattern:".count)) else { return .single(nil) }
            return context.engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { files in
                files[fileId].map { LoomMessageImages.emoji(postbox: context.account.postbox, file: $0, scale: scale) }
            }
        }
        let profile: [String: Value]
        let document: String
        if case let .profile(peer, _, _, _) = source {
            profile = ["palette": profilePalette(peer._asPeer(), context: context)]
            document = "audio.profileplayer"
        } else {
            profile = [:]
            document = "audio.playerlist"
        }
        let layers: LoomHostedLayerFactory? = playPause.map { layer in
            { element in
                element.style.image == AudioPlayerBarMedia.playlistTransport ? layer : nil
            }
        }
        return (document, profile, libraries, images, layers)
    }

    private static func profilePalette(_ peer: Peer, context: any AccountContextProtocol) -> Value {
        let top: NSColor
        let bottom: NSColor
        let pattern: Int64?
        if let status = peer.emojiStatus, case let .starGift(_, _, _, _, patternId, inner, outer, _, _) = status.content {
            top = NSColor(rgb: UInt32(bitPattern: inner))
            bottom = NSColor(rgb: UInt32(bitPattern: outer))
            pattern = patternId
        } else if let colors = peer.profileColor.map({ context.peerNameColors.getProfile($0) })
                    ?? (peer.emojiStatus != nil ? peer.nameColor?.profileColors(context) : nil) {
            top = colors.secondary ?? colors.main
            bottom = colors.main
            pattern = peer.profileBackgroundEmojiId ?? peer.emojiStatus?.fileId
        } else {
            return .null
        }
        return .record([
            "top": .string(String(format: "#%06x", top.rgb)),
            "bottom": .string(String(format: "#%06x", bottom.rgb)),
            "control": .string(String(format: "#%06x", (NSColor.white.blended(withFraction: 0.17, of: top) ?? .white).rgb)),
            "patternId": pattern.map { .string(String($0)) } ?? .null
        ])
    }

    private static func profileKey(_ file: TelegramMediaFile) -> String {
        "\(file.fileId.namespace)_\(file.fileId.id)"
    }

    private static func savedReference(_ song: APSongItem) -> FileMediaReference? {
        switch song.entry {
        case let .song(message):
            return audioMessageFile(message).map { .message(message: MessageReference(message), media: $0) }
        case let .savedMusic(reference, _):
            return reference
        case .single:
            return nil
        }
    }

    private final class Session {
        private struct PageRequest: Equatable {
            let index: MessageIndex
            let side: TableSavingSide
        }

        let context: any AccountContextProtocol
        let player: APController?
        let source: AudioPlayerListSource
        private let location = ValuePromise<PageRequest>(ignoreRepeated: true)
        private let movablePeer: PeerReference?
        private var earlier: MessageIndex?
        private var later: MessageIndex?
        private var request: PageRequest?
        private(set) var messages: [String: Message] = [:]

        init(context: any AccountContextProtocol, player: APController?, source: AudioPlayerListSource) {
            self.context = context
            self.player = player
            self.source = source
            if case let .profile(peer, _, _, _) = source, peer.id == context.peerId {
                movablePeer = PeerReference(peer._asPeer())
            } else {
                movablePeer = nil
            }
        }

        func profileReference(_ id: String) -> FileMediaReference? {
            if let song = player?.currentSong, case let .savedMusic(reference, _) = song.entry, profileKey(reference.media) == id {
                return reference
            }
            guard case let .profile(peer, selected, _, _) = source,
                  let file = messages[id].flatMap(audioMessageFile) ?? (profileKey(selected) == id ? selected : nil) else { return nil }
            return PeerReference(peer).map { .savedMusic(peer: $0, media: file) } ?? .standalone(media: file)
        }

        func tracks(messageFilter: ((Message) -> Bool)?) -> Signal<Value, NoError> {
            switch source {
            case let .chat(peerId, index, messages):
                if !messages.isEmpty {
                    return .single(record(messages, mode: "chat", anchor: LoomMediaImages.key(index.id)))
                }
                let chatLocationInput = (player as? APChatController)?.chatLocationInput
                let context = self.context
                let initialAnchor = LoomMediaImages.key(index.id)
                requestPage(index, side: .upper)
                return location.get()
                |> mapToSignal { page in
                    AudioPlayerUIHooks.shared.musicHistoryView(context, peerId, page.index, 50, page.side, chatLocationInput)
                }
                |> deliverOnMainQueue
                |> map { [weak self] update in
                    guard let self else { return .null }
                    switch update {
                    case .loading:
                        self.earlier = nil
                        self.later = nil
                        return self.record([], mode: "chat", anchor: "")
                    case let .history(earlierId, laterId, rawMessages):
                        self.earlier = earlierId
                        self.later = laterId
                        let messages = rawMessages.filter { messageFilter?($0) ?? true }
                        return self.record(messages, mode: "chat", anchor: initialAnchor)
                    }
                }
            case let .profile(peer, selected, _, music):
                let mode = peer.id == context.peerId ? "own" : "profile"
                let title = peer._asPeer().compactDisplayTitle
                let anchor = profileKey(selected)
                return music.state |> deliverOnMainQueue |> map { [weak self] state in
                    guard let self else { return .null }
                    let files = state.files.isEmpty && state.count == nil ? [selected] : state.files
                    let messages = files.enumerated().map { index, file in
                        let id = Self.profileMessageId(peer: peer.id, file: file)
                        return Message(stableId: UInt32(bitPattern: id.id), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: Int32(index), flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [file], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                    }
                    return self.record(messages, mode: mode, title: title, anchor: anchor, profile: true)
                }
            }
        }

        private static func profileMessageId(peer: PeerId, file: TelegramMediaFile) -> MessageId {
            MessageId(peerId: peer, namespace: 0, id: mapInt64ToInt32(file.fileId.id))
        }

        private func record(_ items: [Message], mode: String, title: String = "", anchor: String, profile: Bool = false) -> Value {
            messages.removeAll(keepingCapacity: true)
            var tracks: [Value] = []
            let expanded = profile ? items : expandSharedMusicMessages(items)
                .sorted { MessageIndex($0) < MessageIndex($1) }
            for message in expanded {
                guard let file = message.media.first as? TelegramMediaFile, file.isMusic else { continue }
                let id = profile ? profileKey(file) : LoomMediaImages.key(message.id)
                guard messages[id] == nil else { continue }
                messages[id] = message
                let (title, artist) = file.musicText
                let length = file.duration.flatMap { Int(exactly: $0.rounded(.towardZero)) }.map { timerText($0) } ?? ""
                let subtitle: String
                if artist.isEmpty {
                    subtitle = file.size.map { String.prettySized(with: $0) } ?? ""
                } else {
                    subtitle = length.isEmpty ? artist : length + " • " + artist
                }
                tracks.append(.record([
                    "id": .string(id),
                    "saveId": .string(String(file.fileId.id)),
                    "title": .string(title),
                    "artist": .string(artist),
                    "subtitle": .string(subtitle),
                    "length": .string(length),
                    "artwork": .string(profile ? "profile-artwork:\(id)" : (peerMediaMusicArtworkResource(file) == nil ? "" : "playlist-artwork:\(id)"))
                ]))
            }
            return .record([
                "items": .list(tracks),
                "mode": .string(mode),
                "title": .string(title),
                "anchor": .string(anchor),
                "movable": .bool(movablePeer != nil),
                "hasEarlier": .bool(earlier != nil),
                "hasLater": .bool(later != nil)
            ])
        }

        func page(_ direction: String) {
            switch (source, direction) {
            case (.chat, "top"):
                if let later { requestPage(later, side: .upper) }
            case (.chat, "bottom"):
                if let earlier { requestPage(earlier, side: .lower) }
            case let (.profile(_, _, _, context), "bottom"):
                context.loadMore()
            default:
                break
            }
        }

        private func requestPage(_ index: MessageIndex, side: TableSavingSide) {
            let next = PageRequest(index: index, side: side)
            guard request != next else { return }
            request = next
            location.set(next)
        }

        func setSaved(id: String, add: Bool, fromRow: Bool) {
            let reference: FileMediaReference?
            if fromRow {
                reference = profileReference(id) ?? messages[id].flatMap(audioMessageFile).map { .standalone(media: $0) }
            } else if let song = player?.currentSong, let current = savedReference(song), String(current.media.fileId.id) == id {
                reference = current
            } else {
                reference = nil
            }
            guard let reference else { return }
            if case let .profile(_, _, _, music) = source {
                if add {
                    _ = music.addMusic(file: reference).start()
                } else {
                    _ = music.removeMusic(file: reference).start()
                }
            } else if add {
                _ = context.engine.peers.addSavedMusic(file: reference).start()
            } else {
                _ = context.engine.peers.removeSavedMusic(file: reference).start()
            }
        }

        func move(track: String, after: String?) {
            guard case let .profile(_, _, _, music) = source, let movablePeer,
                  let file = messages[track].flatMap(audioMessageFile), track != after else { return }
            let afterFile: FileMediaReference?
            if let after {
                guard let file = messages[after].flatMap(audioMessageFile) else { return }
                afterFile = .savedMusic(peer: movablePeer, media: file)
            } else {
                afterFile = nil
            }
            _ = music.addMusic(file: .savedMusic(peer: movablePeer, media: file), afterFile: afterFile).start()
        }
    }

    private final class PlaybackObserver: NSObject, APDelegate {
        private weak var player: APController?
        private let playPause: AudioTransportLayer?
        private let update: (Value) -> Void
        private let buffering = MetaDisposable()
        private var ranges: [Value] = []
        private var completed = false

        init(player: APController?, playPause: AudioTransportLayer?, update: @escaping (Value) -> Void) {
            self.player = player
            self.playPause = playPause
            self.update = update
            super.init()
            player?.add(listener: self)
            if let player, player.currentSong != nil {
                playPause?.setStatus(player.state.status, animated: false)
            }
            publish()
            if let player {
                buffering.set((player.bufferingStatus |> deliverOnMainQueue).start(next: { [weak self] status in
                    guard let self, !self.completed else { return }
                    self.ranges = status.map { audioPlayerBufferingValues($0.0, size: $0.1) } ?? []
                    self.publish()
                }))
            }
        }

        func detach() {
            player?.remove(listener: self)
            player = nil
            buffering.dispose()
        }

        private func publish() {
            guard !completed, let player, let song = player.currentSong else {
                update(.null)
                return
            }
            let trackId: String
            let profileCover: Bool
            switch song.entry {
            case let .song(message):
                trackId = LoomMediaImages.key(message.id)
                profileCover = false
            case let .savedMusic(reference, _):
                trackId = profileKey(reference.media)
                profileCover = true
            case .single:
                trackId = ""
                profileCover = false
            }
            let cover = profileCover ? trackId : song.coverResource?.id.stringRepresentation
            let status = song.status
            let snapshot = AudioPlaybackSnapshot(
                state: song.state,
                songDuration: song.duration,
                controllerPlaying: player.state.status == .playing,
                timing: AudioPlaybackTiming(generationTimestamp: status.generationTimestamp, timestamp: status.timestamp, baseRate: status.baseRate, seekId: status.seekId)
            )
            let order: String
            switch player.state.orderState {
            case .normal: order = "normal"
            case .reversed: order = "reversed"
            case .random: order = "random"
            }
            let iteration: String
            switch player.state.repeatState {
            case .none: iteration = "none"
            case .one: iteration = "one"
            case .circle: iteration = "circle"
            }
            update(.record([
                "trackId": .string(trackId),
                "stopped": .bool(song.state == .stoped),
                "playing": .bool(snapshot.playing),
                "canPause": .bool(playPause?.showsPause ?? (player.state.status == .playing)),
                "title": .string(song.songName),
                "artist": .string(song.performerName),
                "cover": cover.map(Value.string) ?? .null,
                "profileCover": .bool(profileCover),
                "saveId": savedReference(song).map { .string(String($0.media.fileId.id)) } ?? .null,
                "progress": .double(snapshot.progress),
                "clock": snapshot.clock?.value ?? .null,
                "volume": .double(Double(player.volume)),
                "ranges": .list(ranges),
                "played": snapshot.played.map(Value.int) ?? .null,
                "remaining": snapshot.remaining.map(Value.int) ?? .null,
                "previous": .bool(player.prevEnabled),
                "next": .bool(player.nextEnabled),
                "order": .string(order),
                "repeat": .string(iteration)
            ]))
        }

        private func changed(_ song: APSongItem, for controller: APController, animated: Bool) {
            guard player === controller, controller.currentSong === song else { return }
            if !completed { playPause?.setStatus(controller.state.status, animated: animated) }
            publish()
        }

        func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller, animated: animated) }
        func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller, animated: animated) }
        func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller, animated: animated) }
        func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller, animated: animated) }
        func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) { changed(song, for: controller, animated: animated) }

        func audioDidCompleteQueue(for controller: APController, animated: Bool) {
            guard player === controller else { return }
            completed = true
            ranges = []
            publish()
        }
    }
}

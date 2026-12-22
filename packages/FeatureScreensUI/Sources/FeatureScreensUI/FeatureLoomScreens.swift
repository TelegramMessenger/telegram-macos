import Foundation; import ChatHistoryModel
import InAppSettings
import InputDataUI
import LoomCore
import LoomAppKit; import Colors
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramTheme
import TelegramUtils
import ThemeSettings
public enum FeatureLoomScreens {
    public static var peerPickerConfigure: ((String, LoomUIEnvironment, LoomScreenArguments) -> LoomScreenConfiguration?)?
    public typealias AudioPlaylistScopeInfo = (
        chat: (peerId: PeerId, index: MessageIndex, messages: [Message], filter: ((Message) -> Bool)?)?,
        profile: (peer: EnginePeer, selected: TelegramMediaFile, music: ProfileSavedMusicContext)?,
        setLookup: (@escaping (String) -> Message?, @escaping (String) -> FileMediaReference?) -> Void
    )

    public static func audioPlaylistHost(_ context: any AccountContextProtocol) -> (
        scope: (LoomCall) -> AudioPlaylistScopeInfo?,
        musicHistory: (LoomCall, PeerId, MessageIndex, Int, Bool) -> Signal<(loading: Bool, earlier: MessageIndex?, later: MessageIndex?, messages: [Message]), NoError>,
        expandMessages: ([Message]) -> [Message],
        audioFile: (Message) -> TelegramMediaFile?,
        musicText: (TelegramMediaFile) -> (title: String, artist: String),
        hasArtwork: (TelegramMediaFile) -> Bool,
        observePlayback: (LoomCall, @escaping (Value) -> Void) -> () -> Void,
        scrollToTrack: (LoomCall, Double, String, Double) -> Void,
        control: (LoomCall, String, Value, TelegramMediaFile?) -> Void,
        seek: (LoomCall, Double) -> Void,
        searchArtist: (LoomCall, String) -> Void,
        sendToSelf: (TelegramMediaFile) -> Void,
        currentSavedReference: (LoomCall, String) -> FileMediaReference?
    ) {
        let scope: (LoomCall) -> AudioPlaylistScope? = { $0.ownerScreen?.hostObject("audioPlaylist") }
        return (
            scope: { call in
                guard let s = scope(call) else { return nil }
                let setLookup: (@escaping (String) -> Message?, @escaping (String) -> FileMediaReference?) -> Void = { [weak s] m, p in
                    s?.messageLookup = m; s?.profileReferenceLookup = p
                }
                switch s.source {
                case let .chat(peerId, index, messages): return ((peerId, index, messages, s.messageFilter), nil, setLookup)
                case let .profile(peer, selected, _, music): return (nil, (peer, selected, music), setLookup)
                }
            },
            musicHistory: { call, peerId, index, limit, upper in
                let anchor = MessageHistoryAnchorIndex.message(index)
                let location = ChatHistoryLocation.Navigation(index: anchor, anchorIndex: anchor, count: limit, side: upper ? .upper : .lower)
                let input = (scope(call)?.player as? APChatController)?.chatLocationInput
                return chatHistoryViewForLocation(location, context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(.music), additionalData: [], chatLocationInput: input) |> map {
                    switch $0 {
                    case .Loading: return (true, nil, nil, [])
                    case let .HistoryView(view, _, _, _): return (false, view.earlierId, view.laterId, view.entries.map(\.message))
                    }
                }
            },
            expandMessages: expandSharedMusicMessages,
            audioFile: audioMessageFile,
            musicText: { $0.musicText },
            hasArtwork: { peerMediaMusicArtworkResource($0) != nil },
            observePlayback: { call, update in
                let observer = AudioPlaylistPlaybackObserver(player: scope(call)?.player, update: update)
                return { observer.detach() }
            },
            scrollToTrack: { call, rowTop, centerId, rowHeight in
                guard let view = call.origin as? LoomView else { return }
                DispatchQueue.main.async { [weak view] in
                    guard let view else { return }
                    view.updateNow()
                    guard !view.reveal(id: centerId, flash: false), let scroll = view.firstScroll() else { return }
                    let geometry = LoomRevealGeometry(viewport: scroll.frame.height, insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom, contentHeight: scroll.contentSize.height, scale: view.window?.backingScaleFactor ?? 2)
                    if let target = geometry.centeredOffset(rowY: CGFloat(rowTop), rowHeight: CGFloat(rowHeight)) { view.scroll(scroll, toOffset: target, animated: true) }
                }
            },
            control: { call, command, arg, file in
                guard let player = scope(call)?.player else { return }
                switch command {
                case "previous": guard player.prev() else { return }
                case "next": guard player.next() else { return }
                case "playPause": _ = player.playOrPause(); return
                case "order": return player.nextOrderState()
                case "shuffle": return player.toggleShuffle()
                case "repeat": return player.nextRepeatState()
                case "track": if let file { _ = player.playOrPause(profileFileId: file.fileId) }; return
                case "volume":
                    if let fraction = arg.asDouble, fraction.isFinite {
                        let v = Float(min(1, max(0, fraction)))
                        FastSettings.setVolumeRate(v); player.volume = v
                    }
                    return
                default: return
                }
                if arg.isTruthy, let song = player.currentSong {
                    switch song.entry {
                    case let .song(message): call.send("steppedToTrack", [.string(LoomMediaImages.key(message.id))])
                    case let .savedMusic(reference, _): call.send("steppedToTrack", [.string(AudioPlaylistScope.profileKey(reference.media))])
                    case .single: break
                    }
                }
            },
            seek: { call, progress in scope(call)?.player?.set(trackProgress: Float(min(1, max(0, progress)))) },
            searchArtist: { call, artist in if let player = scope(call)?.player { AudioPlayerUIHooks.shared.focusSearch(player.context, artist) } },
            sendToSelf: { _ = Sender.enqueue(media: $0, context: context, peerId: context.peerId, replyId: nil, threadId: nil).start() },
            currentSavedReference: { call, id in
                guard let song = scope(call)?.player?.currentSong, let ref = AudioPlaylistScope.savedReference(song), String(ref.media.fileId.id) == id else { return nil }
                return ref
            }
        )
    }
    public static func register() {
        LoomScreenRegistry.registerScreen("share.modal", bundle: .module, requiresAccount: true, make: sharePicker)
        LoomScreenRegistry.registerScreen("translate.modal", bundle: .module, requiresAccount: true, make: translation)
        LoomScreenRegistry.registerScreen("ai.style.edit", bundle: .module, requiresAccount: true, make: styleEditor)
        LoomScreenRegistry.registerScreen("about.feature", bundle: .module, requiresAccount: true, make: aboutFeature)
        LoomScreenRegistry.register("audio.rate.menu", bundle: .module)
        LoomScreenRegistry.register("media.volume", bundle: .module)
        LoomScreenRegistry.registerScreen("channel.wallpapers", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let id = args.native("peerId", as: PeerId.self), let level = args.native("level", as: Int32.self),
                  let selected = args.native("selected", as: (Bool, TelegramWallpaper?).self), let callback = args.native("callback", as: ((TelegramWallpaper?) -> Void).self) else { return nil }
            let host = ChannelWallpapersHost(context: context, peerId: id, boostLevel: level, selected: selected)
            return LoomScreenConfiguration(images: host, onResult: { if let id = $0.asString { callback(host.wallpaper(id)) } }, configure: { _ = ($0 as? LoomScreenController)?.hostObject("channelWallpapers") { host } })
        }
        LoomScreenRegistry.registerScreen("wallpaper.picker", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context else { return nil }
            let host = WallpaperPickerHost(context: context, selected: args.native("selected") ?? theme.wallpaper.wallpaper, source: args.native("source") ?? .none, onComplete: args.native("complete"))
            return LoomScreenConfiguration(images: host.images, meta: ["analytics": host.analytics], configure: { _ = ($0 as? LoomScreenController)?.hostObject("wallpaperPicker") { host } })
        }
        LoomScreenRegistry.registerScreen("wallpaper.preview", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let wallpaper = args.native("wallpaper", as: Wallpaper.self), let source = args.native("source", as: WallpaperSource.self),
                  let document = try? LoomScreenSource.bundled(id: "wallpaper.preview", bundle: .module).bundledDocument() else { return nil }
            let runtime = LoomRuntime(document: document, trust: .app)
            var image = CGSize.zero
            if source.keepsImageAspect, case let .image(reps, _) = wallpaper { image = largestImageRepresentation(reps)?.dimensions.size ?? .zero }
            let frame = context.window.frame
            let inputs = [context.bindings.rootNavigation().frame.width, frame.width, frame.height, WallpaperDimensions.width, WallpaperDimensions.height, image.width, image.height]
            guard runtime.handle("measureModal", inputs.map { .double(Double($0)) }), let size = runtime.pointSize(of: "modalSize") else { return nil }
            let host = WallpaperPreviewHost(context: context, wallpaper: wallpaper, source: source, modalSize: size, onComplete: args.native("complete"))
            return LoomScreenConfiguration(media: host.media, mediaMeasure: host.mediaMeasure, images: host, meta: ["width": .double(Double(size.width)), "height": .double(Double(size.height))], configure: { _ = ($0 as? LoomScreenController)?.hostObject("wallpaperPreview") { host } })
        }
        LoomScreenRegistry.registerScreen("audio.profileplayer", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let source = args.native("source", as: AudioPlayerListSource.self) else { return nil }
            let player: APController? = args.native("player")
            let scope = AudioPlaylistScope(player: player, source: source, messageFilter: args.native("messageFilter"))
            let images = LoomImagePipeline()
            LoomMessageImages.register(images, prefix: "playlist-artwork:") { name, scale in
                let id = String(name.dropFirst("playlist-artwork:".count))
                guard let message = scope.messageLookup(id), let file = audioMessageFile(message), let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
                return .single(LoomMessageImages.file(account: context.account, reference: peerMediaMusicArtworkReference(file, message: message, resource: resource), scale: scale))
            }
            LoomMessageImages.register(images, prefix: "playlist-cover:") { name, scale in
                guard let song = player?.currentSong else { return .single(nil) }
                if case .savedMusic = song.entry { return .single(nil) }
                guard let resource = song.coverResource, name == "playlist-cover:\(resource.id.stringRepresentation)",
                      let ref = AudioPlaylistScope.savedReference(song) ?? song.coverFileMediaReference else { return .single(nil) }
                return .single(LoomMessageImages.file(account: song.account, reference: AudioPlaylistScope.artworkReference(ref), scale: scale))
            }
            LoomMessageImages.register(images, prefix: "profile-artwork:") { name, scale in
                let id = String(name.dropFirst("profile-artwork:".count))
                let ref: FileMediaReference?
                if let song = player?.currentSong, case let .savedMusic(r, _) = song.entry, AudioPlaylistScope.profileKey(r.media) == id { ref = r }
                else { ref = scope.profileReferenceLookup(id) }
                return .single(ref.map { LoomMessageImages.file(account: context.account, reference: AudioPlaylistScope.artworkReference($0), scale: scale) })
            }
            LoomMessageImages.register(images, prefix: "music-pattern:") { name, scale in
                guard let fileId = Int64(name.dropFirst("music-pattern:".count)) else { return .single(nil) }
                return context.engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { files in
                    files[fileId].map { LoomMessageImages.emoji(postbox: context.account.postbox, file: $0, scale: scale) }
                }
            }
            let state: [String: Value] = switch source {
            case let .profile(peer, _, _, _): ["palette": AudioPlaylistScope.profilePalette(peer._asPeer(), context: context)]
            case .chat: ["chatQueue": true]
            }
            let anchored = args.state["inlinePanel"] == .bool(true)
            let compact = LoomSkinHost.token("compactPlayer", screen: "audio.profileplayer") == 1
            let meta: [String: Value] = compact ? ["presentation": anchored ? "popover" : "modal", "width": 344, "height": 290] : [:]
            return LoomScreenConfiguration(state: state, images: images, meta: meta, configure: {
                _ = (($0 as? LoomScreenController) ?? ($0 as? LoomScreenModal)?.screen)?.hostObject("audioPlaylist") { scope }
            })
        }
        LoomScreenRegistry.register("calendar.monthYear", bundle: .module)
        for id in ["app.peer_picker", "create.group.members"] { LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { FeatureLoomScreens.peerPickerConfigure?(id, $0, $1) } }
        LoomScreenRegistry.registerScreen("calendar.modal", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context, let current = args.native("current", as: Date.self), let select = args.native("select", as: ((Date) -> Void).self) else { return nil }
            let peerId = args.native("peerId", as: PeerId.self)
            let state: [String: Value] = ["peerId": peerId.map { .string(String($0.toInt64())) } ?? "", "initialDate": .int(Int(current.timeIntervalSince1970)), "now": .int(Int(Date().timeIntervalSince1970)), "backingScale": .double(Double(context.window.backingScaleFactor)), "canSelectInitially": .bool(peerId?.namespace == Namespaces.Peer.CloudUser)]
            return LoomScreenConfiguration(state: state, onResult: { if let sec = $0.asInt { select(Date(timeIntervalSince1970: TimeInterval(sec))) } })
        }
    }

    public static func wallpapersHost(_ context: any AccountContextProtocol) -> (
        channelInit: (LoomCall) -> (peerId: PeerId, selected: (Bool, TelegramWallpaper?))?,
        channelObserve: (LoomCall, Signal<TelegramWallpaper?, NoError>, @escaping (Value) -> Void) -> () -> Void,
        channelImport: (LoomCall, String, String) -> Void,
        channelCancelImport: (LoomCall) -> Void,
        pickerInit: (LoomCall) -> (selected: Wallpaper, chatPeerId: PeerId?)?,
        pickerAppearance: () -> Signal<(isDark: Bool, accentRgb: UInt32, basicAccentRgb: UInt32, lighterAccentRgb: UInt32, phase: Int), NoError>,
        pickerUpdateThumbs: (LoomCall, [String: Wallpaper]) -> Void,
        pickerPreview: (LoomCall, Wallpaper, TelegramWallpaper?) -> Void,
        pickerImport: (LoomCall, String) -> Void,
        pickerCancelImport: (LoomCall) -> Void,
        previewInit: (LoomCall) -> (wallpaper: Wallpaper, isChat: Bool, chatPeerId: PeerId?, chatPeerName: String?, chatPeerIsUser: Bool, messageId: MessageId?, isCustom: Bool, isLink: Bool, cloudToInstall: (Wallpaper) -> TelegramWallpaper?, onComplete: (TelegramWallpaper?) -> Void)?,
        previewAppearance: () -> Signal<(isDark: Bool, revision: Int), NoError>,
        previewStartMedia: (LoomCall, Wallpaper, Bool, Bool, @escaping (Bool) -> Void) -> MediaResource?,
        previewSetPatterns: (LoomCall, [Wallpaper], [String: Wallpaper], [UInt32]) -> Void,
        previewTints: (LoomCall, Wallpaper) -> (tint: String, tintAlpha: Double, selected: String, selectedAlpha: Double, forBoth: String, forBothAlpha: Double),
        cloudWallpaper: (Wallpaper) -> TelegramWallpaper?,
        previewCropAndCache: (LoomCall, Wallpaper) -> Signal<Wallpaper, NoError>,
        isPremium: () -> Bool
    ) {
        let ch: (LoomCall) -> ChannelWallpapersHost? = { $0.ownerScreen?.hostObject("channelWallpapers") }
        let pk: (LoomCall) -> WallpaperPickerHost? = { $0.ownerScreen?.hostObject("wallpaperPicker") }
        let pv: (LoomCall) -> WallpaperPreviewHost? = { $0.ownerScreen?.hostObject("wallpaperPreview") }
        return (
            channelInit: { ch($0).map { ($0.peerId, $0.selected) } },
            channelObserve: { ch($0)?.observe(installed: $1, call: $0, update: $2) ?? {} },
            channelImport: { ch($0)?.importFile(selected: $1, event: $2, call: $0) },
            channelCancelImport: { ch($0)?.cancelImport() },
            pickerInit: { pk($0).map { ($0.selected, $0.chatPeerId) } },
            pickerAppearance: {
                appearanceSignal |> map { app in
                    let c = app.presentation.colors, loomTheme = (context as? LoomUIContextProviding)?.loomUI.context.theme
                    let phase = loomTheme?.wallpaperProvider?().phase ?? loomTheme?.wallpaperPhase ?? 0
                    return (c.isDark, c.accent.argb, c.basicAccent.argb, c.basicAccent.lighter(amount: 0.25).argb, phase)
                }
            },
            pickerUpdateThumbs: { pk($0)?.updateThumbs($1) },
            pickerPreview: { pk($0)?.showPreview($1, cloud: $2) },
            pickerImport: { pk($0)?.importFile($1, $0) },
            pickerCancelImport: { pk($0)?.cancelImport() },
            previewInit: { call in
                guard let h = pv(call) else { return nil }
                let chatPeer: Peer? = if case let .chat(peer, _) = h.source { peer } else { nil }
                let msgId: MessageId? = if case let .message(id, _) = h.source { id } else { nil }
                let isCustom: Bool = if case .custom = h.source { true } else { false }
                let isLink: Bool = if case .link = h.source { true } else { false }
                return (h.initialWallpaper, chatPeer != nil, chatPeer?.id ?? msgId?.peerId, chatPeer?.compactDisplayTitle, chatPeer?.isUser == true, msgId, isCustom, isLink, { h.source.cloudWallpaperToInstall($0) }, { h.onComplete?($0) })
            },
            previewAppearance: { var rev = 0; return appearanceSignal |> map { rev += 1; return ($0.presentation.colors.isDark, rev) } },
            previewStartMedia: { pv($0)?.startMedia(for: $1, synchronous: $2, force: $3, onImage: $4) },
            previewSetPatterns: { pv($0)?.setPatterns($2, colors: $3) },
            previewTints: { pv($0)?.serviceTints($1) ?? ("", 0, "", 0, "", 0) },
            cloudWallpaper: { $0.cloudWallpaper },
            previewCropAndCache: { pv($0)?.cropAndCache($1) ?? .single($1) },
            isPremium: { context.isPremium }
        )
    }
}

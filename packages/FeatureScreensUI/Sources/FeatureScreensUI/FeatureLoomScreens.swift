import Foundation; import ChatHistoryModel
import InputDataUI
import LoomCore
import Colors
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
final class CalendarClock: LoomBoundLibrary {
    private let backingScale: CGFloat
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        backingScale = context.window.backingScaleFactor
    }
    func bind(_ screen: inout LoomScreenConfiguration) {
        let now = Value.int(Int(Date().timeIntervalSince1970))
        screen.state.merge(["initialDate": now, "now": now, "backingScale": .double(Double(backingScale))]) { opened, _ in opened }
    }
}
extension AudioPlaylistScope: LoomBoundLibrary {
    func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = audioPlayerLibraries { [player] in player }
        screen.libraries = libraries
        libraries.bind.audioPlayer.playback { [context, player] emit in AudioPlaybackObserver(player, peerId: context.peerId, update: { emit($0) }, completed: { _ in emit(.null) }).detach }
        let images = LoomImagePipeline()
        LoomMessageImages.register(images, prefix: "playlist-artwork:") { [weak self, context] name, scale in
            let id = String(name.dropFirst("playlist-artwork:".count))
            guard let message = self?.messageLookup(id), let file = audioMessageFile(message), let resource = peerMediaMusicArtworkResource(file) else { return .single(nil) }
            return .single(LoomMessageImages.file(account: context.account, reference: peerMediaMusicArtworkReference(file, message: message, resource: resource), scale: scale))
        }
        LoomMessageImages.register(images, prefix: "playlist-cover:") { [player] name, scale in
            guard let song = player.currentSong else { return .single(nil) }
            if case .savedMusic = song.entry { return .single(nil) }
            guard let resource = song.coverResource, name == "playlist-cover:\(resource.id.stringRepresentation)",
                  let ref = AudioPlaylistScope.savedReference(song) ?? song.coverFileMediaReference else { return .single(nil) }
            return .single(LoomMessageImages.file(account: song.account, reference: AudioPlaylistScope.artworkReference(ref), scale: scale))
        }
        LoomMessageImages.register(images, prefix: "profile-artwork:") { [weak self, context, player] name, scale in
            let id = String(name.dropFirst("profile-artwork:".count))
            let ref: FileMediaReference?
            if let song = player.currentSong, case let .savedMusic(r, _) = song.entry, AudioPlaylistScope.profileKey(r.media) == id { ref = r }
            else { ref = self?.profileReferenceLookup(id) }
            return .single(ref.map { LoomMessageImages.file(account: context.account, reference: AudioPlaylistScope.artworkReference($0), scale: scale) })
        }
        LoomMessageImages.register(images, prefix: "music-pattern:") { [context] name, scale in
            guard let fileId = Int64(name.dropFirst("music-pattern:".count)) else { return .single(nil) }
            return context.engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { files in
                files[fileId].map { LoomMessageImages.emoji(postbox: context.account.postbox, file: $0, scale: scale) }
            }
        }
        screen.images = images
        if let profile { screen.state["palette"] = Self.profilePalette(profile.peer._asPeer(), context: context) } else { screen.state["chatQueue"] = true }
    }
}
public enum FeatureLoomScreens {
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
        scrollToTrack: (LoomCall, Double, String, Double) -> Void,
        play: (LoomCall, TelegramMediaFile) -> Void,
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
                return (s.chat, s.profile, setLookup)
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
            play: { call, file in _ = scope(call)?.player.playOrPause(profileFileId: file.fileId) },
            searchArtist: { call, artist in if let player = scope(call)?.player { AudioPlayerUIHooks.shared.focusSearch(player.context, artist) } },
            sendToSelf: { _ = Sender.enqueue(media: $0, context: context, peerId: context.peerId, replyId: nil, threadId: nil).start() },
            currentSavedReference: { call, id in
                guard let song = scope(call)?.player.currentSong, let ref = AudioPlaylistScope.savedReference(song), String(ref.media.fileId.id) == id else { return nil }
                return ref
            }
        )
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

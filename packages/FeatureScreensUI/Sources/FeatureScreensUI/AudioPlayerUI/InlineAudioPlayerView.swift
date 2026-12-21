import Cocoa
import LoomAppKit; import Colors; import FoundationUtils
import Postbox
import SwiftSignalKit
import RangeSet
import TelegramMediaImages
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramMedia
import InputDataUI
import LoomCore
import LoomUI

func isMusicPlaybackControllerType(_ type: APController.Type) -> Bool { type is APChatMusicController.Type || type is APProfileSavedController.Type }

private func effectivePlayingRate(for controller: APController) -> Double {
    isMusicPlaybackControllerType(type(of: controller)) ? FastSettings.playingMusicRate : FastSettings.playingRate
}
private func setPlayingRate(_ rate: Double, for controller: APController) {
    if isMusicPlaybackControllerType(type(of: controller)) { FastSettings.setPlayingMusicRate(rate) } else { FastSettings.setPlayingRate(rate) }
    controller.baseRate = effectivePlayingRate(for: controller)
}

public final class InlineAudioPlayerView: NSObject, APDelegate {
    private static let hoverInset: CGFloat = 6
    public struct ContextObject {
        public let controller: APController, context: any AccountContextProtocol
        public let attachVisible: ((APController) -> Void)?
        public init(controller: APController, context: any AccountContextProtocol, attachVisible: ((APController) -> Void)? = nil) {
            (self.controller, self.context, self.attachVisible) = (controller, context, attachVisible)
        }
    }

    private weak var navigation: LoomNavigationHost?
    private let readiness = MetaDisposable()
    public private(set) var contextValue: ContextObject?
    private let barHeight: CGFloat = LoomSkinHost.token("compactPlayer", screen: "audio.playerbar") == 1 ? 36 : 52
    public var controller: APController? { contextValue?.controller }
    public var context: (any AccountContextProtocol)? { contextValue?.context }
    private let transport = AudioTransportLayer(renderSize: NSMakeSize(34, 34))
    private var panelControl = ""
    private var controlPopover: LoomPopoverHandle?, playlistPopover: LoomPopoverHandle?
    private var isExpanded = false, expansionProgress: CGFloat = 0
    private var expansionAnimator: LoomTween?, windowDidResignKeyObserver: NSObjectProtocol?
    private weak var immovableWindow: NSWindow?
    private var themeObservation: (() -> Void)?, message: Message?
    private var bufferingStatusDisposable: MetaDisposable = MetaDisposable()
    private weak var observedController: APController?
    private var loom: LoomEmbeddedScreen?
    private var loomImages = LoomPickedImages()
    private var chromeSong: ObjectIdentifier?, chromeState: APController.State?
    private var chromeAvailability: (Bool, Bool, Bool)?, iconKey: (Double, Bool, UInt32, UInt32)?
    private var rateImage = "", previousImage = "", rateSize = CGSize.zero
    private var loomGeometry: NSSize?
    var loomView: LoomView { loom!.view }
    private var loomShowsPause: Bool?
    private var playbackFilter = AudioPlayerBarPlaybackFilter()
    private var lastRanges: [Value]?
    public static func show(_ object: ContextObject, in navigation: LoomNavigationHost) {
        let player = navigation.headerOwners[.audio] as? InlineAudioPlayerView ?? InlineAudioPlayerView()
        player.navigation = navigation
        navigation.headerOwners[.audio] = player
        guard player.update(with: object), !navigation.hasHeader(.audio) else { return }
        player.readiness.set((object.controller.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak player, weak navigation] _ in
            guard let player, let navigation, navigation.headerOwners[.audio] === player else { return }
            navigation.showHeader(.audio, view: player.loomView, height: player.barHeight)
        }))
    }
    private func showControl(_ control: String, hover: Bool = false) {
        guard let context, let controller, control != "order" || controller.canMakeRepeat, let view = loom?.view, view.element(id: control) != nil,
              panelControl != control || controlPopover?.isActive != true else { return }
        let volume = control == "volume", compact = barHeight == 36
        let data: Value = .record(LoomRecord(control == "order" ? ["order": .string(controller.state.orderState.rawValue)] : ["rate": .double(effectivePlayingRate(for: controller))]))
        let apply: (Value) -> Void = { [weak self, weak controller] value in
            guard let self, let controller, self.controller === controller else { return }
            if let mode = value.asString.flatMap(APController.State.OrderState.init(rawValue:)), controller.canMakeRepeat { return controller.setOrder(mode) }
            guard let rate = value.asString == "reset" ? 1.0 : value.asDouble, rate.isFinite else { return }
            if volume { return self.setVolume(rate, fromPanel: true) }
            setPlayingRate(rate, for: controller)
        }
        if !hover {
            guard let event = view.menuEvent ?? Platform.current.input.nativeEvent else { return }
            LoomMenuHost.show("audio.rate.menu", bundle: .module, data: data, event: event, for: view, account: context) { _, args in if let value = args.first { apply(value) } }
            return
        }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let panel = LoomScreens.controller(volume ? "media.volume" : "audio.rate.menu", environment: environment, account: context,
                state: volume ? ["volume": .double(Double(FastSettings.volumeRate))] : [:]) as? LoomScreenController else { return }
        if !volume { panel.loadViewIfNeeded(.zero); _ = panel.handle("panel", [data]) }
        panel.onResult = apply
        controlPopover?.close()
        panelControl = control
        let inset = volume ? NSMakePoint(-5, compact ? -1 : -50) : NSMakePoint(21 - panel.frame.width, -8)
        controlPopover = LoomPopovers.show(panel, in: view, element: control, edge: .maxY, inset: inset, animation: volume ? .classic : .bottomRight)
        if compact, controlPopover?.isActive == true {
            loom?.handle("volumeVisibility", [.bool(true)])
            panel.afterDisappear = { [weak self] in
                if self?.controlPopover?.isActive != true { self?.loom?.handle("volumeVisibility", [.bool(false)]) }
            }
        }
    }
    private func setVolume(_ value: Double, fromPanel: Bool = false) {
        guard value.isFinite else { return }
        if !fromPanel, panelControl == "volume", let screen = controlPopover?.controller as? LoomScreenController { _ = screen.handle("setVolume", [.double(value)]) }
        else {
            FastSettings.setVolumeRate(Float(min(1, max(0, value))))
            controller?.volume = FastSettings.volumeRate
        }
    }
    private func mountChrome(account: any AccountContextProtocol) {
        guard loom == nil else { return }
        let frame = NSMakeRect(0, 0, 0, barHeight)
        loomImages = LoomPickedImages(fallback: (account as? LoomUIContextProviding)?.loomImages)
        iconKey = nil
        let transport = self.transport
        let layers: LoomHostedLayerFactory = { element in element.style.image == AudioPlayerBarMedia.barTransport ? transport : nil }
        guard let environment = (account as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "audio.playerbar", bundle: .module), environment: environment, account: account, frame: frame, images: loomImages, layers: layers, prefetchImages: false, rendersInitially: false) else {
            return
        }
        loom = screen
        resetPlaybackFilter()
        screen.view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) { screen.view.clipsToBounds = false }
        screen.view.keepsLayoutOnResize = true
        screen.onEvent = { [weak self] event, arguments in
            guard let self else { return }
            switch event {
            case "message": if let message = self.message, let context = self.context, context.peerId == self.controller?.context.peerId { AudioPlayerUIHooks.shared.gotoMessage(context, message) }
            case "boostRate":
                guard let player = self.observedController else { return }
                self.controlPopover?.close(animated: false)
                let rate = arguments.first?.asDouble ?? effectivePlayingRate(for: player)
                if rate.isFinite { player.baseRate = min(2.5, max(0.2, rate)) }
            case "control": if let control = arguments.first?.asString { self.performLoomControl(control, restore: arguments.dropFirst().first?.asDouble ?? 1) }
            case "hover": if let id = arguments.first?.asString { self.showControl(id, hover: true) }
            case "seek": if let value = arguments.first?.asDouble, value.isFinite { self.controller?.set(trackProgress: Float(min(max(value, 0), 1))) }
            case "scrub":
                let duration = self.controller?.duration ?? 0
                self.loom?.view.runtime.handle("previewAt", [self.isExpanded ? arguments.first ?? .null : .null, .double(duration.isFinite ? duration : 0)])
            default: break
            }
        }
        screen.view.autoresizingMask = [.width]
        screen.view.tracksPointerDuringDrag = true
        screen.view.onHostPointerMove = { [weak self] _ in self?.updateExpansionForCurrentMouseLocation() }
        screen.view.onFrameSizeChange = { [weak self] _, _ in self?.layout() }
        screen.view.onWindowWillChange = { [weak self] _ in self?.setWindowMovable(true) }
        screen.view.onWindowChange = { [weak self] change in
            switch change {
            case .attachment: self?.windowChanged()
            case .backingProperties: self?.updateSmoothing()
            }
        }
        themeObservation = screen.view.loomObserveTheme { [weak self] in self?.updateLocalizationAndTheme() }
        updateSmoothing()
        updateLocalizationAndTheme()
    }
    private var window: NSWindow? { loom?.view.window }
    private var bounds: NSRect { loom?.view.bounds ?? .zero }
    private func updateSmoothing() { loom?.view.runtime.set("smooth", .bool((window?.backingScaleFactor ?? System.backingScale) == 1)) }
    private func performLoomControl(_ control: String, restore: Double) {
        guard let controller, observedController === controller else { return }
        switch control {
        case "play": _ = controller.playOrPause()
        case "volume": setVolume(FastSettings.volumeRate > 0 ? 0 : restore)
        case "setVolume": setVolume(restore)
        case "setRate" where restore.isFinite && (0.2 ... 2.5).contains(restore):
            setPlayingRate(restore, for: controller)
            if panelControl == "rate" { _ = (controlPopover?.controller as? LoomScreenController)?.handle("syncRate", [.double(restore)]) }
        case "rate", "order": showControl(control)
        case "previous" where controller.prevEnabled: controller.prev()
        case "next" where controller.nextEnabled: controller.next()
        case "close": controller.complete()
        case "repeat" where controller.canMakeRepeat: controller.nextRepeatState(oneFirst: true)
        case "mode" where controller.canMakeRepeat: if hasPlayerList { showAudioPlayerList() } else { controller.nextRepeatState() }
        default: break
        }
    }
    private func update(_ song: APSongItem, controller: APController, animated: Bool) {
        guard observedController === controller, self.controller === controller, controller.currentSong === song else { return }
        let songID = ObjectIdentifier(song)
        if chromeSong != songID { playbackFilter.reset() }
        publishPlayback(animated: animated, AudioPlaybackSnapshot(song, controller: controller))
        let state = controller.state, previousEnabled = controller.prevEnabled, nextEnabled = controller.nextEnabled
        let canRepeat = controller.canMakeRepeat
        if chromeSong == songID, chromeState == state,
           let availability = chromeAvailability, availability == (previousEnabled, nextEnabled, canRepeat) { return }
        (chromeSong, chromeState) = (songID, state)
        chromeAvailability = (previousEnabled, nextEnabled, canRepeat)
        if case let .song(currentMessage) = song.entry { message = currentMessage } else { message = nil }
        let showsPause = state.status == .playing
        if loomShowsPause != showsPause, AudioTransportPlayback.sticker(for: state.status) != nil {
            let animateIcon = animated && loomShowsPause != nil
            loomShowsPause = showsPause
            transport.setStatus(state.status, animated: animateIcon)
        }
        let text = theme.colors.text, dim = theme.colors.darkGrayText, rate = effectivePlayingRate(for: controller)
        let key = (rate, previousEnabled, text.argb, dim.argb)
        if iconKey.map({ $0 != key }) ?? true {
            let icon = optionsRateImage(rate: String(format: "%.1fx", rate), color: rate == 1 ? dim : text, isLarge: true)
            let previous = TelegramThemeHooks.shared.image(.iconInlinePlayerNext).precomposed(previousEnabled ? text : dim, flipHorizontal: true)
            (rateImage, rateSize) = (loomImages.add(icon), icon.backingSize)
            previousImage = loomImages.add(previous)
            iconKey = key
        }
        let chrome: [String: Value] = [
            "title": .string(song.songName), "artist": .string(song.performerName), "animated": .bool(animated),
            "voice": .bool(song.mediaFile?.isVoice == true), "roundVideo": .bool(song.mediaFile?.isInstantVideo == true),
            "sentAt": .double(Double(message?.timestamp ?? 0)), "now": .double(Date().timeIntervalSince1970),
            "artistColor": .string(Self.loomColor(dim)), "playing": .bool(showsPause),
            "canOpen": .bool(message != nil && context?.peerId == controller.context.peerId),
            "previousEnabled": .bool(previousEnabled), "nextEnabled": .bool(nextEnabled),
            "canRepeat": .bool(canRepeat), "hasList": .bool(hasPlayerList), "repeatMode": .string(state.repeatState.loomName),
            "order": .string(state.orderState.rawValue), "rateValue": .double(rate), "music": .bool(isMusicPlaybackControllerType(type(of: controller))),
            "muted": .bool(FastSettings.volumeRate == 0), "volumeLevel": .double(Double(FastSettings.volumeRate)), "previousImage": .string(previousImage),
            "rateImage": .string(rateImage), "rateWidth": .double(rateSize.width), "rateHeight": .double(rateSize.height),
            "duration": .double(controller.duration.isFinite ? controller.duration : 0),
            "fetchTint": .string(Self.loomColor(theme.colors.grayTransparent)),
            "rangeColor": .string(Self.loomColor(text.withAlphaComponent(0.3))),
            "previewColor": .string(Self.loomColor(text.withAlphaComponent(0.25)))
        ]
        if let loom { if bounds.width > 0 { loom.handle("chrome", [.record(chrome)]) } else { loom.view.runtime.handle("chrome", [.record(chrome)]) } }
    }
    private static func loomColor(_ color: NSColor) -> String { String(format: "#%06x", color.rgb) + "@\(color.alphaComponent)" }
    private func resetPlaybackFilter() { playbackFilter.reset(); lastRanges = nil }
    private func publishPlayback(animated: Bool, _ snapshot: AudioPlaybackSnapshot) {
        if barHeight == 36 { loom?.view.runtime.set("played", snapshot.played.map(Value.int) ?? .null) }
        guard let runtime = loom?.view.runtime, let update = playbackFilter.next(animated: animated, snapshot: snapshot) else { return }
        if let animates = update.animates { runtime.set("animates", .bool(animates)) }
        if let progress = update.progress { runtime.set("progress", .double(progress)) }
        if let clock = update.clock { runtime.set("clock", clock?.value ?? .null) }
        if let fetching = update.fetching { runtime.set("fetching", .bool(fetching)) }
    }
    private func layoutLoom(_ screen: LoomEmbeddedScreen) {
        let size = bounds.size
        guard loomGeometry != size else { return }
        if barHeight == 36, loomGeometry?.width != size.width { controlPopover?.close() }
        loomGeometry = size
        screen.view.performPresentationUpdate { screen.handle("size", [.double(size.width), .double(size.height), .double(expansionProgress)]) }
        screen.view.pointerTrackingRects = [NSMakeRect(0, 0, size.width, barHeight == 36 ? 36 : 66).insetBy(dx: -Self.hoverInset, dy: -Self.hoverInset)]
        updateExpansionForCurrentMouseLocation()
    }

    var hasPlayerList: Bool {
        guard let song = controller?.currentSong else { return false }
        switch song.entry { case .song, .savedMusic: return true; default: return false }
    }
    public func presentPlaylist(context: any AccountContextProtocol, native: [String: Any], window: Window) {
        let id = "audio.profileplayer"
        guard barHeight == 36, let view = loom?.view, view.element(id: "track") != nil else {
            LoomScreens.present(id, context: context, native: native, window: window)
            return
        }
        guard playlistPopover?.isActive != true,
              let list = LoomScreens.controller(id, context: context, state: ["inlinePanel": true], native: native) as? LoomScreenController else { return }
        playlistPopover = LoomPopovers.show(list, in: view, element: "track", edge: .maxY, inset: NSMakePoint(-7, -5), animation: .bottomRight)
    }
    private func showAudioPlayerList() {
        guard let window = window as? Window else { return }
        if let player = controller as? APChatMusicController, let song = player.currentSong, case let .song(message) = song.entry {
            presentPlaylist(context: player.context, native: ["player": player, "source": AudioPlayerListSource.chat(message.id.peerId, MessageIndex(message), player.messages), "messageFilter": player.messageFilter as Any], window: window)
        } else if let player = controller as? APProfileSavedController, let song = player.currentSong, case let .savedMusic(reference, _) = song.entry {
            presentPlaylist(context: player.context, native: ["player": player, "source": AudioPlayerListSource.profile(player.peer, reference.media, player.currentState, player.profileMusicContext)], window: window)
        }
    }

    func updateStatus(_ ranges: RangeSet<Int64>, _ size: Int64) {
        guard barHeight != 36 else { return }
        let next = audioPlayerBufferingValues(ranges, size: size)
        guard lastRanges != next else { return }
        lastRanges = next
        loom?.view.runtime.set("ranges", .list(next))
    }
    private func updateLocalizationAndTheme() {
        if loom != nil {
            (chromeSong, loomShowsPause) = (nil, nil)
            playbackFilter.reset()
            if let controller, let song = controller.currentSong { update(song, controller: controller, animated: false) }
            loomGeometry = nil
            layout()
        }
    }
    func update(with contextObject: ContextObject) -> Bool {
        contextValue = contextObject
        let controller = contextObject.controller
        if observedController !== controller {
            resetExpansion()
            (loomGeometry, loomShowsPause) = (nil, nil)
        }
        mountChrome(account: contextObject.context)
        guard loom != nil else { return false }
        if let loom, bounds.width > 0 { layoutLoom(loom) }
        chromeSong = nil
        resetPlaybackFilter()
        observedController?.remove(listener: self)
        observedController = controller
        self.updateStatus(RangeSet(), 0)
        self.bufferingStatusDisposable.set((controller.bufferingStatus |> deliverOnMainQueue).start(next: { [weak self, weak controller] status in
                guard let self, let controller, self.observedController === controller, self.controller === controller else { return }
                if let status { self.updateStatus(status.0, status.1) } else { self.updateStatus(RangeSet(), 0) }
            }))
        controller.baseRate = effectivePlayingRate(for: controller)
        controller.add(listener: self)

        contextObject.attachVisible?(controller)
        if let song = controller.currentSong { songDidChanged(song: song, for: controller, animated: true) }
        return true
    }
    deinit {
        readiness.dispose()
        observedController?.remove(listener: self)
        themeObservation?()
        if let windowDidResignKeyObserver { NotificationCenter.default.removeObserver(windowDidResignKeyObserver) }
        expansionAnimator?.invalidate()
        bufferingStatusDisposable.dispose()
        immovableWindow?.isMovable = true
    }
    private func windowChanged() {
        if let windowDidResignKeyObserver { NotificationCenter.default.removeObserver(windowDidResignKeyObserver) }
        windowDidResignKeyObserver = nil
        resetExpansion()

        if let window {
            if let loom { layoutLoom(loom) }
            if observedController == nil, let contextValue { _ = update(with: contextValue) }
            windowDidResignKeyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main, using: { [weak self] _ in
                self?.resetExpansion()
            })
        } else { detachPlayback(); transport.stop() }
    }

    public func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { self.update(song, controller: controller, animated: animated) }
    public func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { self.update(song, controller: controller, animated: animated) }
    public func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { self.update(song, controller: controller, animated: animated) }
    public func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) { update(song, controller: controller, animated: animated) }
    public func audioDidCompleteQueue(for controller: APController, animated: Bool) {
        guard observedController === controller, self.controller === controller, let context,
              AudioPlayerUIHooks.shared.getAudioPlayer(context) === controller else { return }
        resetExpansion()
        detachPlayback()
        AudioPlayerUIHooks.shared.endInlinePlayer(context, animated)
    }
    private var progressHoverRect: NSRect {
        guard let view = loom?.view, let progress = view.element(id: "progress") else { return .null }
        let rect = view.rect(of: progress)
        return barHeight == 36 ? rect : rect.insetBy(dx: -Self.hoverInset, dy: -Self.hoverInset)
    }
    private func updateExpansionForCurrentMouseLocation() {
        guard let window, window.isKeyWindow, contextValue != nil, let view = loom?.view else { return setExpanded(false) }
        setExpanded(progressHoverRect.contains(view.convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }
    private func setExpanded(_ isExpanded: Bool) {
        guard self.isExpanded != isExpanded else { return }
        self.isExpanded = isExpanded
        setWindowMovable(!isExpanded)
        if !isExpanded { loom?.view.runtime.handle("previewAt", [.null, .int(0)]) }
        expansionAnimator?.invalidate()
        let target: CGFloat = isExpanded ? 1 : 0
        let distance = abs(target - expansionProgress)
        guard distance > CGFloat.ulpOfOne else { expansionAnimator = nil; return applyExpansionProgress(target) }
        let duration = max(1.0 / 60.0, 0.15 * Double(distance))
        expansionAnimator = LoomTween(duration: duration, from: expansionProgress, to: target, curve: .bezier(0, 0, 0.2, 1), update: { [weak self] progress in
            self?.applyExpansionProgress(progress)
        }, completion: { [weak self] in
            self?.applyExpansionProgress(target)
            self?.expansionAnimator = nil
        })
    }
    private func applyExpansionProgress(_ progress: CGFloat) {
        expansionProgress = min(max(progress, 0), 1)
        let height = barHeight == 36 ? 36 : 52 + 14 * expansionProgress
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let navigation, navigation.hasHeader(.audio), navigation.headerOwners[.audio] === self {
            navigation.showHeader(.audio, view: loomView, height: barHeight, realHeight: height)
        }
        loomGeometry = nil
        layout()
        CATransaction.commit()
    }

    private func resetExpansion() {
        loom?.view.runtime.handle("cancelRate")
        expansionAnimator?.invalidate()
        expansionAnimator = nil
        isExpanded = false
        setWindowMovable(true)
        loom?.view.runtime.handle("previewAt", [.null, .int(0)])
        if expansionProgress != 0 { applyExpansionProgress(0) }
    }

    private func setWindowMovable(_ movable: Bool) {
        if movable {
            immovableWindow?.isMovable = true
            immovableWindow = nil
        } else if let window, window.isMovable {
            window.isMovable = false
            immovableWindow = window
        }
    }
    private func layout() { if let loom { layoutLoom(loom) } }
    private func detachPlayback() {
        loom?.view.runtime.handle("cancelRate")
        observedController?.remove(listener: self)
        (observedController, loomShowsPause) = (nil, nil)
        resetPlaybackFilter()
        bufferingStatusDisposable.set(nil)
        controlPopover?.close()
        playlistPopover?.close()
    }
}

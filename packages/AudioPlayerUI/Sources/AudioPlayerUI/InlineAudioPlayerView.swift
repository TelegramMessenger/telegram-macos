import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import RangeSet
import LottiePlayer
import TelegramMediaImages
import InAppSettings
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import LocalAnimations
import AudioPlayerCore
import InputDataUI
import LoomCore
import LoomUI

private func effectivePlayingRate(for controller: APController) -> Double {
    if controller is APChatMusicController {
        return FastSettings.playingMusicRate
    } else {
        return FastSettings.playingRate
    }
}
private func setPlayingRate(_ rate: Double, for controller: APController) {
    if controller is APChatMusicController {
        FastSettings.setPlayingMusicRate(rate)
    } else {
        FastSettings.setPlayingRate(rate)
    }
}

public class InlineAudioPlayerView: NavigationHeaderView, APDelegate {

    private static let hoverInset: CGFloat = 6

    public struct ContextObject {
        public let controller: APController
        public let context: any AccountContextProtocol
        public let attachVisible: ((APController) -> Void)?
        public init(controller: APController, context: any AccountContextProtocol, attachVisible: ((APController) -> Void)? = nil) {
            self.controller = controller
            self.context = context
            self.attachVisible = attachVisible
        }
    }

    public var contextValue: ContextObject? {
        return header?.contextObject as? ContextObject
    }
    public var controller: APController? {
        return contextValue?.controller
    }
    public var context: (any AccountContextProtocol)? {
        return contextValue?.context
    }

    private let transport = AudioTransportLayer(renderSize: NSMakeSize(34, 34))
    private let hostText = LoomHostText(limit: 1)
    private var anchors: [String: InlineAudioPlayerAnchor] = [:]

    private var isExpanded = false
    private var hoveredProgress: CGFloat? {
        didSet {
            updateHoverPresentation()
        }
    }
    private var expansionProgress: CGFloat = 0
    private var expansionAnimator: DisplayLinkAnimator?
    private var proximityTrackingArea: NSTrackingArea?
    private var windowDidResignKeyObserver: NSObjectProtocol?
    private weak var immovableWindow: NSWindow?

    private var message: Message?

    private var bufferingStatusDisposable: MetaDisposable = MetaDisposable()
    private weak var observedController: APController?

    private var loom: LoomEmbeddedScreen?
    private let loomImages = InlineAudioPlayerImages()
    private var chromeSong: ObjectIdentifier?
    private var chromeState: APController.State?
    private var chromeAvailability: (Bool, Bool, Bool)?
    private var tooltipText: String?
    private var tooltipLayout: (generation: Int, width: CGFloat)?
    private var loomGeometry: NSSize?
    private var loomShowsPause: Bool?
    private let loomEnvironment: LoomUIEnvironment?

    public override convenience init(_ header: NavigationHeader) {
        self.init(header, environment: nil)
    }

    @_spi(ScreenLab) public init(_ header: NavigationHeader, environment: LoomUIEnvironment? = nil) {
        self.loomEnvironment = environment
        super.init(header)
    }

    private func popoverAnchor(_ id: String) -> InlineAudioPlayerAnchor? {
        guard let view = loom?.view, let element = view.element(id: id) else { return nil }
        let rect = view.rect(of: element)
        let anchor: InlineAudioPlayerAnchor
        if let current = anchors[id] {
            anchor = current
        } else {
            anchor = InlineAudioPlayerAnchor(frame: rect)
            anchor.userInteractionEnabled = false
            anchor.isEventLess = true
            view.addSubview(anchor)
            anchors[id] = anchor
        }
        anchor.frame = rect
        return anchor
    }

    private func showVolume() {
        guard let context, let anchor = popoverAnchor("volume"), anchor.popover == nil,
              let environment = loomEnvironment ?? (context as? LoomUIContextProviding)?.loomUI else { return }
        let player: () -> APController? = { [weak self] in self?.controller }
        if let volume = LoomScreens.controller(
            "media.volume",
            environment: environment,
            account: context,
            state: ["volume": .double(Double(FastSettings.volumeRate))],
            native: ["player": player]
        ) {
            showPopover(for: anchor, with: volume, edge: .maxY, inset: NSMakePoint(-5, -50))
        }
    }

    private func toggleMute() {
        FastSettings.setVolumeRate(FastSettings.volumeRate > 0 ? 0 : 1.0)
        if let screen = anchors["volume"]?.popover?.controller as? LoomScreenController {
            _ = screen.handle("setVolume", [.double(Double(FastSettings.volumeRate))])
        } else {
            controller?.volume = FastSettings.volumeRate
        }
    }

    private func showRateMenu() {
        guard let controller, let anchor = popoverAnchor("rate"),
              let event = loom?.view.menuEvent ?? NSApp.currentEvent else { return }
        let menu = ContextMenu()
        let customItem = ContextMenuItem(String(format: "%.1fx", effectivePlayingRate(for: controller)), image: NSImage(cgImage: generateEmptySettingsIcon(), size: NSMakeSize(24, 24)))

        menu.addItem(SliderContextMenuItem(volume: effectivePlayingRate(for: controller), minValue: 0.2, maxValue: 2.5, midValue: 1, drawable: MenuAnimation.menu_speed, drawable_muted: MenuAnimation.menu_speed, { [weak self] value, _ in
            customItem.title = String(format: "%.1fx", value)
            if let controller = self?.controller {
                setPlayingRate(value, for: controller)
                self?.controller?.baseRate = effectivePlayingRate(for: controller)
            }
        }))

        menu.addItem(customItem)

        if effectivePlayingRate(for: controller) != 1.0 {
            menu.addItem(ContextSeparatorItem())
            menu.addItem(ContextMenuItem(L.playbackSpeed.setToDefault, handler: { [weak self] in
                if let controller = self?.controller {
                    setPlayingRate(1.0, for: controller)
                    controller.baseRate = effectivePlayingRate(for: controller)
                }
            }, itemImage: MenuAnimation.menu_reset.value))
        }
        AppMenu.show(menu: menu, event: event, for: anchor)
    }

    private func mountChrome(account: any AccountContextProtocol) {
        guard loom == nil else { return }
        let transport = self.transport
        let layers: LoomHostedLayerFactory = { element in
            element.style.image == AudioPlayerBarMedia.barTransport ? transport : nil
        }
        guard let environment = loomEnvironment ?? (account as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "audio.playerbar", bundle: .module), environment: environment, account: account, frame: bounds, images: loomImages, layers: layers, prefetchImages: false, rendersInitially: false, hostTextRegistry: hostText) else {
            return
        }
        loom = screen
        screen.view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) { screen.view.clipsToBounds = false }
        screen.view.keepsLayoutOnResize = true
        screen.onEvent = { [weak self] event, arguments in
            guard let self else { return }
            switch event {
            case "message":
                self.gotoMessage()
            case "control":
                if let control = arguments.first?.asString { self.performLoomControl(control) }
            case "hover":
                if arguments.first?.asString == "volume" { self.showVolume() }
            case "seek":
                if let value = arguments.first?.asDouble, value.isFinite {
                    self.controller?.set(trackProgress: Float(min(max(value, 0), 1)))
                }
            case "scrub":
                self.hoveredProgress = arguments.first?.asDouble.map { CGFloat($0) }
            default:
                break
            }
        }
        addSubview(screen.view)
        screen.view.runtime.set("smooth", .bool(backingScaleFactor == 1))
        updateLocalizationAndTheme(theme: theme)
        needsLayout = true
    }

    private func performLoomControl(_ control: String) {
        guard let controller, observedController === controller else { return }
        switch control {
        case "play": _ = controller.playOrPause()
        case "volume": toggleMute()
        case "rate": showRateMenu()
        case "previous" where controller.prevEnabled: controller.prev()
        case "next" where controller.nextEnabled: controller.next()
        case "close": controller.complete()
        case "mode" where controller.canMakeRepeat:
            if hasPlayerList {
                showAudioPlayerList()
            } else {
                controller.nextRepeatState()
            }
        default: break
        }
    }

    private func update(_ song: APSongItem, controller: APController, animated: Bool) {
        guard observedController === controller, self.controller === controller, controller.currentSong === song else { return }
        let status = song.status
        publishPlayback(animated: animated, AudioPlaybackSnapshot(
            state: song.state,
            songDuration: song.duration,
            controllerPlaying: controller.state.status == .playing,
            timing: AudioPlaybackTiming(generationTimestamp: status.generationTimestamp, timestamp: status.timestamp, baseRate: status.baseRate, seekId: status.seekId)
        ))

        let songID = ObjectIdentifier(song)
        let state = controller.state
        let previousEnabled = controller.prevEnabled
        let nextEnabled = controller.nextEnabled
        let canRepeat = controller.canMakeRepeat
        if chromeSong == songID, chromeState == state,
           let availability = chromeAvailability, availability == (previousEnabled, nextEnabled, canRepeat) {
            return
        }
        chromeSong = songID
        chromeState = state
        chromeAvailability = (previousEnabled, nextEnabled, canRepeat)
        if case let .song(currentMessage) = song.entry {
            message = currentMessage
        } else {
            message = nil
        }

        let showsPause = state.status == .playing
        if loomShowsPause != showsPause, AudioTransportPlayback.sticker(for: state.status) != nil {
            let animateIcon = animated && loomShowsPause != nil
            loomShowsPause = showsPause
            transport.setStatus(state.status, animated: animateIcon)
        }
        let text = theme.colors.text
        let dim = theme.colors.darkGrayText
        let images = TelegramThemeHooks.shared
        let rate = effectivePlayingRate(for: controller)
        let rateIcon = optionsRateImage(rate: String(format: "%.1fx", rate), color: rate == 1 ? dim : text, isLarge: true)
        let volumeIsMuted = FastSettings.volumeRate == 0
        let volumeIcon = images.image(volumeIsMuted ? .iconInlinePlayerVolumeOff : .iconInlinePlayerVolumeOn).precomposed(volumeIsMuted ? dim : text)
        let previousIcon = images.image(.iconInlinePlayerNext).precomposed(previousEnabled ? text : dim, flipHorizontal: true)
        let nextIcon = images.image(.iconInlinePlayerNext).precomposed(nextEnabled ? text : dim)
        let closeIcon = images.image(.iconPipClose).precomposed(text)
        let mode = loomMode(controller, text: text, dim: dim)
        let closeWidth = closeIcon.backingSize.width
        let modeWidth = mode.image.backingSize.width
        loomImages.replace(["previous": previousIcon, "next": nextIcon, "close": closeIcon, "mode": mode.image, "volume": volumeIcon, "rate": rateIcon])
        var controls = [
            loomIcon("previous", image: previousIcon, x: 10, label: L.voiceOver.commonPrevious, enabled: previousEnabled),
            loomIcon("next", image: nextIcon, x: 54 + previousIcon.backingSize.width, label: L.voiceOver.commonNext, enabled: nextEnabled),
            loomIcon("close", image: closeIcon, x: 0, label: L.voiceOver.commonClose),
        ]
        if canRepeat {
            controls.append(loomIcon("mode", image: mode.image, x: 0, label: mode.label, value: mode.value))
        }
        controls.append(loomIcon("volume", image: volumeIcon, x: 0, label: L.voiceOver.commonVolume, value: volumeIsMuted ? L.voiceOver.commonMuted : "", hover: true))
        controls.append(loomIcon("rate", image: rateIcon, x: 0, label: L.voiceOver.commonPlaybackSpeed, menu: true))
        let chrome: [String: Value] = [
            "title": .string(song.songName.isEmpty ? song.performerName : song.songName),
            "artist": .string(song.songName.isEmpty ? "" : song.performerName),
            "animated": .bool(animated),
            "artistColor": .string(Self.loomColor(dim)),
            "canOpen": .bool(message != nil && context?.peerId == controller.context.peerId),
            "controls": .list(controls),
            "previous": .double(previousIcon.backingSize.width),
            "next": .double(nextIcon.backingSize.width),
            "dismiss": .double(closeWidth),
            "mode": .double(modeWidth),
            "volume": .double(volumeIcon.backingSize.width),
            "rate": .double(rateIcon.backingSize.width),
            "playLabel": .string(showsPause ? L.voiceOver.commonPause : L.voiceOver.commonPlay),
            "fetchTint": .string(Self.loomColor(theme.colors.grayTransparent)),
            "rangeColor": .string(Self.loomColor(text.withAlphaComponent(0.3))),
            "previewColor": .string(Self.loomColor(text.withAlphaComponent(0.25))),
        ]
        if let loom {
            if bounds.width > 0 {
                loom.handle("chrome", [.record(chrome)])
            } else {
                loom.view.runtime.handle("chrome", [.record(chrome)])
            }
        }
        updateHoverPresentation()
    }

    private func loomMode(_ controller: APController, text: NSColor, dim: NSColor) -> (image: CGImage, label: String, value: String) {
        let images = TelegramThemeHooks.shared
        if hasPlayerList {
            return (images.image(.iconAudioPlayerList).precomposed(dim), L.voiceOver.commonPlaylist, "")
        }
        let label = L.dateSelector.scheduleRepeat
        switch controller.state.repeatState {
        case .circle:
            return (images.image(.iconInlinePlayerRepeat).precomposed(text), label, L.voiceOver.commonRepeatAll)
        case .one:
            return (images.image(.iconInlinePlayerRepeatOne).precomposed(text), label, L.voiceOver.commonRepeatOne)
        case .none:
            return (images.image(.iconInlinePlayerRepeat).precomposed(dim), label, L.dateSelector.scheduleRepeatNever)
        }
    }

    private func loomIcon(_ id: String, image: CGImage, x: CGFloat, label: String, value: String = "", enabled: Bool = true, hover: Bool = false, menu: Bool = false) -> Value {
        .record(["id": .string(id), "image": .string(loomImages.name(id)), "w": .double(image.backingSize.width),
                 "h": .double(image.backingSize.height), "x": .double(x), "label": .string(label), "value": .string(value), "enabled": .bool(enabled),
                 "hover": .bool(hover), "menu": .bool(menu)])
    }

    private static func loomColor(_ color: NSColor) -> String {
        String(format: "#%06x", color.rgb) + "@\(color.alphaComponent)"
    }

    private func publishPlayback(animated: Bool, _ snapshot: AudioPlaybackSnapshot) {
        guard let runtime = loom?.view.runtime else { return }
        runtime.set("animates", .bool(animated))
        runtime.set("progress", .double(snapshot.progress))
        runtime.set("clock", snapshot.clock?.value ?? .null)
        runtime.set("fetching", .bool(snapshot.fetching))
    }

    private func layoutLoom(_ screen: LoomEmbeddedScreen) {
        let size = bounds.size
        guard loomGeometry != size else { return }
        loomGeometry = size
        let geometry = AudioPlayerBarGeometry(size: size, expansion: expansionProgress)
        screen.view.performPresentationUpdate {
            screen.view.frame = bounds
            screen.handle("size", [geometry.value])
        }
        updateProximityTrackingArea()
    }

    var hasPlayerList: Bool {
        if let controller = controller, let song = controller.currentSong {
            switch song.entry {
            case .song:
                return true
            case .savedMusic:
                return true
            default:
                return false
            }
        }
        return false
    }

    private func showAudioPlayerList() {
        guard let window = _window, let context = self.context else { return }
        if let controller = controller as? APChatMusicController, let song = controller.currentSong {
            switch song.stableId {
            case let .message(message):
                AudioPlayerUIHooks.shared.showChatPlayerList(self, controller, context, message, window)
            default:
                break
            }
        } else if let controller = controller as? APProfileSavedController, let song = controller.currentSong {
            switch song.entry {
            case let .savedMusic(reference, _):
                AudioPlayerUIHooks.shared.showProfilePlayerList(self, controller, context, reference, window)
            default:
                break
            }
        }
    }

    func updateStatus(_ ranges: RangeSet<Int64>, _ size: Int64) {
        loom?.view.runtime.set("ranges", .list(audioPlayerBufferingValues(ranges, size: size)))
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = (theme as! TelegramPresentationTheme)

        backgroundColor = .clear

        if loom != nil {
            chromeSong = nil
            loomShowsPause = nil
            tooltipText = nil
            if let controller, let song = controller.currentSong {
                update(song, controller: controller, animated: false)
            }
            loomGeometry = nil
            needsLayout = true
        }
    }

    private func gotoMessage() {
        if let message = message, let context = context, context.peerId == controller?.context.peerId {
            AudioPlayerUIHooks.shared.gotoMessage(context, message)
        }
    }

    public override func update(with contextObject: Any) {
        super.update(with: contextObject)

        let contextObject = contextObject as! ContextObject

        mountChrome(account: contextObject.context)
        let controller = contextObject.controller
        chromeSong = nil

        observedController?.remove(listener: self)
        observedController = controller
        self.updateStatus(RangeSet(), 0)

        self.bufferingStatusDisposable.set((controller.bufferingStatus
            |> deliverOnMainQueue).start(next: { [weak self, weak controller] status in
                guard let self, let controller, self.observedController === controller, self.controller === controller else {
                    return
                }
                if let status = status {
                    self.updateStatus(status.0, status.1)
                } else {
                    self.updateStatus(RangeSet(), 0)
                }
            }))
        controller.baseRate = effectivePlayingRate(for: controller)

        controller.add(listener: self)
        self.ready.set(controller.ready.get())

        contextObject.attachVisible?(controller)
        if let song = controller.currentSong {
            songDidChanged(song: song, for: controller, animated: true)
        }
    }

    deinit {
        observedController?.remove(listener: self)
        if let windowDidResignKeyObserver {
            NotificationCenter.default.removeObserver(windowDidResignKeyObserver)
        }
        expansionAnimator?.invalidate()
        bufferingStatusDisposable.dispose()
        immovableWindow?.isMovable = true
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        setWindowMovable(true)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        if let windowDidResignKeyObserver {
            NotificationCenter.default.removeObserver(windowDidResignKeyObserver)
            self.windowDidResignKeyObserver = nil
        }

        resetExpansion()

        if window == nil {
            detachPlayback()
            transport.stop()
        }
        if let window {
            if observedController == nil, let contextValue {
                update(with: contextValue)
            }
            windowDidResignKeyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main, using: { [weak self] _ in
                self?.resetExpansion()
            })
        }
    }

    public func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) {
        self.update(song, controller: controller, animated: animated)
    }

    public func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) {
        self.update(song, controller: controller, animated: animated)
    }

    public func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) {
        self.update(song, controller: controller, animated: animated)
    }
    public func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) {
        self.update(song, controller: controller, animated: animated)
    }
    public func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) {
        self.update(song, controller: controller, animated: animated)
    }

    public func audioDidCompleteQueue(for controller: APController, animated: Bool) {
        guard observedController === controller, self.controller === controller, let context,
              AudioPlayerUIHooks.shared.getAudioPlayer(context) === controller else {
            return
        }
        resetExpansion()
        detachPlayback()
        AudioPlayerUIHooks.shared.endInlinePlayer(context, animated)
    }

    private var progressHoverRect: NSRect {
        let progressRect = AudioPlayerBarGeometry(size: bounds.size, expansion: expansionProgress).progressRect
        return progressRect.insetBy(dx: -Self.hoverInset, dy: -Self.hoverInset)
    }

    private func updateExpansionForCurrentMouseLocation() {
        guard let window, window.isKeyWindow, contextValue != nil else {
            setExpanded(false)
            return
        }
        let location = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setExpanded(progressHoverRect.contains(location))
    }

    private func updateProximityTrackingArea() {
        let trackingRect = NSMakeRect(bounds.minX, bounds.minY, bounds.width, AudioPlayerBarGeometry.expandedHeight)
            .insetBy(dx: -Self.hoverInset, dy: -Self.hoverInset)

        if proximityTrackingArea?.rect == trackingRect {
            return
        }
        if let proximityTrackingArea {
            removeTrackingArea(proximityTrackingArea)
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .enabledDuringMouseDrag]
        let proximityTrackingArea = NSTrackingArea(rect: trackingRect, options: options, owner: self, userInfo: nil)
        self.proximityTrackingArea = proximityTrackingArea
        addTrackingArea(proximityTrackingArea)
        updateExpansionForCurrentMouseLocation()
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateExpansionForCurrentMouseLocation()
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateExpansionForCurrentMouseLocation()
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateExpansionForCurrentMouseLocation()
    }

    private func setExpanded(_ isExpanded: Bool) {
        guard self.isExpanded != isExpanded else {
            return
        }
        self.isExpanded = isExpanded
        setWindowMovable(!isExpanded)
        if !isExpanded {
            hoveredProgress = nil
        }
        expansionAnimator?.invalidate()

        let target: CGFloat = isExpanded ? 1 : 0
        let distance = abs(target - expansionProgress)
        guard distance > CGFloat.ulpOfOne else {
            applyExpansionProgress(target)
            expansionAnimator = nil
            return
        }

        let duration = max(1.0 / 60.0, 0.15 * Double(distance))
        expansionAnimator = DisplayLinkAnimator(duration: duration, from: expansionProgress, to: target, timingFunction: .init(controlPoints: 0, 0, 0.2, 1), update: { [weak self] progress in
            self?.applyExpansionProgress(progress)
        }, completion: { [weak self] in
            self?.applyExpansionProgress(target)
            self?.expansionAnimator = nil
        })
    }

    private func applyExpansionProgress(_ progress: CGFloat) {
        expansionProgress = min(max(progress, 0), 1)
        let height = AudioPlayerBarGeometry.headerHeight(expansion: expansionProgress)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        header?.updateRealHeight(height, animated: false)
        needsLayout = true
        layoutSubtreeIfNeeded()
        CATransaction.commit()
    }

    private func resetExpansion() {
        expansionAnimator?.invalidate()
        expansionAnimator = nil
        isExpanded = false
        setWindowMovable(true)
        hoveredProgress = nil
        applyExpansionProgress(0)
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

    private func updateHoverPresentation() {
        guard let runtime = loom?.view.runtime else { return }
        guard isExpanded, let hoveredProgress, let controller,
              let parts = AudioPlayerBarFormat.tooltip(duration: controller.duration, fraction: Double(hoveredProgress)) else {
            runtime.set("preview", .null)
            runtime.set("tooltip", .null)
            return
        }
        runtime.set("preview", .double(Double(hoveredProgress)))
        let string = "\(parts.current)  \(parts.total)"
        if tooltipText != string || tooltipLayout == nil {
            let text = NSMutableAttributedString()
            _ = text.append(string: parts.current, color: theme.colors.text, font: .medium(.text))
            _ = text.append(string: "  \(parts.total)", color: theme.colors.grayText, font: .normal(.text))
            guard let screen = loom, let layout = TextSystem.shapeAttributedText(text, maxWidth: 160, alignment: .leading, lineLimit: 1) else { return }
            let generation = hostText.register("time", layout.withPaletteIdentity(screen.view.theme.identity))
            tooltipText = string
            tooltipLayout = (Int(generation), layout.size.width)
        }
        guard let layout = tooltipLayout else { return }
        let span: Value = .record(["text": .string(string), "host": .string("time"), "gen": .int(layout.generation)])
        runtime.set("tooltip", .record(["spans": .list([span]), "width": .double(Double(layout.width)), "fraction": .double(Double(hoveredProgress)), "label": .string(string)]))
    }

    public override func layout() {
        super.layout()
        if let loom {
            layoutLoom(loom)
        }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        loom?.view.runtime.set("smooth", .bool(backingScaleFactor == 1))
    }

    public override func destroy() {
        detachPlayback()
        super.destroy()
    }

    private func detachPlayback() {
        observedController?.remove(listener: self)
        observedController = nil
        loomShowsPause = nil
        bufferingStatusDisposable.set(nil)
        anchors["volume"]?.popover?.hide()
    }

    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class InlineAudioPlayerAnchor: Control {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseInside() -> Bool {
        guard let window else { return false }
        return NSPointInRect(convert(window.mouseLocationOutsideOfEventStream, from: nil), bounds)
    }
}

private final class InlineAudioPlayerImages: LoomImageSource {
    private var generation = 0
    private var images: [String: CGImage] = [:]

    func replace(_ images: [String: CGImage]) {
        generation += 1
        self.images = images
    }

    func name(_ key: String) -> String { "playerbar:\(generation):\(key)" }

    func handles(_ name: String) -> Bool { name.hasPrefix("playerbar:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(name.split(separator: ":").last.flatMap { images[String($0)] }, false)
        return nil
    }
}

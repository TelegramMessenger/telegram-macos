import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import LocalAgent
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUtils
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI

final class AIFloatingBubbleView: AIFloatingPlainView, FloatingAboveModals {
    static let size = NSSize(width: 56, height: 56)
    static let avatarSize: CGFloat = 40
    static let duckSize: CGFloat = 121
    static let duckBodyRadius: CGFloat = 26
    private static let busySize: CGFloat = 48
    private static let canvasInset: CGFloat = 33

    static var usesDuck: Bool {
        return AIDuckRigStore.shared.isDrawing
    }

    let content = AIFloatingPlainView(frame: NSRect(origin: .zero, size: AIFloatingBubbleView.size))
    let body = AIFloatingPlainView(frame: NSRect(origin: .zero, size: AIFloatingBubbleView.size))
    private var screen: LoomEmbeddedScreen?
    private let source = AIFloatingBubbleSource()
    private var deforming = false
    private var avatarImage: CGImage?
    private var mark: CGImage?
    private let avatarHost = AIFloatingAvatarHost()
    private let duck: AIDuckRigLayer
    private let duckHost: AIFloatingDuckHost
    private let frost: AIDuckFrostView
    private let frostHost: AIFloatingNativeHost
    private var busy: AIFloatingBusyIndicator?
    private let busyHost: AIFloatingNativeHost
    private var busyGeneration = 0
    private var finishing = false
    private var duckUsesTools = false
    private var duckOnline = true
    private var isLive = false
    private var unreadCount = 0
    private(set) var selectedCount = 0
    private(set) var isBusy = false
    private(set) var eagerness = 0
    private(set) var duckSkin = AIDuckSkin.current

    var onPress: ((NSEvent) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var passesThrough: (() -> Bool)?
    var onDrag: ((NSEvent) -> Void)?
    var onRelease: ((NSEvent) -> Void)?
    var onAccessibilityPress: (() -> Void)?
    var onAccessibilityMenu: (() -> Void)?
    var onAttach: (() -> Void)?

    override init(frame frameRect: NSRect) {
        let duck = AIDuckRigLayer()
        let side = AIFloatingBubbleView.duckSize
        let frost = AIDuckFrostView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        self.duck = duck
        self.duckHost = AIFloatingDuckHost(duck: duck)
        self.frost = frost
        self.frostHost = AIFloatingNativeHost(content: frost, size: NSSize(width: side, height: side))
        self.busyHost = AIFloatingNativeHost(content: nil, size: NSSize(width: AIFloatingBubbleView.busySize, height: AIFloatingBubbleView.busySize), followsAncestors: true)
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        content.layer?.masksToBounds = false
        body.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
            content.clipsToBounds = false
            body.clipsToBounds = false
        }
        addSubview(content)
        content.addSubview(body)
        applyDuckMode()
        apply(theme: theme)
        NotificationCenter.default.addObserver(self, selector: #selector(duckDrawingChanged), name: AIDuckRigStore.drawingChanged, object: nil)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview != nil {
            onAttach?()
        }
    }

    @objc private func duckDrawingChanged() {
        applyDuckMode()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func install(context: any AccountContextProtocol) {
        guard screen == nil, let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return
        }
        let canvas = AIFloatingBubbleView.canvasInset
        let frame = NSRect(x: -canvas, y: -canvas, width: AIFloatingBubbleView.size.width + canvas * 2, height: AIFloatingBubbleView.size.height + canvas * 2)
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "ai.floating.bubble", bundle: .module),
            environment: environment,
            account: context as AnyObject,
            frame: frame,
            libraries: AIFloatingLoomLibrary.make(source: source),
            media: { [weak self] element, _ in
                self?.nativeControl(named: element.style.image)
            },
            layers: { [weak self] element in
                self?.hostedLayer(named: element.style.image)
            },
            prefetchImages: false
        ) else {
            return
        }
        screen.onEvent = { [weak self] name, _ in
            switch name {
            case "accessibilityPress":
                self?.onAccessibilityPress?()
            case "accessibilityMenu":
                self?.onAccessibilityMenu?()
            default:
                break
            }
        }
        screen.view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            screen.view.clipsToBounds = false
        }
        body.addSubview(screen.view)
        self.screen = screen
    }

    private func nativeControl(named name: String) -> LoomNativeControl? {
        if name == "bubble.frost" {
            return frostHost
        }
        if name == "bubble.busy" {
            return busyHost
        }
        return nil
    }

    private func hostedLayer(named name: String) -> LoomHostedLayer? {
        switch name {
        case "bubble.avatar":
            return avatarHost
        case "bubble.duck":
            return duckHost
        default:
            return nil
        }
    }

    func applyDuckMode() {
        let duckMode = AIFloatingBubbleView.usesDuck
        if !duckMode {
            AIDuckRigStore.shared.probe(duckSkin.style(online: duckOnline).style)
        }
        duck.isHidden = !duckMode
        frost.isHidden = !duckMode || frost.isHidden
        source.update { $0.duck = duckMode }
        updateFace(animated: false)
        needsLayout = true
    }

    func apply(theme: PresentationTheme) {
        let color = (theme as? TelegramPresentationTheme)?.colors.text ?? .labelColor
        if #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 22, weight: .semibold)) {
            mark = symbol.precomposed(color, flipVertical: false)
        }
        needsLayout = true
    }

    func setDeforming(_ value: Bool) {
        guard value != deforming, !AIFloatingBubbleView.usesDuck else {
            return
        }
        deforming = value
        source.update { $0.deform = value }
    }

    func setAvatar(_ image: CGImage?) {
        let changed = avatarImage !== image
        avatarImage = image
        avatarHost.set(image)
        if changed, isBusy, busy != nil {
            dropBusy()
            makeBusyView()
        }
        updateFace(animated: false)
    }

    private func makeBusyView() {
        guard busy == nil, !AIFloatingBubbleView.usesDuck, let make = AIFloatingAssistant.makeBusyIndicator else {
            return
        }
        let size = AIFloatingBubbleView.busySize
        let color = (theme as? TelegramPresentationTheme)?.colors.text ?? .labelColor
        guard let indicator = make(NSRect(x: 0, y: 0, width: size, height: size), avatarImage, color) else {
            return
        }
        indicator.view.wantsLayer = true
        source.update { $0.busyHold = false }
        busy = indicator
        busyHost.setContent(indicator.view)
        busyGeneration += 1
    }

    private func dropBusy() {
        source.update { $0.busyHold = false }
        busy = nil
        busyHost.setContent(nil)
    }

    private func finishBusy() {
        guard let indicator = busy else {
            return
        }
        let mark: CGImage? = avatarImage == nil ? self.mark : nil
        let generation = busyGeneration
        finishing = true
        indicator.finish(mark, mark?.backingSize ?? .zero) { [weak self] in
            guard let self, self.busy != nil, self.busyGeneration == generation else {
                return
            }
            self.busy = nil
            self.finishing = false
            if mark == nil {
                self.source.update { $0.busyHold = true }
            }
            self.updateFace(animated: mark == nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + (mark == nil ? 0.3 : 0)) { [weak self] in
                guard let self, self.busy == nil, self.busyGeneration == generation else {
                    return
                }
                self.dropBusy()
            }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard passesThrough?() != true, !isHidden, let screen else {
            return super.accessibilityHitTest(point)
        }
        return screen.view.accessibilityHitTest(point)
    }

    func setDuck(usingTools: Bool, online: Bool) {
        guard usingTools != duckUsesTools || online != duckOnline else {
            if AIFloatingBubbleView.usesDuck {
                duck.ensureVisible()
            }
            return
        }
        duckUsesTools = usingTools
        duckOnline = online
        updateDuck()
    }

    func setDuckSkin(_ skin: AIDuckSkin) {
        guard skin != duckSkin else {
            return
        }
        duckSkin = skin
        updateDuck()
    }

    var duckMirrored: Bool {
        return duck.mirrored
    }

    var duckTint: [Double] {
        switch duck.duckStyle {
        case .blue:
            return [0.36, 0.85, 0.92]
        case .clear:
            return [0.86, 0.75, 0.58]
        case .yellow:
            return [1, 0.8, 0.18]
        }
    }

    func duckSpeak(_ count: Int, every: Double, after delay: Double) {
        guard AIFloatingBubbleView.usesDuck else {
            return
        }
        duck.speak(words: count, every: every, after: max(0, delay))
    }

    func duckSmile(after delay: Double) {
        guard AIFloatingBubbleView.usesDuck else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) { [weak self] in
            self?.duck.smile()
        }
    }

    var duckBeak: CGVector {
        guard AIFloatingBubbleView.usesDuck else {
            return .zero
        }
        return duck.beakOffset() ?? .zero
    }

    func setDuckMirrored(_ value: Bool, animated: Bool) {
        guard AIFloatingBubbleView.usesDuck, value != duck.mirrored else {
            return
        }
        let turns = animated && !AIDuckRigLayer.reducesMotion()
        duck.setMirrored(value, animated: turns)
        guard turns, !frost.isHidden, let layer = frost.layer else {
            frost.update(style: duck.duckStyle, pose: duck.duckPose, mirrored: value)
            return
        }
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 0, 1]
        fade.keyTimes = [0, 0.45, 1]
        fade.duration = AIDuckFacing.turnDuration
        layer.add(fade, forKey: "duck.turn.frost")
        DispatchQueue.main.asyncAfter(deadline: .now() + AIDuckFacing.turnDuration * 0.45) { [weak self] in
            guard let self, self.duck.mirrored == value else {
                return
            }
            self.frost.update(style: self.duck.duckStyle, pose: self.duck.duckPose, mirrored: value)
        }
    }

    func duckLook(toward vector: CGVector?, moved: Bool) {
        guard AIFloatingBubbleView.usesDuck else {
            return
        }
        duck.look(toward: vector, moved: moved)
    }

    func setDuckCursor(_ cursor: @escaping () -> CGVector?) {
        duck.cursor = cursor
    }

    func setDuckDisplayRate(_ rate: Double) {
        duck.displayRate = rate
    }

    func setDuckPaused(_ paused: Bool) {
        guard AIFloatingBubbleView.usesDuck, duck.isPaused != paused else {
            return
        }
        duck.isPaused = paused
    }

    private func updateDuck() {
        guard AIFloatingBubbleView.usesDuck else {
            return
        }
        let pose: AIDuckPose
        if eagerness == 2 {
            pose = .chat
        } else if isBusy {
            pose = duckUsesTools ? .detective : .laptop
        } else {
            pose = .rest
        }
        let (style, dimmed) = duckSkin.style(online: duckOnline)
        frost.update(style: style, pose: pose, mirrored: duck.mirrored)
        guard pose != duck.duckPose || style != duck.duckStyle || dimmed != duck.dimmed || !duck.hasContent else {
            duck.ensureVisible()
            return
        }
        duck.set(style: style, pose: pose, dimmed: dimmed)
    }

    private func updateFace(animated: Bool) {
        let duck = AIFloatingBubbleView.usesDuck
        let inputs = AIFloatingBubbleSnapshot.FaceInputs(
            duck: duck,
            eagerness: eagerness,
            hasAvatar: avatarImage != nil,
            busy: isBusy,
            finishing: finishing,
            hasBusyIndicator: busy != nil,
            animated: animated
        )
        source.update { $0.faceInputs = inputs }
        if duck {
            updateDuck()
        }
    }

    func setLive(_ live: Bool) {
        guard live != isLive else {
            return
        }
        isLive = live
        source.update { $0.live = live }
        updateRing()
    }

    func setBusy(_ busy: Bool) {
        guard busy != isBusy else {
            return
        }
        isBusy = busy
        if busy {
            if finishing, self.busy != nil {
                finishing = false
                dropBusy()
            }
            makeBusyView()
        } else {
            finishBusy()
        }
        updateFace(animated: true)
        updateRing()
    }

    private func updateRing() {
        let inputs = AIFloatingBubbleSnapshot.RingInputs(
            duck: AIFloatingBubbleView.usesDuck,
            busy: isBusy,
            hasBusyIndicator: busy != nil,
            live: isLive
        )
        source.update { $0.ringInputs = inputs }
    }

    private func updateBadges() {
        let unread = unreadCount
        let selected = selectedCount
        source.update {
            $0.unread = unread
            $0.selected = selected
        }
    }

    func setUnread(_ count: Int) {
        unreadCount = count
        updateBadges()
    }

    func setSelected(_ count: Int, animated: Bool) {
        guard count != selectedCount else {
            return
        }
        selectedCount = count
        updateBadges()
    }

    override func layout() {
        super.layout()
        content.frame = bounds
        body.frame = bounds
        duckHost.refresh()
        if AIFloatingBubbleView.usesDuck {
            frost.update(style: duck.duckStyle, pose: duck.duckPose, mirrored: duck.mirrored)
        }
    }

    func setEagerness(_ level: Int) {
        guard level != eagerness else {
            return
        }
        eagerness = level
        source.update { $0.eagerness = level }
        updateFace(animated: true)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if passesThrough?() == true || isHidden {
            return nil
        }
        if AIFloatingBubbleView.usesDuck, let superview {
            let local = convert(point, from: superview)
            let dx = local.x - bounds.midX
            let dy = local.y - bounds.midY
            let reach = AIFloatingBubbleView.duckSize * 0.42
            if dx * dx + dy * dy <= reach * reach {
                return self
            }
        }
        return frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onPress?(event)
    }

    override func mouseDragged(with event: NSEvent) {
        onDrag?(event)
    }

    override func mouseUp(with event: NSEvent) {
        onRelease?(event)
    }
}

final class AIFloatingNativeHost: NSView, LoomNativeControl {
    var view: NSView {
        return self
    }

    let followsAncestorMotion: Bool
    let followsAncestorOpacity: Bool

    init(content: NSView?, size: NSSize, followsAncestors: Bool = false) {
        followsAncestorMotion = followsAncestors
        followsAncestorOpacity = followsAncestors
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.masksToBounds = false
        setContent(content)
    }

    func setContent(_ content: NSView?) {
        subviews.forEach { $0.removeFromSuperview() }
        guard let content else {
            return
        }
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

final class AIFloatingAvatarHost: LoomHostedLayer {
    let layer = CALayer()

    init() {
        layer.cornerRadius = AIFloatingBubbleView.avatarSize / 2
        layer.masksToBounds = true
    }

    func set(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        if layer.contentsScale != scale {
            layer.contentsScale = scale
        }
    }
}

final class AIFloatingDuckHost: LoomHostedLayer {
    let layer: CALayer
    private let duck: AIDuckRigLayer
    private weak var view: NSView?

    init(duck: AIDuckRigLayer) {
        self.duck = duck
        self.layer = duck
    }

    func hosted(in view: NSView?) {
        self.view = view
        refresh()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        refresh()
    }

    func refresh() {
        let window = view?.window
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        duck.contentsScale = window?.backingScaleFactor ?? 2
        duck.displayColorSpace = window?.colorSpace?.cgColorSpace
        CATransaction.commit()
    }
}

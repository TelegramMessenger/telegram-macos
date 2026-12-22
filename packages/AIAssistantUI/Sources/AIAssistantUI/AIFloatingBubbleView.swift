import Cocoa
import LoomAppKit; import FoundationUtils
import TelegramContext
import TelegramTheme
import SwiftSignalKit
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import NeuralActivityViews

final class AIFloatingBubbleView {
    static let size = NSSize(width: 56, height: 56)
    static let avatarSize: CGFloat = 40
    static let duckSize: CGFloat = 121
    static let duckBodyRadius: CGFloat = 26
    private static let canvasInset: CGFloat = 33

    static var usesDuck: Bool {
        return AIDuckRigStore.shared.isDrawing
    }

    private var screen: LoomEmbeddedScreen?
    var content: LoomView? { screen?.view }
    var frame = NSRect(origin: .zero, size: AIFloatingBubbleView.size) {
        didSet {
            guard frame != oldValue else { return }
            content?.frame = frame.insetBy(dx: -AIFloatingBubbleView.canvasInset, dy: -AIFloatingBubbleView.canvasInset)
        }
    }
    private let source = AIFloatingBubbleSource()
    private(set) var avatarImage: CGImage?
    private var mark: CGImage?
    private let avatarHost = AIFloatingAvatarHost()
    private let duck: AIDuckRig
    private let duckHost: AIFloatingDuckHost
    private let frost: AIDuckFrost
    private var busy: AIAssistantActivityLayer?
    private var busyGeneration = 0
    private var finishing = false
    private var duckUsesTools = false
    private var duckOnline = true
    private(set) var isBusy = false
    var eagerness: Int { source.snapshot.eagerness }
    private(set) var duckSkin = AIDuckSkin.current

    var onPress: ((NSEvent) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var passesThrough: (() -> Bool)?
    var onDrag: ((NSEvent) -> Void)?
    var onRelease: ((NSEvent) -> Void)?
    var onAccessibilityPress: (() -> Void)?
    var onAccessibilityMenu: (() -> Void)?
    var onAttach: (() -> Void)?
    private var drawingObserver: NSObjectProtocol?

    init() {
        let duck = AIDuckRig()
        let side = AIFloatingBubbleView.duckSize
        let frost = AIDuckFrost(size: CGSize(width: side, height: side))
        self.duck = duck
        self.duckHost = AIFloatingDuckHost(duck: duck)
        self.frost = frost
        frost.onChange = { [weak self] in
            guard let self else {
                return
            }
            let name = self.frost.imageName
            self.source.update { $0.frost = name }
        }
        applyDuckMode()
        drawingObserver = NotificationCenter.default.addObserver(forName: AIDuckRigStore.drawingChanged, object: nil, queue: nil) { [weak self] _ in
            self?.applyDuckMode()
        }
    }

    deinit {
        drawingObserver.map(NotificationCenter.default.removeObserver)
    }

    var isAttached: Bool {
        content?.superview != nil
    }

    var pivot: CGPoint {
        guard let content, let layer = content.layer else { return .zero }
        return CGPoint(x: content.bounds.midX - layer.anchorPoint.x * content.bounds.width, y: content.bounds.midY - layer.anchorPoint.y * content.bounds.height)
    }

    func attached() {
        refreshLayout()
        onAttach?()
    }

    func deform(_ shape: (angle: CGFloat, along: CGFloat, across: CGFloat)) {
        let pivot = self.pivot
        let transform = CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
            .concatenating(CGAffineTransform(rotationAngle: -shape.angle))
            .concatenating(CGAffineTransform(scaleX: shape.along, y: shape.across))
            .concatenating(CGAffineTransform(rotationAngle: shape.angle))
            .concatenating(CGAffineTransform(translationX: pivot.x, y: pivot.y))
        content?.layer?.sublayerTransform = CATransform3DMakeAffineTransform(transform)
    }

    func install(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return
        }
        install(environment: environment, account: context as AnyObject, images: (context as? LoomUIContextProviding)?.loomImages)
    }

    func install(environment: LoomUIEnvironment, account: AnyObject?, images: LoomImageSource?) {
        guard screen == nil else {
            return
        }
        let canvas = AIFloatingBubbleView.canvasInset
        let frame = self.frame.insetBy(dx: -canvas, dy: -canvas)
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "ai.floating.bubble", bundle: .module),
            environment: environment,
            account: account,
            frame: frame,
            state: ["bubble": source.encoded],
            images: AIDuckImages(prefix: AIDuckFrost.imagePrefix, image: { [weak frost] in frost?.image(named: $0) }, fallback: images),
            layers: { [weak self] element in
                self?.hostedLayer(named: element.style.image)
            },
            prefetchImages: false
        ) else {
            return
        }
        source.onChange = { [weak screen] value in screen?.view.runtime.set("bubble", value) }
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
        let view = screen.view
        view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            view.clipsToBounds = false
        }
        view.identifier = .init("floatingAboveModals")
        view.firstMouse = { event in (event?.window as? Window)?.acceptFirstMouse ?? true }
        view.hostHitTest = { [weak self, weak view] point, _ in
            self?.takesPointer(at: point) == true ? view : nil
        }
        view.onHostPrimaryPointer = { [weak self] event, _ in
            self?.pointer(event) ?? false
        }
        view.onHostSecondaryPointer = { [weak self] event, _ in
            self?.onRightClick?(event)
            return true
        }
        self.screen = screen
    }

    private func pointer(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            onPress?(event)
        case .leftMouseDragged:
            onDrag?(event)
        case .leftMouseUp:
            onRelease?(event)
        default:
            return false
        }
        return true
    }

    private func takesPointer(at point: NSPoint) -> Bool {
        if passesThrough?() == true {
            return false
        }
        if AIFloatingBubbleView.usesDuck {
            let dx = point.x - frame.midX
            let dy = point.y - frame.midY
            let reach = AIFloatingBubbleView.duckSize * 0.42
            if dx * dx + dy * dy <= reach * reach {
                return true
            }
        }
        return frame.contains(point)
    }

    private func hostedLayer(named name: String) -> LoomHostedLayer? {
        switch name {
        case "bubble.avatar":
            return avatarHost
        case "bubble.duck":
            return duckHost
        case "bubble.busy:\(busyGeneration)":
            return busy
        default:
            return nil
        }
    }

    func applyDuckMode() {
        let duckMode = AIFloatingBubbleView.usesDuck
        if !duckMode {
            AIDuckRigStore.shared.probe(duckSkin.style(online: duckOnline).style)
        }
        duck.layer.isHidden = !duckMode
        frost.isHidden = !duckMode || frost.isHidden
        source.update { $0.duck = duckMode }
        updateFace(animated: false)
        refreshLayout()
    }

    func apply(theme: PresentationTheme) {
        let color = (theme as? TelegramPresentationTheme)?.colors.text ?? .labelColor
        if #available(macOS 11.0, *), let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 22, weight: .semibold)) {
            mark = symbol.precomposed(color, flipVertical: false)
        }
        refreshLayout()
    }

    func setDeforming(_ value: Bool) {
        guard value != source.snapshot.deform, !AIFloatingBubbleView.usesDuck else {
            return
        }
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
        guard busy == nil, !AIFloatingBubbleView.usesDuck else {
            return
        }
        busy = AIAssistantActivityLayer(image: avatarImage)
        busyGeneration += 1
        let slot = busyGeneration
        source.update {
            $0.busyHold = false
            $0.busySlot = slot
        }
    }

    private func dropBusy() {
        busy = nil
        source.update {
            $0.busyHold = false
            $0.busySlot = 0
        }
    }

    private func finishBusy() {
        guard let indicator = busy else {
            return
        }
        let mark: CGImage? = avatarImage == nil ? self.mark : nil
        let generation = busyGeneration
        finishing = true
        indicator.finish(mark: mark, markSize: mark?.backingSize ?? .zero) { [weak self] in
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
        let turns = animated && !AIDuckRig.reducesMotion()
        duck.setMirrored(value)
        source.update { snapshot in
            snapshot.duckMirrored = value
            if turns {
                snapshot.duckTurn = AIFloatingBubbleSnapshot.DuckTurn(count: snapshot.duckTurn.count + 1, to: value ? -1 : 1)
            }
        }
        guard turns, !frost.isHidden else {
            frost.update(style: duck.duckStyle, pose: duck.duckPose, mirrored: value)
            return
        }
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
        source.update { $0.duckDimmed = dimmed }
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
        guard live != source.snapshot.live else {
            return
        }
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
            live: source.snapshot.live
        )
        source.update { $0.ringInputs = inputs }
    }

    func setUnread(_ count: Int) {
        guard count != source.snapshot.unread else { return }
        source.update { $0.unread = count }
    }

    func setSelected(_ count: Int) {
        guard count != source.snapshot.selected else {
            return
        }
        source.update { $0.selected = count }
    }

    private func refreshLayout() {
        duckHost.refresh()
        if AIFloatingBubbleView.usesDuck {
            frost.update(style: duck.duckStyle, pose: duck.duckPose, mirrored: duck.mirrored)
        }
    }

    func setEagerness(_ level: Int) {
        guard level != eagerness else {
            return
        }
        source.update { $0.eagerness = level }
        updateFace(animated: true)
    }
}

final class AIFloatingAvatarHost: LoomHostedLayer {
    let layer = CALayer()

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
    private let duck: AIDuckRig
    private weak var view: NSView?

    init(duck: AIDuckRig) {
        self.duck = duck
        self.layer = duck.layer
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
        duck.layer.contentsScale = window?.backingScaleFactor ?? 2
        duck.displayColorSpace = window?.colorSpace?.cgColorSpace
        duck.layout()
        CATransaction.commit()
    }
}

struct AIFloatingBubbleSnapshot: Equatable, Encodable {
    struct FaceInputs: Equatable, Encodable { var duck = false, eagerness = 0, hasAvatar = false, busy = false, finishing = false, hasBusyIndicator = false, animated = true }
    struct DuckTurn: Equatable, Encodable { var count = 0, to = 1 }
    struct RingInputs: Equatable, Encodable { var duck = false, busy = false, hasBusyIndicator = false, live = false }
    var duck = false, deform = false, faceInputs = FaceInputs(), eagerness = 0, ringInputs = RingInputs(), live = false
    var unread = 0, selected = 0, busyHold = false, busySlot = 0, duckDimmed = false, duckMirrored = false, duckTurn = DuckTurn(), frost = ""
}

final class AIFloatingBubbleSource {
    private(set) var snapshot = AIFloatingBubbleSnapshot()
    var onChange: ((Value) -> Void)?
    var encoded: Value { (try? LoomValueEncoder.encode(snapshot)) ?? .null }
    func update(_ change: (inout AIFloatingBubbleSnapshot) -> Void) {
        var next = snapshot
        change(&next)
        guard next != snapshot else { return }
        snapshot = next
        onChange?(encoded)
    }
}

final class AIDuckBubbleCore: LoomHostedLayer {
    private static let color = NSColor(srgbRed: 0.62, green: 0.8, blue: 1, alpha: 1)
    private let surface = ChatNeuralActivitySurface()
    private weak var view: NSView?
    var layer: CALayer { surface.layer }

    func hosted(in view: NSView?) {
        self.view = view
        surface.setPlaying(view?.window != nil, in: view?.window)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        surface.update(size: size, scale: scale, color: Self.color, space: view?.window?.colorSpace?.cgColorSpace ?? space)
    }
}

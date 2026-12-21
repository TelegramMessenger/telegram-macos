import Cocoa
import CurrencyFormat
import InputDataUI
import LoomCore
import Localization
import LoomUI
import SceneEffects
import SwiftSignalKit
import LoomAppKit; import FoundationUtils

#if arch(arm64)
private let walletChatCardDiamondCanvas: CGFloat = 64
#else
private let walletChatCardGramAnimationSide: CGFloat = 48
#endif

private final class WalletChatCardMediaControl: LoomNativeSnapshotControl {
    let view: NSView
    #if arch(arm64)
    private var snapshot: LoomElementSnapshot?
    weak var diamond: InteractiveDiamondView?
    #endif

    init(view: NSView) { self.view = view }

    var followsAncestorOpacity: Bool { true }
    var drawsOutsideFrame: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        #if arch(arm64)
        guard let diamond, case let .record(state) = element.style.embedState, let width = state["width"]?.asDouble, let side = state["side"]?.asDouble else { return }
        diamond.update(size: NSMakeSize(side, side), diamondWidth: CGFloat(width), isVisible: state["rendering"]?.isTruthy == true, lightBackground: false, appearance: .cool, expansionStyle: .downward, tapToSpin: true)
        let isInteractive = state["interactive"]?.isTruthy == true
        if diamond.isInteractionEnabled != isInteractive {
            diamond.isInteractionEnabled = isInteractive
        }
        #endif
    }

    func snapshotChanged(_ snapshot: LoomElementSnapshot?) {
        #if arch(arm64)
        self.snapshot = snapshot
        if diamond?.isExpanded == true { updateRefraction() }
        #endif
    }

    #if arch(arm64)
    func updateRefraction() {
        guard let diamond else { return }
        guard diamond.isExpanded, let snapshot, let image = snapshot.image, let texture = walletDiamondRefractionTexture(image) else {
            diamond.updateRefractionSource(nil)
            return
        }
        let rect = snapshot.rect.offsetBy(dx: -diamond.slot.view.bounds.midX, dy: -diamond.slot.view.bounds.midY)
        diamond.updateRefractionSource(InteractiveDiamondView.RefractionSource(texture: texture, uv: SIMD4(0, 0, 1, 1), rect: rect, preservesColors: true))
    }
    #endif
}

@available(macOS 10.15, *)
public final class WalletChatCardView {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.chatCard", bundle: .module).bundledDocument()

    public var onDiamondLanding: ((CGFloat) -> Void)?
    public var onArrivalInterrupted: (() -> Void)?

    public let view: LoomView
    private let showsCard: Bool
    private var shimmerCompletion: (() -> Void)?
    private var arrivalStartTime: CFTimeInterval?
    #if arch(arm64)
    private var gramDiamondView = InteractiveDiamondView(frame: NSMakeRect(0, 0, walletChatCardDiamondCanvas, walletChatCardDiamondCanvas))
    private weak var diamondControl: WalletChatCardMediaControl?
    #else
    private let gramAnimationView = LottiePlayerView(frame: NSMakeRect(0, 0, walletChatCardGramAnimationSide, walletChatCardGramAnimationSide))
    private var didStartAnimation = false
    private var isGramAnimationLooping = false
    private let gramAnimationStateDisposable = MetaDisposable()
    #endif

    public init(frame: NSRect) {
        let document = WalletCardAssets.shadersRegistered ? Self.document : nil
        showsCard = document != nil
        view = LoomView(document: document ?? Document(nodes: [Node(kind: .group)]), context: LoomUIContext(theme: LoomTheme.light, localize: _NSLocalizedString), frame: frame, trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.setAccessibilityElement(false)
        #if arch(arm64)
        installDiamond()
        #else
        gramAnimationView.isEventLess = true
        #endif
        guard showsCard else { return }
        view.runtime.libraries = LoomLibraries.standard
        view.media = { [weak self] element, _ in
            guard let self, element.kind == .media, element.style.image == "wallet.chatCard.diamond" else { return nil }
            #if arch(arm64)
            let control = WalletChatCardMediaControl(view: self.gramDiamondView.slot.view)
            control.diamond = self.gramDiamondView
            self.diamondControl = control
            return control
            #else
            return WalletChatCardMediaControl(view: self.gramAnimationView)
            #endif
        }
        view.onEmit = { [weak self] name, arguments in
            self?.handleEvent(name, arguments)
        }
        view.onFrameSizeChange = { [weak self] _, _ in
            self?.layout()
        }
        view.onWindowChange = { [weak self] _ in
            self?.windowChanged()
        }
        #if !arch(arm64)
        view.runtime.set("diamond", .bool(false))
        #endif
        layout()
        view.updateNow()
    }

    #if !arch(arm64)
    deinit {
        gramAnimationStateDisposable.dispose()
    }
    #endif

    private func set(_ values: [String: Value]) {
        let runtime = view.runtime
        var changed = false
        for (name, value) in values {
            if let slot = runtime.document.slot(named: name), runtime.set(slot: slot, value) {
                changed = true
            }
        }
        if changed {
            view.updateNow()
        }
    }

    private func send(_ name: String, _ arguments: [Value] = []) {
        view.handle(name, arguments)
    }

    private func handleEvent(_ name: String, _ arguments: [Value]) {
        if name == "shimmerEnded" {
            let completion = shimmerCompletion
            shimmerCompletion = nil
            completion?()
        }
        #if arch(arm64)
        if name == "pushDiamond", view.window != nil, let strength = arguments.first?.asDouble {
            gramDiamondView.pushFromBelow(strength: Float(strength))
        }
        if name == "spinDiamond", arguments.count == 2, let velocity = arguments[0].asDouble, let decay = arguments[1].asDouble {
            gramDiamondView.spin(Float(velocity), decay: Float(decay))
        }
        #endif
    }

    private var isArriving: Bool {
        return (view.runtime.value(of: "arrival")?.asDouble ?? -1) >= 0
    }

    public func update(amount: Int64, isIncoming: Bool, name: String, address: String) {
        send("amount", [.string(String(amount)), .string(walletDecimalSeparator), .string(walletGroupingSeparator)])
        set([
            "incoming": .bool(isIncoming),
            "name": .string(name),
            "address": .string(address),
            "reduceMotion": .bool(Platform.current.accessibility.reduceMotion),
        ])
    }

    private func layout() {
        let size = view.frame.size
        guard size.width > 0, size.height > 0 else { return }
        set(["size": .list([.double(Double(size.width)), .double(Double(size.height))]), "scale": .double(Double(view.window?.backingScaleFactor ?? System.backingScale))])
    }

    private func windowChanged() {
        layout()
        #if !arch(arm64)
        startAnimationIfNeeded()
        #endif
    }


    #if arch(arm64)
    private func installDiamond() {
        gramDiamondView.onExpansionChanged = { [weak self] isExpanded in
            guard let self else { return }
            if isExpanded, self.isArriving {
                self.onArrivalInterrupted?()
            }
            self.send("expanded", [.bool(isExpanded)])
            self.diamondControl?.updateRefraction()
        }
        gramDiamondView.onMotionUpdated = { [weak self] state in
            self?.updateBackgroundMotion(state)
        }
        gramDiamondView.onLanding = { [weak self] power in
            self?.onDiamondLanding?(power)
        }
    }

    private func updateBackgroundMotion(_ state: InteractiveDiamondView.MotionState?) {
        guard let state, view.window != nil else {
            send("motionStopped")
            return
        }
        send("motion", [.double(Double(state.rotation)), .double(state.time), .double(Double(state.transferEnergy ?? 0)), .bool(state.transferEnergy != nil)])
    }

    public func updateTransferState(isSending: Bool, isPending: Bool, animateCompletion: Bool) {
        send("transferState", [.bool(isSending), .bool(isPending), .bool(animateCompletion)])
        gramDiamondView.updateTransferState(isSending: isSending, animateCompletion: animateCompletion)
    }

    public func resetTransferState() {
        send("resetTransfer")
        gramDiamondView.updateTransferState(isSending: false, animateCompletion: false)
    }

    public func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool) {
        send("awaitFlight", [.bool(awaiting), .bool(animated)])
        if awaiting {
            gramDiamondView.updateTransferState(isSending: false, animateCompletion: false)
        }
    }

    public func setCovered(_ covered: Bool) {
        set(["covered": .bool(covered)])
    }

    public func transferDiamondTarget() -> (center: NSPoint, left: NSPoint, right: NSPoint)? {
        guard view.window != nil, view.bounds.width > 0, let diamondWidth = view.runtime.value(of: "diamondWidth")?.asDouble.map({ CGFloat($0) }) else { return nil }
        let center = NSMakePoint(gramDiamondView.slot.view.bounds.midX, gramDiamondView.slot.view.bounds.midY)
        let left = NSMakePoint(center.x - diamondWidth / 2, center.y)
        let right = NSMakePoint(center.x + diamondWidth / 2, center.y)
        return (gramDiamondView.slot.view.convert(center, to: nil), gramDiamondView.slot.view.convert(left, to: nil), gramDiamondView.slot.view.convert(right, to: nil))
    }

    public func acceptTransferDiamond(_ diamond: InteractiveDiamondView) {
        gramDiamondView.onMotionUpdated = nil
        gramDiamondView.isRenderingEnabled = false
        gramDiamondView.slot.view.removeFromSuperview()
        gramDiamondView = diamond
        diamond.slot.view.alphaValue = 1
        diamond.slot.view.isHidden = false
        installDiamond()
        send("awaitFlight", [.bool(false), .bool(false)])
        send("replaceDiamond")
        send("transferState", [.bool(true), .bool(view.runtime.value(of: "pending")?.isTruthy == true), .bool(false)])
        diamond.updateTransferState(isSending: true, animateCompletion: false)
        send("diamondArrived")
    }
    #else
    private func startAnimationIfNeeded() {
        guard view.window != nil, !didStartAnimation else { return }
        guard let url = Bundle.module.url(forResource: "GramDiamondLight", withExtension: "tgs"), let data = try? Data(contentsOf: url) else { return }
        didStartAnimation = true
        let size = NSMakeSize(walletChatCardGramAnimationSide, walletChatCardGramAnimationSide)
        gramAnimationView.set(LottieAnimation(compressed: data, key: .init(key: .bundle("GramDiamondLight"), size: size), cachePurpose: .temporaryLZ4(.thumb), playPolicy: .onceEnd, maximumFps: 60))
        gramAnimationStateDisposable.set((gramAnimationView.state |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, state == .finished, self.isGramAnimationLooping else { return }
            self.gramAnimationView.playAgain()
        }))
    }

    public func updateTransferState(isSending: Bool, isPending: Bool, animateCompletion: Bool) {
        isGramAnimationLooping = isSending
        if isSending, gramAnimationView.currentState == .finished {
            gramAnimationView.playAgain()
        }
    }

    public func resetTransferState() {
        isGramAnimationLooping = false
    }

    public func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool) {
    }

    public func setCovered(_ covered: Bool) {
    }

    public func transferDiamondTarget() -> (center: NSPoint, left: NSPoint, right: NSPoint)? {
        return nil
    }

    public func acceptTransferDiamond(_ diamond: InteractiveDiamondView) {
    }
    #endif

    public var isDiamondExpanded: Bool {
        #if arch(arm64)
        return gramDiamondView.isExpanded
        #else
        return false
        #endif
    }

    private var landingTime: Double {
        view.runtime.value(of: "landingTime")?.asDouble ?? 0
    }

    public func prepareIncomingTransferAnimation() {
        send("prepareArrival")
    }

    @discardableResult
    public func updateIncomingTransferAnimation(startTime: CFTimeInterval, at timestamp: CFTimeInterval) -> Double {
        if arrivalStartTime == nil {
            arrivalStartTime = startTime
            #if arch(arm64)
            gramDiamondView.beginReceivingTransfer(at: startTime, completionDelay: landingTime)
            #endif
        }
        let time = max(0, timestamp - startTime)
        send("arrive", [.double(time)])
        return time - landingTime
    }

    public func finishIncomingTransferAnimation() {
        guard isArriving else { return }
        arrivalStartTime = nil
        send("arrived")
        #if arch(arm64)
        gramDiamondView.endReceivingTransfer()
        #endif
    }

    public func updateShimmer(visible: Bool, repeating: Bool, animated: Bool, completion: (() -> Void)?) {
        if visible, !repeating {
            shimmerCompletion = completion
        }
        send("setShimmer", [.bool(visible), .bool(repeating), .bool(animated && view.window != nil)])
    }
}

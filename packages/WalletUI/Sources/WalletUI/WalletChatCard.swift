import Foundation
import InputDataUI
import LoomCore
import Localization
import LoomUI
import InteractiveDiamond
import SwiftSignalKit
import PlatformServices; import FoundationUtils

@available(macOS 10.15, *)
public final class WalletChatCardView {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.chatCard", bundle: .module).bundledDocument()

    public var onDiamondLanding: ((CGFloat) -> Void)?
    public var onArrivalInterrupted: (() -> Void)?

    public let view: LoomView
    private let showsCard: Bool
    private var shimmerCompletion: (() -> Void)?
    private var arrivalStartTime: CFTimeInterval?
    private var gramDiamondView = InteractiveDiamondView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))

    public init(frame: CGRect) {
        let document = LoomShaders.isAvailable ? Self.document : nil
        showsCard = document != nil
        view = LoomView(document: document ?? Document(nodes: [Node(kind: .group)]), context: LoomUIContext(theme: LoomTheme.light, localize: _NSLocalizedString), frame: frame, trust: .app, rendersInitially: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.setAccessibilityElement(false)
        guard showsCard else { return }
        view.runtime.libraries = LoomLibraries.standard
        view.hostedLayers = { $0.style.image == "walletGramDiamond" ? WalletLottieLayer() : nil }
        view.media = { [weak self] element, changed in
            guard let self, element.style.image == WalletCardDiamond.name else { return nil }
            self.gramDiamondView.onLanding = { [weak self] in self?.onDiamondLanding?($0) }
            return WalletCardDiamond(self.gramDiamondView, expanded: { [weak self] isExpanded in
                guard let self else { return }
                if isExpanded, self.isArriving { self.onArrivalInterrupted?() }
                self.send("expanded", [.bool(isExpanded)])
            }, changed: changed)
        }
        view.onEmit = { [weak self] name, _ in
            guard let self, name == "shimmerEnded" else { return }
            let completion = self.shimmerCompletion
            self.shimmerCompletion = nil
            completion?()
        }
        view.onFrameSizeChange = { [weak self] _, _ in self?.layout() }
        view.onWindowChange = { [weak self] _ in self?.layout() }
        view.runtime.set("diamond", .bool(WalletCardDiamond.isSupported))
        layout()
        view.updateNow()
    }

    private func send(_ name: String, _ arguments: [Value] = []) {
        view.handle(name, arguments)
    }

    private var isArriving: Bool {
        return (view.runtime.value(of: "arrival")?.asDouble ?? -1) >= 0
    }

    public func update(amount: Int64, isIncoming: Bool, name: String, address: String) {
        send("amount", [.string(String(amount)), .string(walletDecimalSeparator), .string(walletGroupingSeparator)])
        send("party", [.bool(isIncoming), .string(name), .string(address)])
    }

    private func layout() {
        let size = view.frame.size
        guard size.width > 0, size.height > 0 else { return }
        send("resize", [.double(size.width), .double(size.height), .double(Double(view.window?.backingScaleFactor ?? System.backingScale))])
    }

    public func updateTransferState(isSending: Bool, isPending: Bool, animateCompletion: Bool) {
        send("transferState", [.bool(isSending), .bool(isPending), .bool(animateCompletion)])
    }

    public func resetTransferState() {
        send("resetTransfer")
    }

    public func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool) {
        send("awaitFlight", [.bool(awaiting), .bool(animated)])
    }

    public func setCovered(_ covered: Bool) {
        send("cover", [.bool(covered)])
    }

    public func transferDiamondTarget() -> (center: CGPoint, left: CGPoint, right: CGPoint)? {
        guard WalletCardDiamond.isSupported, view.window != nil, view.bounds.width > 0, let width = view.runtime.value(of: "diamondWidth")?.asDouble else { return nil }
        let host = gramDiamondView.slot.view
        func point(_ offset: CGFloat) -> CGPoint { host.convert(CGPoint(x: host.bounds.midX + offset, y: host.bounds.midY), to: nil) }
        return (point(0), point(-width / 2), point(width / 2))
    }

    public func acceptTransferDiamond(_ slot: LoomViewSlot) {
        guard WalletCardDiamond.isSupported, let diamond = slot.owner as? InteractiveDiamondView else { return }
        gramDiamondView.onMotionUpdated = nil
        gramDiamondView.isRenderingEnabled = false
        gramDiamondView.slot.view.removeFromSuperview()
        gramDiamondView = diamond
        diamond.slot.view.alphaValue = 1
        diamond.slot.view.isHidden = false
        send("awaitFlight", [.bool(false), .bool(false)])
        send("replaceDiamond")
        send("transferState", [.bool(true), .bool(view.runtime.value(of: "pending")?.isTruthy == true), .bool(false)])
        send("diamondArrived")
    }

    public var isDiamondExpanded: Bool { gramDiamondView.isExpanded }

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
            gramDiamondView.beginReceivingTransfer(at: startTime, completionDelay: landingTime)
        }
        let time = max(0, timestamp - startTime)
        send("arrive", [.double(time)])
        return time - landingTime
    }

    public func finishIncomingTransferAnimation() {
        guard isArriving else { return }
        arrivalStartTime = nil
        send("arrived")
        gramDiamondView.endReceivingTransfer()
    }

    public func updateShimmer(visible: Bool, repeating: Bool, animated: Bool, completion: (() -> Void)?) {
        if visible, !repeating {
            shimmerCompletion = completion
        }
        send("setShimmer", [.bool(visible), .bool(repeating), .bool(animated && view.window != nil)])
    }
}

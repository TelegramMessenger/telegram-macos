import Foundation
import InputDataUI
import LoomCore
import Localization
import LoomUI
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
        view.onEmit = { [weak self] name, arguments in
            switch name {
            case "shimmerEnded":
                let completion = self?.shimmerCompletion
                self?.shimmerCompletion = nil
                completion?()
            case "diamondLanding": self?.onDiamondLanding?(CGFloat(arguments.first?.asDouble ?? 0))
            case "arrivalInterrupted": self?.onArrivalInterrupted?()
            default: break
            }
        }
        view.onFrameSizeChange = { [weak self] _, _ in self?.layout() }
        view.onWindowChange = { [weak self] _ in self?.layout() }
        view.runtime.set("diamond", .bool(walletDrawsDiamond))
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
        guard walletDrawsDiamond, view.window != nil, let element = view.element(id: "chat_diamond"), let width = view.runtime.value(of: "diamondWidth")?.asDouble else { return nil }
        let rect = view.rect(of: element)
        func point(_ offset: CGFloat) -> CGPoint { view.convert(CGPoint(x: rect.midX + offset, y: rect.midY), to: nil) }
        return (point(0), point(-width / 2), point(width / 2))
    }

    public func acceptTransferDiamond(_ motion: Value) {
        send("diamondArrived", [motion])
    }

    public var isDiamondExpanded: Bool {
        guard case let .record(gem)? = view.runtime.value(of: "gem") else { return false }
        return gem["held"]?.isTruthy == true || gem["spring"]?.asList?.first?.asDouble != 1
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
        }
        let time = max(0, timestamp - startTime)
        send("arrive", [.double(time)])
        return time - landingTime
    }

    public func finishIncomingTransferAnimation() {
        guard isArriving else { return }
        arrivalStartTime = nil
        send("arrived")
    }

    public func updateShimmer(visible: Bool, repeating: Bool, animated: Bool, completion: (() -> Void)?) {
        if visible, !repeating {
            shimmerCompletion = completion
        }
        send("setShimmer", [.bool(visible), .bool(repeating), .bool(animated && view.window != nil)])
    }
}

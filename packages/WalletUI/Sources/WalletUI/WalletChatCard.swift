import ChatCore
import Foundation
import InputDataUI
import LoomCore
import Localization
import LoomUI
import SwiftSignalKit
import PlatformServices; import FoundationUtils

@available(macOS 10.15, *)
public final class WalletChatCardView: ChatWalletCardView {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.chatCard", bundle: .module).bundledDocument()

    public var onDiamondLanding: ((CGFloat) -> Void)?
    public var onArrivalInterrupted: (() -> Void)?

    public let view: LoomView
    private let page: LoomApplicationPage
    private var shimmerCompletion: (() -> Void)?

    public init(frame: CGRect) {
        let document = LoomShaders.isAvailable ? Self.document : nil
        page = LoomApplicationPage(id: nil, document: document ?? Document(nodes: [Node(kind: .group)]),
                                   context: .init(theme: .light, localize: _NSLocalizedString),
                                   initialState: document == nil ? [:] : ["diamond": .bool(walletDrawsDiamond)], frame: frame, trust: .app, mountsPlatformView: false)
        view = page.view
        page.startSources()
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.setAccessibilityElement(false)
        guard document != nil else { return }
        view.hostedLayers = { $0.style.image == "walletGramDiamond" ? WalletLottieLayer() : nil }
        page.onEvent = { [weak self] name, arguments in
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
        layout()
        view.updateNow()
    }

    public func update(amount: Int64, isIncoming: Bool, name: String, address: String) {
        page.handle("amount", [.string(String(amount)), .string(walletDecimalSeparator), .string(walletGroupingSeparator)])
        page.handle("party", [.bool(isIncoming), .string(name), .string(address)])
    }

    private func layout() {
        let size = view.frame.size
        guard size.width > 0, size.height > 0 else { return }
        page.handle("resize", [.double(size.width), .double(size.height), .double(Double(view.window?.backingScaleFactor ?? System.backingScale))])
    }

    public func updateTransferState(isSending: Bool, isPending: Bool, animateCompletion: Bool) {
        page.handle("transferState", [.bool(isSending), .bool(isPending), .bool(animateCompletion)])
    }

    public func resetTransferState() {
        page.handle("resetTransfer")
    }

    public func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool) {
        page.handle("awaitFlight", [.bool(awaiting), .bool(animated)])
    }

    public func setCovered(_ covered: Bool) {
        page.handle("cover", [.bool(covered)])
    }

    public func transferDiamondTarget() -> (center: CGPoint, left: CGPoint, right: CGPoint)? {
        guard walletDrawsDiamond, view.window != nil, let element = view.element(id: "chat_diamond"), let width = view.value(of: "diamondWidth")?.asDouble else { return nil }
        let rect = view.rect(of: element)
        func point(_ offset: CGFloat) -> CGPoint { view.convert(CGPoint(x: rect.midX + offset, y: rect.midY), to: nil) }
        return (point(0), point(-width / 2), point(width / 2))
    }

    public func acceptTransferDiamond(_ motion: Value) {
        page.handle("diamondArrived", [motion])
    }

    public var isDiamondExpanded: Bool {
        guard case let .record(gem)? = view.value(of: "gem") else { return false }
        return gem["held"]?.isTruthy == true || gem["spring"]?.asList?.first?.asDouble != 1
    }

    private var landingTime: Double {
        view.value(of: "landingTime")?.asDouble ?? 0
    }

    public func prepareIncomingTransferAnimation() {
        page.handle("prepareArrival")
    }

    @discardableResult
    public func updateIncomingTransferAnimation(startTime: CFTimeInterval, at timestamp: CFTimeInterval) -> Double {
        let time = max(0, timestamp - startTime)
        page.handle("arrive", [.double(time)])
        return time - landingTime
    }

    public func finishIncomingTransferAnimation() {
        page.handle("arrived")
    }

    public func updateShimmer(visible: Bool, repeating: Bool, animated: Bool, completion: (() -> Void)?) {
        if visible, !repeating {
            shimmerCompletion = completion
        }
        page.handle("setShimmer", [.bool(visible), .bool(repeating), .bool(animated && view.window != nil)])
    }
}

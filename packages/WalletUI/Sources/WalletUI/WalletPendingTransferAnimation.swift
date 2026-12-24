import Foundation; import PlatformServices
import FoundationUtils
import TelegramTheme
import InteractiveDiamond; import SceneEffects
import LoomUI
import LoomCore
import InputDataUI

@available(macOS 10.15, *)
public final class WalletSendTransferAnimationSource {
    public let diamond: InteractiveDiamondView?
    public let scene: PremiumScene?
    public weak var window: PlatformWindow?
    public let center: CGPoint
    public let width: CGFloat

    init(diamond: InteractiveDiamondView?, scene: PremiumScene?, window: PlatformWindow, center: CGPoint, width: CGFloat) {
        self.diamond = diamond
        self.scene = scene
        self.window = window
        self.center = center
        self.width = width
    }

    public private(set) lazy var flightDiamond: InteractiveDiamondView? = diamond ?? scene.map { scene in
        let view = InteractiveDiamondView(frame: (scene.nativeHost as? PlatformHost)?.frame ?? .zero)
        view.update(size: view.mount.frame.size, diamondWidth: width, isVisible: true, lightBackground: true)
        view.prepareForWalletTransfer()
        (scene.nativeHost as? PlatformHost)?.removeFromSuperview()
        return view
    }

    public func discard() {
        diamond?.isRenderingEnabled = false
        diamond?.slot.view.removeFromSuperview()
        (scene?.nativeHost as? PlatformHost)?.removeFromSuperview()
    }

    static func capture(diamond: InteractiveDiamondView, width: CGFloat) -> WalletSendTransferAnimationSource? {
        (diamond.slot.view as? PlatformHost).flatMap { capture($0, diamond: diamond, scene: nil, width: width) }
    }

    static func capture(scene: PremiumScene, width: CGFloat) -> WalletSendTransferAnimationSource? {
        (scene.nativeHost as? PlatformHost).flatMap { capture($0, diamond: nil, scene: scene, width: width) }
    }

    private static func capture(_ view: PlatformHost, diamond: InteractiveDiamondView?, scene: PremiumScene?, width: CGFloat) -> WalletSendTransferAnimationSource? {
        guard let window = view.hostWindow else { return nil }
        let bounds = view.bounds
        let center = view.point(CGPoint(x: bounds.midX, y: bounds.midY), toHost: nil)
        let left = view.point(CGPoint(x: bounds.midX - width * 0.5, y: bounds.midY), toHost: nil)
        let right = view.point(CGPoint(x: bounds.midX + width * 0.5, y: bounds.midY), toHost: nil)
        return WalletSendTransferAnimationSource(diamond: diamond, scene: scene, window: window, center: center, width: hypot(right.x - left.x, right.y - left.y))
    }
}

@available(macOS 10.15, *)
public typealias WalletSendTransferAnimation = (String, WalletSendTransferAnimationSource?) -> Bool

@available(macOS 10.15, *)
final class WalletPendingTransferAnimation {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.transfer.flight", bundle: .module).bundledDocument()

    private weak var home: LoomView?
    private var controls: [String: PremiumScene] = [:]
    private var flights: [String: LoomWindowOverlay] = [:]
    var scene: (Element) -> PremiumScene? = { _ in nil }

    deinit {
        invalidate()
    }

    func attach(_ home: LoomView) {
        self.home = home
    }

    func place(_ id: String) -> String {
        if let overlay = flights[id], !overlay.isClosed { return "flying" }
        guard let home, home.window != nil, home.element(id: "transferSlot:" + id) != nil else { return "" }
        return "shown"
    }

    func rowControl(_ id: String, _ element: Element) -> LoomNativeControl? {
        guard place(id) != "flying" else { return nil }
        let control = controls[id] ?? scene(element)
        controls[id] = control
        return control
    }

    func launch(_ id: String, _ source: WalletSendTransferAnimationSource, at now: TimeInterval) -> Bool {
        guard let home, let window = source.window, window === home.window, let document = Self.document else { return false }
        let carried = source.scene
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard let control = carried ?? self?.scene(element) else { return nil }
            control.onEvent = { [weak self] event in
                if event == "landed" { self?.land(id) }
            }
            self?.controls[id] = control
            return control
        }
        guard let overlay = home.presentWindowOverlay(document, media: media) else { return false }
        flights[id]?.close()
        home.releaseNativeControl(id: "transfer:" + id)?.view.removeFromSuperview()
        flights[id] = overlay
        overlay.view.onEmit = { [weak self] event, _ in
            if event == "cancelled" { self?.cancel(id) }
        }
        let origin = overlay.view.convert(source.center, from: nil)
        overlay.view.runtime.set("flight", .record(["x": .double(Double(origin.x)), "y": .double(Double(origin.y)), "width": .double(Double(source.width)), "since": .double(now)]))
        track()
        overlay.view.updateNow()
        if carried == nil { source.discard() }
        return true
    }

    func track() {
        for (id, overlay) in flights {
            guard !overlay.isClosed, let home = overlay.presenter, let slot = overlay.rect(ofElement: "transferSlot:" + id, in: home) else { continue }
            overlay.view.runtime.set("target", .record(["x": .double(Double(slot.midX)), "y": .double(Double(slot.midY)), "width": .double(Double(slot.width))]))
        }
    }

    private func land(_ id: String) {
        guard let overlay = flights[id], let home = overlay.presenter, home.element(id: "transfer:" + id) != nil else {
            cancel(id)
            return
        }
        flights[id] = nil
        overlay.handOff(elementId: "diamond", to: home, elementId: "transfer:" + id)
        overlay.close()
        _ = home.handle("transferLanded", [.string(id)])
    }

    func cancel(_ id: String) {
        guard let overlay = flights.removeValue(forKey: id) else { return }
        controls[id] = nil
        overlay.close()
        _ = home?.handle("transferCancelled", [.string(id)])
    }

    func end(_ id: String) {
        controls.removeValue(forKey: id)?.handle(event: "rest", arguments: [])
        flights.removeValue(forKey: id)?.close()
    }

    func invalidate() {
        for id in Set(controls.keys).union(flights.keys) { end(id) }
    }
}

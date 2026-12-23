import Foundation; import PlatformServices
import FoundationUtils
import TelegramTheme
import SceneEffects
import LoomUI
import InputDataUI

@available(macOS 10.15, *)
public final class WalletSendTransferAnimationSource {
    public let diamond: InteractiveDiamondView
    public weak var window: PlatformWindow?
    public let center: CGPoint
    public let width: CGFloat

    init(diamond: InteractiveDiamondView, window: PlatformWindow, center: CGPoint, width: CGFloat) {
        self.diamond = diamond
        self.window = window
        self.center = center
        self.width = width
    }

    static func capture(diamond: InteractiveDiamondView, width: CGFloat) -> WalletSendTransferAnimationSource? {
        guard let window = diamond.slot.view.window else {
            return nil
        }
        let bounds = diamond.slot.view.bounds
        let center = diamond.slot.view.convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
        let left = diamond.slot.view.convert(CGPoint(x: bounds.midX - width * 0.5, y: bounds.midY), to: nil)
        let right = diamond.slot.view.convert(CGPoint(x: bounds.midX + width * 0.5, y: bounds.midY), to: nil)
        return WalletSendTransferAnimationSource(diamond: diamond, window: window, center: center, width: hypot(right.x - left.x, right.y - left.y))
    }
}

@available(macOS 10.15, *)
public typealias WalletSendTransferAnimation = (String, WalletSendTransferAnimationSource?) -> Bool

@available(macOS 10.15, *)
final class WalletPendingTransferAnimation {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.transfer.flight", bundle: .module).bundledDocument()

    private weak var home: LoomView?
    private var controls: [String: TransferControl] = [:]
    private var flights: [String: LoomWindowOverlay] = [:]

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

    func rowControl(_ id: String) -> TransferControl? {
        guard place(id) != "flying" else { return nil }
        let control = controls[id] ?? attach()
        control.diamond.isRenderingEnabled = true
        controls[id] = control
        return control
    }

    private func attach() -> TransferControl {
        let diamond = InteractiveDiamondView(frame: CGRect(x: 0, y: 0, width: 150, height: 150))
        diamond.update(size: CGSize(width: 150, height: 150), diamondWidth: 34, isVisible: false, lightBackground: !theme.colors.isDark)
        diamond.prepareForWalletTransfer()
        return TransferControl(diamond: diamond)
    }

    func launch(_ id: String, _ source: WalletSendTransferAnimationSource, at now: TimeInterval) -> Bool {
        guard let home, let window = source.window, window === home.window, let document = Self.document else { return false }
        let control = TransferControl(diamond: source.diamond)
        guard let overlay = home.presentWindowOverlay(document, media: { _, _ in control }) else { return false }
        flights[id]?.close()
        home.releaseNativeControl(id: "transfer:" + id)?.view.removeFromSuperview()
        controls[id]?.diamond.isRenderingEnabled = false
        control.landed = { [weak self] in self?.land(id) }
        controls[id] = control
        flights[id] = overlay
        overlay.view.onEmit = { [weak self] event, _ in
            if event == "cancelled" { self?.cancel(id) }
        }
        let origin = overlay.view.convert(source.center, from: nil)
        overlay.view.runtime.set("flight", .record(["x": .double(Double(origin.x)), "y": .double(Double(origin.y)), "width": .double(Double(source.width)), "since": .double(now)]))
        track()
        overlay.view.updateNow()
        source.diamond.isRenderingEnabled = true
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
        controls[id]?.diamond.isRenderingEnabled = false
        overlay.close()
        _ = home?.handle("transferCancelled", [.string(id)])
    }

    func end(_ id: String) {
        controls.removeValue(forKey: id)?.diamond.isRenderingEnabled = false
        flights.removeValue(forKey: id)?.close()
    }

    func invalidate() {
        for id in Set(controls.keys).union(flights.keys) { end(id) }
    }
}

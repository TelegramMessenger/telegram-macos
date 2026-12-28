import Foundation; import PlatformServices
import FoundationUtils
import TelegramTheme
import SceneEffects
import LoomUI
import LoomCore
import InputDataUI

@available(macOS 10.15, *)
public typealias WalletSendTransferAnimation = (String, DiamondFlight?) -> Bool

@available(macOS 10.15, *)
final class WalletPendingTransferAnimation {
    private static let document = try? LoomScreenSource.bundled(id: "wallet.transfer.flight", bundle: .module).bundledDocument()

    private weak var home: LoomView?
    private var controls: [String: PremiumScene] = [:]
    private var flights: [String: LoomWindowOverlay] = [:]
    var scene: (any LoomMediaSlot) -> PremiumScene? = { _ in nil }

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

    func rowControl(_ id: String, _ element: any LoomMediaSlot) -> LoomNativeControl? {
        guard place(id) != "flying" else { return nil }
        let control = controls[id] ?? scene(element)
        controls[id] = control
        return control
    }

    func launch(_ id: String, _ source: DiamondFlight, at now: TimeInterval) -> Bool {
        guard let home, let window = source.window, window === home.window, let document = Self.document else { return false }
        let control = source.scene
        let media: LoomNativeControlFactory = { [weak self] _, _ in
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
        overlay.view.set("flight", .record(["x": .double(Double(origin.x)), "y": .double(Double(origin.y)), "width": .double(Double(source.width)), "since": .double(now)]))
        track()
        overlay.view.updateNow()
        return true
    }

    func track() {
        for (id, overlay) in flights {
            guard !overlay.isClosed, let home = overlay.presenter, let slot = overlay.rect(ofElement: "transferSlot:" + id, in: home) else { continue }
            overlay.view.set("target", .record(["x": .double(Double(slot.midX)), "y": .double(Double(slot.midY)), "width": .double(Double(slot.width))]))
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

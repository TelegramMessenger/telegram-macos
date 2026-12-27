import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import PlatformServices

public final class MainShellOverlay {
    private let screen: LoomScreenController
    private var skinObserver: PlatformObservation?
    public let view: LoomHostView
    public private(set) var metrics: Value = .null
    public var changed: (() -> Void)?

    public init?(context: any AccountContextProtocol, id: String, hitTarget: String) {
        guard let screen = LoomScreens.controller(id, context: context) as? LoomScreenController,
              let view = screen.view as? LoomHostView, let loom = screen.loomView else { return nil }
        self.screen = screen
        self.view = view
        screen.isEmbeddedPage = true
        view.isEventLess = true
        if id == "main.connecting" { loom.pausesWhenInactive = true }
        loom.allowsHitTest = { [weak loom] point in
            guard let loom, let target = loom.element(id: hitTarget) else { return false }
            return loom.rect(of: target).contains(point)
        }
        if id == "main.update" {
            let skin = { [weak screen] in _ = screen?.handle("skin", [LoomSkinHost.styles(screen: id) ? LoomSkinHost.chatTokens : .record(LoomRecord())]) }
            skin()
            skinObserver = NotificationCenter.default.observe([LoomSkinHost.changed], skin)
            loom.onWindowChange = { [weak screen] _ in screen?.set("smoothText", .bool(screen?.view.backingScaleFactor == 1)) }
            screen.set("smoothText", .bool(view.backingScaleFactor == 1))
        }
        screen.onEvent = { [weak self] _, _ in self?.refresh() }
        screen.onStateUpdate = { [weak self] in self?.refresh() }
        refresh()
    }

    public func updateLayout(compact: Bool, parentSize: NSSize) {
        screen.handle("layout", [.bool(compact), .double(Double(parentSize.width))])
        refresh()
    }

    private func refresh() {
        let state = screen.currentState
        let next: Value = state["visible"]?.isTruthy == true ? state["bar"] ?? .bool(true) : .null
        guard metrics != next else { return }
        metrics = next
        changed?()
    }
}

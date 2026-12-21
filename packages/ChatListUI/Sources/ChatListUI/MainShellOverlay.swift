import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import LoomAppKit

public final class MainShellOverlay {
    private let screen: LoomScreenController
    private var skinObserver: NSObjectProtocol?
    public let view: View
    public private(set) var metrics: Value = .null
    public var changed: (() -> Void)?

    public init?(context: any AccountContextProtocol, id: String, hitTarget: String) {
        guard let screen = LoomScreens.controller(id, context: context) as? LoomScreenController,
              let view = screen.view as? View, let loom = screen.loomView else { return nil }
        self.screen = screen
        self.view = view
        screen.isEmbeddedPage = true
        view.isEventLess = true
        loom.allowsHitTest = { [weak loom] point in
            guard let loom, let target = loom.element(id: hitTarget) else { return false }
            return loom.rect(of: target).contains(point)
        }
        if id == "main.update" {
            let skin = { [weak screen] in
                let tokens = LoomSkinHost.styles(screen: id) ? LoomSkinHost.chat?.tokens : nil
                _ = screen?.handle("skin", [tokens ?? .record(LoomRecord())])
            }
            skin()
            skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: .main) { _ in skin() }
            loom.onWindowChange = { [weak screen] _ in screen?.set("smoothText", .bool(screen?.view.backingScaleFactor == 1)) }
            screen.set("smoothText", .bool(view.backingScaleFactor == 1))
        }
        screen.onStateUpdate = { [weak self] in self?.refresh() }
        refresh()
    }

    deinit {
        if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) }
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

public func makeMainShell(context: any AccountContextProtocol, media: @escaping LoomNativeControlFactory) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "main.shell", bundle: .module), environment: environment, account: context,
                            state: ["mounted": true, "radius": 0], media: media) as? LoomScreenController
}

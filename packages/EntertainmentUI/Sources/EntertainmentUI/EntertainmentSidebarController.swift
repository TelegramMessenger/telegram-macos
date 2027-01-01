import Foundation
import InputDataUI
import LoomUI
import LoomApp
import TelegramContext

private final class EntertainmentSidebarPicker: LoomScreenLibrary {
    private let entertainment: LoomScreenHost

    lazy var slot = LoomViewSlot(entertainment.view)

    init(entertainment: LoomScreenHost) { self.entertainment = entertainment }

    func bind(_ screen: inout LoomScreenConfiguration) {
        if #available(macOS 26.0, *) { screen.state["macOS26"] = true } else { screen.state["macOS26"] = false }
        screen.media = { [weak self] element, _ in element.style.image == "entertainment:picker" ? self?.slot : nil }
    }

    func attach(_ screen: LoomScreenController) {
        screen.onEvent = { [weak screen, weak entertainment] event, args in
            guard let screen, let entertainment else { return }
            let animated = args.first?.isTruthy ?? false
            switch event {
            case "prepare":
                entertainment.popover?.close(animated: false)
                EntertainmentPanel.binding(entertainment)?.setDocked(willFloat: { [weak screen] in screen?.handle("pickerWillFloat") })
            case "willAppear": entertainment.viewWillAppear(animated)
            case "didAppear": entertainment.viewDidAppear(animated)
            case "willDisappear": entertainment.viewWillDisappear(animated)
            case "didDisappear":
                EntertainmentPanel.binding(entertainment)?.setDocked(willFloat: nil)
                entertainment.viewDidDisappear(animated)
                screen.platformView?.releaseNative(id: "picker")?.removeFromSuperview()
            default: break
            }
        }
    }
}

public final class EntertainmentSidebarPane: LoomSplitPane {
    private static let geometry = EntertainmentPanel.geometry()
    public static let paneWidth: CGFloat = geometry?.sidebarWidth ?? 0
    private let screen: LoomScreenController

    public init?(context: any AccountContextProtocol, availabilityChanged: @escaping (Value) -> Void) {
        guard let entertainment = context.bindings.entertainment() as? LoomScreenHost,
              let screen = LoomScreens.controller("entertainment.sidebar", context: context, native: ["picker": EntertainmentSidebarPicker(entertainment: entertainment)]) as? LoomScreenController else { return nil }
        self.screen = screen
        screen.observe("canSendMessages", availabilityChanged)
    }

    public var splitPaneView: LoomPlatformView { screen.view }
    public var splitPaneIsLoaded: Bool { screen.isLoaded() }
    public var splitPaneInsets: NSEdgeInsets {
        guard let value = LoomSkinHost.token("emojiSidebarInset", screen: "entertainment.sidebar") else { return Self.geometry?.sidebarInsets ?? NSEdgeInsets() }
        let inset = CGFloat(value)
        return NSEdgeInsets(top: inset, left: 0, bottom: inset, right: inset)
    }

    public func splitPanePrepare(frame: CGRect) { screen._frameRect = frame }

    public func canShow(inChat chatEligible: Bool) -> Bool {
        screen.loadViewIfNeeded()
        return screen.handle("checkAvailability", [.bool(chatEligible)]) && screen.slotValue("canShow")?.isTruthy == true
    }

    public func splitPaneWillAppear(_ animated: Bool) {
        screen.viewWillAppear(animated)
        screen.handle("paneWillAppear", [.bool(animated)])
        screen.platformView?.updateNow()
        screen.handle("paneMounted", [.bool(animated)])
    }

    public func splitPaneDidAppear(_ animated: Bool) {
        screen.viewDidAppear(animated)
        screen.handle("paneDidAppear", [.bool(animated)])
    }

    public func splitPaneWillDisappear(_ animated: Bool) {
        screen.viewWillDisappear(animated)
        screen.handle("paneWillDisappear", [.bool(animated)])
    }

    public func splitPaneDidDisappear(_ animated: Bool) {
        screen.viewDidDisappear(animated)
        screen.handle("paneDidDisappear", [.bool(animated)])
    }
}

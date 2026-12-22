import QuartzCore
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

private final class EntertainmentSidebarPicker: LoomScreenLibrary {
    private let entertainment: LoomScreenHost
    private weak var host: LoomView?
    private var floatingMask: CALayer?

    lazy var slot = LoomViewSlot(entertainment.view)

    init(entertainment: LoomScreenHost) {
        self.entertainment = entertainment
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        if #available(macOS 26.0, *) { screen.state["macOS26"] = true } else { screen.state["macOS26"] = false }
        screen.media = { [weak self] element, _ in element.style.image == "entertainment:picker" ? self?.slot : nil }
    }

    func attach(_ screen: LoomScreenController) {
        screen.onEvent = { [weak self, weak screen] event, args in
            if let host = screen?.loomView { self?.receive(event, args, host: host) }
        }
    }

    private func receive(_ event: String, _ args: [Value], host: LoomView) {
        let animated = args.first?.isTruthy ?? false
        switch event {
        case "prepare": prepare(for: host)
        case "willAppear": entertainment.viewWillAppear(animated)
        case "didAppear": entertainment.viewDidAppear(animated)
        case "willDisappear": entertainment.viewWillDisappear(animated)
        case "didDisappear": didDisappear(animated)
        default: break
        }
    }

    private func prepare(for host: LoomView) {
        entertainment.popover?.close(animated: false)
        if self.host !== host {
            self.host = host
            floatingMask = entertainment.view.layer?.mask
        }
        EntertainmentPanel.binding(entertainment)?.setDocked(willFloat: { [weak host] in
            host?.handle("pickerWillFloat")
        })
    }

    func didDisappear(_ animated: Bool) {
        EntertainmentPanel.binding(entertainment)?.setDocked(willFloat: nil)
        entertainment.view.layer?.mask = floatingMask
        floatingMask = nil
        host = nil
        entertainment.viewDidDisappear(animated)
    }
}

public final class EntertainmentSidebarPane: LoomSplitPane {
    private static let geometry = EntertainmentPanel.geometry()
    public static let paneWidth: CGFloat = geometry?.sidebarWidth ?? 0
    public let screen: LoomScreenController

    public init?(context: any AccountContextProtocol) {
        guard let entertainment = context.bindings.entertainment() as? LoomScreenHost,
              let screen = LoomScreens.controller("entertainment.sidebar", context: context, native: ["picker": EntertainmentSidebarPicker(entertainment: entertainment)]) as? LoomScreenController else { return nil }
        self.screen = screen
    }

    public var splitPaneSlot: LoomSplitSlot { LoomSplitSlot(screen.view) }
    public var splitPaneIsLoaded: Bool { screen.isLoaded() }
    public var splitPaneInsets: NSEdgeInsets { Self.geometry?.sidebarInsets ?? NSEdgeInsets() }

    public func splitPanePrepare(frame: NSRect) {
        screen._frameRect = frame
    }

    public func canShow(inChat chatEligible: Bool) -> Bool {
        screen.loadViewIfNeeded()
        guard let runtime = screen.loomView?.runtime, runtime.handle("checkAvailability", [.bool(chatEligible)]) else { return false }
        return runtime.value(of: "canShow")?.isTruthy == true
    }

    public func splitPaneWillAppear(_ animated: Bool) {
        screen.viewWillAppear(animated)
        screen.handle("paneWillAppear", [.bool(animated)])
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

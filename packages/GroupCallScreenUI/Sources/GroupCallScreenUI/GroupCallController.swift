import Cocoa
import AppAnalytics
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit

private final class GroupCallLoomScreenController: LoomScreenController {
    weak var session: GroupCallLoomSession?

    override var containerCornerRadius: CGFloat { 0 }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let loomView {
            let onScroll = loomView.onScroll
            loomView.onScroll = { scroll in
                if scroll.style.id == "participants-scroll" {
                    onScroll?(scroll)
                }
            }
        }
        onStateUpdate = { [weak self] in
            self?.updateFloatingContentMeasurements()
            self?.session?.updateControlsAfterLayout()
        }
        updateFloatingContentMeasurements()
    }

    private func updateFloatingContentMeasurements() {
        guard let view = loomView else { return }
        let height = view.element(id: "message-scroll").map { $0.contentSize.height - $0.contentLead } ?? 0
        let messageHeight: Value = height > 0 ? .double(Double(height)) : .null
        if view.runtime.value(of: "messageContentHeight") != messageHeight {
            set("messageContentHeight", messageHeight)
        }
        let tooltipTop = view.element(id: "controls-tooltip").map { Value.double(Double(view.rect(of: $0).minY)) } ?? .null
        if view.runtime.value(of: "controlsTooltipTop") != tooltipTop {
            set("controlsTooltipTop", tooltipTop)
        }
    }
}

public func GroupCallController(_ data: GroupCallUIController.UIData, size: NSSize, window: Window? = nil) -> (controller: ViewController, session: GroupCallLoomSession)? {
    guard let base = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return nil }
    let screenID = "calls.groupcall"
    guard let controller = try? GroupCallLoomScreenController(
        .bundled(id: screenID, bundle: .module),
        environment: GroupCallLoomLibrary.environment(base)
    ) else { return nil }
    let made = GroupCallLoomLibrary.make(data: data, initialSize: size, window: window)
    controller.session = made.session
    let account = data.call.accountContext
    let accountMedia = (account as? LoomUIContextProviding)?.loomMedia
    let screenMedia = made.media
    controller.account = account
    controller.libraries = made.libraries
    controller.media = { element, changed in screenMedia(element, changed) ?? accountMedia?(element, changed) }
    controller.layers = made.layers
    controller.images = made.avatars
    controller.analyticsScreen = AnalyticsScreen(rawValue: controller.meta["analytics"]?.asString ?? screenID)
    controller.bar = .init(height: 0)
    controller.insets = NSEdgeInsets()
    controller._frameRect = NSMakeRect(0, 0, size.width, size.height)
    return (controller, made.session)
}

import Foundation

public final class LoomInnerPage {
    private var current: LoomScreenController?
    public var isOpen: Bool { current != nil }
    public init() {}

    public func open(_ controller: LoomScreenController, animated: Bool) {
        close(animated: animated)
        current = controller
        DispatchQueue.main.async { [weak self, weak controller] in
            guard let controller, self?.current === controller else { return }
            controller.viewDidAppear(animated)
        }
    }

    public func close(animated: Bool) {
        guard let controller = current else { return }
        current = nil
        controller.viewWillDisappear(animated)
        controller.window?.removeAllHandlers(for: controller)
    }
}

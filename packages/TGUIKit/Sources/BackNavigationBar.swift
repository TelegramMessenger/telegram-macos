import Cocoa

open class BackNavigationBar: TextButtonBarView {

    private static let size: CGFloat = 40

    public init(_ controller:ViewController, glassForceAppearance: LiquidGlassAppearance? = nil) {
        let backSettings = controller.backSettings()
        super.init(controller: controller, text: "", style: controller.barPresentation, glassForceAppearance: glassForceAppearance)

        if let image = backSettings.1 {
            set(image: image, for: .Normal)
        }
        set(handler: { [weak self] _ in
            self?.controller?.executeReturn()
        }, for: .Click)

        requestUpdate()
    }

    override var isFitted: Bool {
        return super.isFitted
    }

    public func requestUpdate() {
        guard let controller = self.controller else {
            return
        }
        let backSettings = controller.backSettings()
        set(text: "", for: .Normal)
        button.setAccessibilityLabel(BackNavigationBar.isDefaultBackText(backSettings.0) ? accessibilityBackLabel : backSettings.0)
        if let image = backSettings.1 {
             set(image: image, for: .Normal)
        } else {
            removeImage(for: .Normal)
        }
        style = controller.barPresentation
        needsLayout = true
    }

    private static func isDefaultBackText(_ text: String) -> Bool {
        return text.isEmpty || text == localizedString("Navigation.back")
    }

    private var accessibilityBackLabel: String {
        let back = localizedString("VoiceOver.Common.Back")
        guard let controller = controller, let navigation = controller.navigationController, let index = navigation.stack.firstIndex(where: { $0 === controller }), index > 0 else {
            return back
        }
        let previous = navigation.stack[index - 1]
        let barTitle = previous.isLoaded() ? previous.centerBarView?.text?.string : nil
        let title = (barTitle ?? previous.defaultBarTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != previous.className, !title.contains(".") else {
            return back
        }
        return String(format: localizedString("VoiceOver.Common.BackTo"), title)
    }

    private func refreshAccessibilityBackLabel() {
        guard TGUIKitAccessibility.isEnabled, window != nil, let controller = controller, BackNavigationBar.isDefaultBackText(controller.backSettings().0) else {
            return
        }
        let label = accessibilityBackLabel
        if button.accessibilityLabel() != label {
            button.setAccessibilityLabel(label)
        }
    }

    open override func fit(to maxWidth: CGFloat, transition: ContainedViewLayoutTransition = .immediate) -> CGFloat {
        let size = BackNavigationBar.size
        button.sizeToFit(.zero, NSMakeSize(BackNavigationBar.size, BackNavigationBar.size), thatFit: true, transition: transition)
        return size
    }
    
    open override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        transition.updateFrame(view: button, frame: button.centerFrameY(x: 0))
        button.updateLayout(size: button.frame.size, transition: transition)
    }

    open override func layout() {
        super.layout()
        self.updateLayout(size: frame.size, transition: .immediate)
        refreshAccessibilityBackLabel()
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    required public init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
}

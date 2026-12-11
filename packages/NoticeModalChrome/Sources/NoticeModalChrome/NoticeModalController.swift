import Cocoa
import InputDataUI
import LoomUI
import TelegramTheme
import TGUIKit

final class NoticeHostView: NSView {
    override var isFlipped: Bool { true }

    required override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        center()
    }
}

public final class NoticeModalController: LoomModalController {
    public typealias ThemeUpdate = (_ screen: LoomScreenController, _ theme: PresentationTheme, _ pane: NSSize) -> Void

    private let noticeSize: NSSize
    private let bordered: Bool
    public var themeUpdate: ThemeUpdate?

    public init(_ screen: LoomScreenController, size: NSSize, bordered: Bool) {
        self.noticeSize = size
        self.bordered = bordered
        super.init(screen, size: size)
    }

    public override var background: NSColor { .clear }
    public override var containerBackground: NSColor { .clear }
    public override var contentBelowBackground: Bool { true }
    public override var hasBorder: Bool { bordered }
    public override var redirectMouseAfterClosing: Bool { true }
    public override var shouldCloseAllTheSameModals: Bool { true }
    public override var responderPriority: HandlerPriority { .modal }
    public override var redirectUserInterfaceCalls: Bool { true }
    public override var canBecomeResponder: Bool { false }
    public override func firstResponder() -> NSResponder? { nil }
    public override func becomeFirstResponder() -> Bool? { nil }
    public override func returnKeyAction() -> KeyHandlerResult { .rejected }
    public override func viewClass() -> AnyClass { NoticeHostView.self }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        screen.view.clipsToBounds = false
        screen.view.layer?.masksToBounds = false
        screen.loomView?.clipsToBounds = false
        screen.loomView?.layer?.masksToBounds = false
        modal?.resize(with: noticeSize, animated: false)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        guard isLoaded(), let themeUpdate else { return }
        themeUpdate(screen, theme, view.bounds.size)
    }
}

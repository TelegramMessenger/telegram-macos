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

final class NoticeModalController: LoomModalController {
    typealias ThemeUpdate = (_ screen: LoomScreenController, _ theme: PresentationTheme, _ pane: NSSize) -> Void

    private let noticeSize: NSSize
    private let bordered: Bool
    var themeUpdate: ThemeUpdate?

    init(_ screen: LoomScreenController, size: NSSize, bordered: Bool) {
        self.noticeSize = size
        self.bordered = bordered
        super.init(screen, size: size)
    }

    override var background: NSColor { .clear }
    override var containerBackground: NSColor { .clear }
    override var contentBelowBackground: Bool { true }
    override var hasBorder: Bool { bordered }
    override var redirectMouseAfterClosing: Bool { true }
    override var shouldCloseAllTheSameModals: Bool { true }
    override var responderPriority: HandlerPriority { .modal }
    override var redirectUserInterfaceCalls: Bool { true }
    override var canBecomeResponder: Bool { false }
    override func firstResponder() -> NSResponder? { nil }
    override func becomeFirstResponder() -> Bool? { nil }
    override func returnKeyAction() -> KeyHandlerResult { .rejected }
    override func viewClass() -> AnyClass { NoticeHostView.self }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        screen.view.clipsToBounds = false
        screen.view.layer?.masksToBounds = false
        screen.loomView?.clipsToBounds = false
        screen.loomView?.layer?.masksToBounds = false
        modal?.resize(with: noticeSize, animated: false)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        guard isLoaded(), let themeUpdate else { return }
        themeUpdate(screen, theme, view.bounds.size)
    }
}

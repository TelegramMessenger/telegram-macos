import Cocoa
import TGUIKit
import SwiftSignalKit

final class ChatToasterView: Control {
    private let glass: LiquidGlassView
    private let textView = TextView()
    /// Auto-dismiss timer owned by the view itself, so the view manages its
    /// own lifecycle. Previously a separate `ChatToaster` model held both a
    /// strong reference to the view AND the disposable, which made the
    /// ownership graph harder to reason about and risked retain cycles.
    private let dismissDisposable = MetaDisposable()

    private let horizontalPadding: CGFloat = 18
    private let verticalPadding: CGFloat = 8
    private let minHeight: CGFloat = 36

    required init(frame frameRect: NSRect) {
        self.glass = LiquidGlassView(frame: frameRect.size.bounds, cornerRadius: max(36, frameRect.height) / 2, hasShadow: true, hasBorder: true, tintAlpha: 0.0)
        super.init(frame: frameRect)
        addSubview(glass)
        addSubview(textView)
        textView.isSelectable = false
        textView.userInteractionEnabled = false
        textView.disableBackgroundDrawing = true
        self.layer?.masksToBounds = false
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        dismissDisposable.dispose()
    }

    func update(text: NSAttributedString, maxWidth: CGFloat) {
        let layout = TextViewLayout(text, maximumNumberOfLines: 3, truncationType: .end, alignment: .center)
        layout.measure(width: max(40, maxWidth - horizontalPadding * 2))
        textView.update(layout)
    }

    func scheduleAutoDismiss(after timeout: Double, _ handler: @escaping () -> Void) {
        let signal: Signal<Void, NoError> = .single(Void()) |> delay(timeout, queue: .mainQueue())
        dismissDisposable.set(signal.start(next: handler))
    }

    /// Cancels the auto-dismiss timer without removing the view. Use this
    /// when the parent is replacing the toaster — the view itself is removed
    /// via `performSubviewRemoval` separately.
    func dismissImmediately() {
        dismissDisposable.dispose()
    }

    func contentSize(maxWidth: CGFloat) -> NSSize {
        guard let layout = textView.textLayout else {
            return NSMakeSize(120, minHeight)
        }
        let width = min(maxWidth, layout.layoutSize.width + horizontalPadding * 2)
        let height = max(minHeight, layout.layoutSize.height + verticalPadding * 2)
        return NSMakeSize(width, height)
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        glass.cornerRadius = bounds.height / 2
        textView.center()
    }
}

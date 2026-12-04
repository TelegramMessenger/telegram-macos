import Cocoa
import TGUIKit
import TelegramContext
import TelegramUtils
import SwiftSignalKit
import Localization
import InputDataUI
import LoomCore
import LoomUI

struct WalletHomeGramTipLayout: Equatable {
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
    var arrowX: CGFloat

    static let inset: CGFloat = 10
    static let horizontalPadding: CGFloat = 11
    static let verticalPadding: CGFloat = 6
    static let arrowWidth: CGFloat = 18
    static let arrowHeight: CGFloat = 7
    static let gap: CGFloat = 10
    static let iconDrop: CGFloat = 4

    static func make(cardFrame: NSRect, icon: NSRect, textSize: CGSize) -> WalletHomeGramTipLayout {
        let width = textSize.width + horizontalPadding * 2
        let height = textSize.height + verticalPadding * 2
        let source = icon.offsetBy(dx: 0, dy: iconDrop)
        let x = max(cardFrame.minX + inset, min(source.midX - width / 2, cardFrame.maxX - inset - width))
        let y = source.minY - gap - height
        let arrowX = floor(source.midX - arrowWidth / 2) - x
        return WalletHomeGramTipLayout(x: x, y: y, width: width, height: height, arrowX: arrowX)
    }

    var arrowColor: String {
        let fraction = width > 0 ? max(0, min(1, (arrowX + WalletHomeGramTipLayout.arrowWidth / 2) / width)) : 0
        func channel(_ from: Int, _ to: Int) -> UInt32 {
            return UInt32((Double(from) + Double(to - from) * Double(fraction)).rounded())
        }
        return String(format: "#%02x%02x%02x", channel(0x47, 0x44), channel(0xba, 0xb5), channel(0xfe, 0xff))
    }

    static func presentationLimit(peerId: Int64) -> Int32 {
        return 3 + Int32(abs(peerId) % 3)
    }
}

@available(macOS 10.15, *)
private final class WalletGramTipContainer: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@available(macOS 10.15, *)
final class WalletHomeGramTip {
    private static let document: Document? = try? LoomScreenSource.bundled(id: "wallet.gramTip", bundle: .module).bundledDocument()

    private let context: any AccountContextProtocol
    private let noticeDisposable = MetaDisposable()
    private weak var cardView: WalletCardView?
    private var address = ""
    private var isVisible = false
    private var isPending = false
    private var didPresent = false
    private var invalidated = false
    private var layout: WalletHomeGramTipLayout?
    private var container: WalletGramTipContainer?
    private var loom: LoomView?
    private var eventMonitor: Any?

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    deinit {
        noticeDisposable.dispose()
        removeMonitor()
        container?.removeFromSuperview()
    }

    func invalidate() {
        invalidated = true
        noticeDisposable.set(nil)
        isVisible = false
        dismiss(animated: false)
    }

    func update(cardView: WalletCardView, address: String) {
        guard !invalidated else { return }
        self.cardView = cardView
        if self.address != address {
            self.address = address
            isPending = false
            didPresent = false
            noticeDisposable.set(nil)
            dismiss(animated: false)
        }
        if let container {
            if let parent = cardView.superview, container.superview === parent, let next = makeLayout(cardView, text: L.wallet.gramTooltipDigitalCurrency) {
                if next != layout {
                    layout = next
                    container.frame = Self.frame(next)
                    loom?.runtime.set("tip", Self.record(next, text: L.wallet.gramTooltipDigitalCurrency))
                }
            } else {
                dismiss(animated: false)
            }
        }
        maybePresent()
    }

    func setVisible(_ value: Bool) {
        guard !invalidated else { return }
        isVisible = value
        if value {
            maybePresent()
        } else {
            dismiss(animated: false)
        }
    }

    func dismiss(animated: Bool = true) {
        removeMonitor()
        guard let container else { return }
        let loom = self.loom
        self.container = nil
        self.loom = nil
        layout = nil
        if animated, let loom {
            loom.runtime.set("shown", .bool(false))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                container.removeFromSuperview()
            }
        } else {
            container.removeFromSuperview()
        }
    }

    private static func frame(_ layout: WalletHomeGramTipLayout) -> NSRect {
        return NSRect(x: layout.x, y: layout.y, width: layout.width, height: layout.height + WalletHomeGramTipLayout.arrowHeight)
    }

    private static func record(_ layout: WalletHomeGramTipLayout, text: String) -> Value {
        return .record([
            "text": .string(text),
            "w": .double(Double(layout.width)),
            "h": .double(Double(layout.height)),
            "arrowX": .double(Double(layout.arrowX)),
            "arrowColor": .string(layout.arrowColor),
        ])
    }

    private func makeLayout(_ cardView: WalletCardView, text: String) -> WalletHomeGramTipLayout? {
        guard let parent = cardView.superview else { return nil }
        let attributed = NSAttributedString(string: text, attributes: [.font: NSFont.medium(11), .foregroundColor: NSColor.white])
        let shaped = TextSystem.shapeAttributedText(attributed, maxWidth: max(1, cardView.bounds.width - 20 - 22), alignment: .natural)
        let cardFrame = parent.convert(cardView.bounds, from: cardView)
        let icon = parent.convert(cardView.gramIconFrame, from: cardView)
        return WalletHomeGramTipLayout.make(cardFrame: cardFrame, icon: icon, textSize: shaped?.size ?? .zero)
    }

    private func isPresentable(_ cardView: WalletCardView) -> Bool {
        return cardView.window != nil && cardView.superview != nil && !cardView.gramIconFrame.isEmpty && cardView.visibleRect.contains(cardView.gramIconFrame)
    }

    private func maybePresent() {
        guard !invalidated, isVisible, !address.isEmpty, !isPending, !didPresent, Self.document != nil, let cardView, isPresentable(cardView) else {
            return
        }
        let walletAddress = address
        isPending = true
        noticeDisposable.set((ApplicationSpecificNotice.getWalletGramTooltip(accountManager: context.sharedContext.accountManager)
        |> deliverOnMainQueue).start(next: { [weak self, weak cardView] count in
            guard let self, !self.invalidated, self.address == walletAddress else { return }
            self.isPending = false
            guard !self.didPresent else { return }
            if count >= WalletHomeGramTipLayout.presentationLimit(peerId: self.context.peerId.id._internalGetInt64Value()) {
                self.didPresent = true
                return
            }
            guard self.isVisible, let cardView, self.isPresentable(cardView), self.show(over: cardView) else { return }
            self.didPresent = true
            _ = ApplicationSpecificNotice.incrementWalletGramTooltip(accountManager: self.context.sharedContext.accountManager).startStandalone()
        }))
    }

    private func show(over cardView: WalletCardView) -> Bool {
        let text = L.wallet.gramTooltipDigitalCurrency
        guard let document = Self.document, let parent = cardView.superview, let layout = makeLayout(cardView, text: text) else { return false }
        let loom = LoomView(document: document, initialState: ["tip": Self.record(layout, text: text), "smoothText": .bool(cardView.window?.backingScaleFactor == 1)], trust: .app, rendersInitially: false)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.clipsToBounds = false
        loom.onEmit = { [weak self, weak loom] name, _ in
            guard name == "hidden" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard let self, let loom, self.loom === loom else { return }
                self.dismiss(animated: false)
            }
        }
        let container = WalletGramTipContainer(frame: Self.frame(layout))
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        loom.autoresizingMask = [.width, .height]
        container.addSubview(loom)
        parent.addSubview(container, positioned: .above, relativeTo: cardView)
        loom.performPresentationUpdate {
            loom.frame = container.bounds
        }
        _ = loom.handle("start")
        self.layout = layout
        self.container = container
        self.loom = loom
        installMonitor(window: cardView.window)
        return true
    }

    private func installMonitor(window: NSWindow?) {
        removeMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self, weak window] event in
            if event.window === window {
                self?.dismiss()
            }
            return event
        }
    }

    private func removeMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}

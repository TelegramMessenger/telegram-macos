import Cocoa
import TGUIKit
import Localization
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit

final class ChatListLoomForumHeader: View {
    private struct Labels: Equatable {
        let title: String
        let status: String
        let sidebar: Bool
    }

    private struct LayoutKey: Equatable {
        let labels: Labels
        let size: CGSize
        let appearance: ObjectIdentifier
        let language: ObjectIdentifier
        let smoothText: Bool
    }

    private let screen: LoomEmbeddedScreen
    private let textRegistry: LoomHostText
    private let appearanceDisposable = MetaDisposable()
    private let options: ChatListLoomHeaderControl
    private let optionsLabel = L.voiceOver.commonMore
    private let accessibleStatus = StatusAccessibility()
    private var statusFrame: CGRect = .zero
    private var spokenStatus: String?
    private var labels = Labels(title: "", status: "", sidebar: false)
    private var titleSideInset: CGFloat?
    private var lastLayout: LayoutKey?
    var openProfile: (() -> Void)?
    var contextMenu: (() -> ContextMenu?)? {
        didSet { options.menu = contextMenu }
    }

    init?(context: any AccountContextProtocol, frame: CGRect) {
        let textRegistry = LoomHostText(limit: 2)
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.header-forum", bundle: .module), environment: environment,
                                              account: context, frame: CGRect(origin: .zero, size: frame.size), automaticallyUpdatesAppearance: false,
                                              rendersInitially: false, hostTextRegistry: textRegistry),
              let options = ChatListLoomHeaderControl(context: context, frame: CGRect(x: 0, y: 10, width: 30, height: 30), presentsMenu: true) else { return nil }
        self.screen = screen
        self.textRegistry = textRegistry
        self.options = options
        super.init(frame: frame)
        accessibleStatus.header = self
        accessibleStatus.setAccessibilityParent(self)
        addSubview(screen.view)
        addSubview(options.view)
        screen.onEvent = { [weak self] event, _ in
            if event == "profile" { self?.openProfile?() }
        }
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self, self.lastLayout != nil else { return }
            self.updateContents(appearance: appearance)
        }))
    }

    deinit {
        appearanceDisposable.dispose()
    }

    required init(frame frameRect: NSRect) { fatalError("Use init(context:frame:)") }
    required convenience init?(coder: NSCoder) { nil }

    func update(title: String, status: String, sidebar: Bool) {
        labels = Labels(title: title, status: status, sidebar: sidebar)
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(NSAttributedString(string: status)))
        spokenStatus = spoken.isEmpty ? nil : spoken
        updateContents()
    }

    func setTitleSideInset(_ inset: CGFloat?) {
        guard titleSideInset != inset else { return }
        titleSideInset = inset
        lastLayout = nil
        updateContents()
    }

    override func layout() {
        super.layout()
        updateContents()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateContents()
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !TGUIKitAccessibility.isVisuallyHidden(self) && (!labels.title.isEmpty || openProfile != nil)
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        isAccessibilityElement() ? .group : super.accessibilityRole()
    }

    override func isAccessibilityEnabled() -> Bool {
        isAccessibilityElement() || super.isAccessibilityEnabled()
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        if isAccessibilityElement(), accessibilityFrame().contains(point) {
            return self
        }
        return super.accessibilityHitTest(point)
    }

    override func accessibilityLabel() -> String? {
        labels.title.isEmpty ? nil : labels.title
    }

    override func accessibilityChildren() -> [Any]? {
        guard isAccessibilityElement(), window != nil else { return super.accessibilityChildren() }
        var children: [Any] = []
        if spokenStatus != nil {
            children.append(accessibleStatus)
        }
        for child in options.view.accessibilityChildren() ?? [] {
            (child as? NSAccessibilityElement)?.setAccessibilityParent(self)
            children.append(child)
        }
        return TGUIKitAccessibility.removingRepeatedText(children, spoken: [accessibilityLabel()])
    }

    override func accessibilityPerformPress() -> Bool {
        guard let openProfile else { return false }
        openProfile()
        return true
    }

    private final class StatusAccessibility: NSAccessibilityElement {
        weak var header: ChatListLoomForumHeader?

        override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
        override func accessibilityLabel() -> String? { nil }
        override func accessibilityValue() -> Any? { header?.spokenStatus }
        override func isAccessibilityEnabled() -> Bool { true }

        override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
            selector != #selector(accessibilityPerformPress) && super.isAccessibilitySelectorAllowed(selector)
        }

        override func accessibilityFrame() -> NSRect {
            guard let header, let window = header.window else { return .zero }
            return window.convertToScreen(header.convert(header.statusFrame, to: nil))
        }
    }

    private func updateContents(appearance: Appearance = appAppearance) {
        screen.view.frame = bounds
        options.view.frame = CGRect(x: bounds.width - 40, y: round((bounds.height - 30) / 2), width: 30, height: 30)
        let key = LayoutKey(labels: labels, size: bounds.size, appearance: ObjectIdentifier(appearance.presentation),
                            language: ObjectIdentifier(appearance.language), smoothText: backingScaleFactor == 1)
        guard key != lastLayout else { return }
        lastLayout = key
        options.update(image: "icon.chatListComposeOptions", label: optionsLabel)
        let minX = titleSideInset == nil && !labels.sidebar ? Window.controlsInset + 15 : 0
        let textWidth = max(1, bounds.width - 2 * (titleSideInset ?? 65))
        let colors = appearance.presentation.colors
        func position(_ size: CGSize, top: CGFloat) -> CGRect {
            let x = max(minX, round(bounds.midX - size.width / 2))
            return CGRect(origin: CGPoint(x: x, y: top), size: size)
        }
        func record(_ frame: CGRect) -> Value {
            return .list([frame.minX, frame.minY, frame.width, frame.height].map { .double(Double($0)) })
        }
        screen.performPresentationUpdate(appearance: appearance) { palette in
            let title = label(labels.title, id: "title", font: .medium(.text), color: colors.text, width: textWidth, palette: palette)
            let status = label(labels.status, id: "status", font: .normal(.text), color: colors.grayText, width: textWidth, palette: palette)
            let labelsHeight = title.size.height + (status.size.height > 0 ? status.size.height + 1 : 0)
            let titleTop = titleSideInset == nil ? 10 : floorToScreenPixels(backingScaleFactor, max(0, (bounds.height - labelsHeight) / 2))
            statusFrame = position(status.size, top: titleTop + title.size.height + 1)
            screen.view.runtime.set("header", .record([
                "titleSpans": title.spans,
                "statusSpans": status.spans,
                "titleFrame": record(position(title.size, top: titleTop)),
                "statusFrame": record(statusFrame),
                "smoothText": .bool(key.smoothText),
            ]))
            screen.view.updateNow()
        }
    }

    private func label(_ text: String, id: String, font: NSFont, color: NSColor, width: CGFloat, palette: LoomTheme) -> (size: CGSize, spans: Value) {
        let attributed = NSAttributedString.initialize(string: text, color: color, font: font)
        guard let layout = TextSystem.shapeAttributedText(attributed, maxWidth: width, alignment: .natural, lineLimit: 1) else {
            textRegistry.unregister(id)
            return (.zero, .list([]))
        }
        let generation = textRegistry.register(id, layout.withPaletteIdentity(palette.identity))
        return (layout.size, LoomHostText.spans(id: id, generation: generation, text: text))
    }
}

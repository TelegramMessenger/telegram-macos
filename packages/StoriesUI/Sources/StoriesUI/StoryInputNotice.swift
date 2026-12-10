import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import InputTextView
import Localization
import ShortPeerRow
import TelegramContext
import TelegramUtils
import InputView
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme


final class StoryInputNoticeControl: Control, LoomNativeControl {
    private static let fallbackDocument = Document(
        state: [StateSlot(name: "content", initial: .list([]))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.local(0)])],
        actions: [Action(ops: [.emit(name: "link", args: [1])])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.paddingH, .constant(.int(2))), Prop(.paddingV, .constant(.int(3))),
            Prop(.accessibilityRole, .constant(.string("none"))), Prop(.onLink, .action(0)),
        ])],
        meta: LoomRecord(["background": .string("clear"), "structuralAnimation": .int(0)])
    )

    private static func noticeDocument() -> Document {
        (try? LoomScreenSource.bundled(id: "stories.viewer.premium-notice", bundle: .module).bundledDocument()) ?? fallbackDocument
    }

    private let registry = LoomHostText(limit: 1)
    private var loom: LoomView?
    private var content: StoryCaptionContent?
    private var surface: StoryCaptionSurface?
    private var interactions = TextViewInteractions()
    private var contextSelection: NSRange?
    private var accessibilityLinks: [StoryInputNoticeLink] = []
    private var revision = 0

    required init(frame: NSRect) {
        super.init(frame: frame)
        let libraries = LoomLibraries([])
        var context = LoomUIContext(theme: .light, localize: { localizedString($0) })
        context.libraries = libraries
        let loom = LoomView(document: Self.noticeDocument(), context: context, frame: .zero, trust: .app, hostTextRegistry: registry)
        self.loom = loom
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        if #available(macOS 14.0, *) {
            loom.clipsToBounds = true
            clipsToBounds = false
        }
        loom.layer?.masksToBounds = true
        libraries.linkValue = { [weak self] target in self?.linkValue(target) }
        loom.textMenu = { [weak self] _, request in self?.showMenu(request) }
        addSubview(loom)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var view: NSView { self }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func update(_ text: NSAttributedString, width: CGFloat, interactions: TextViewInteractions) {
        guard let loom else { return }
        if content?.original.string != text.string { contextSelection = nil }
        self.interactions = interactions
        let content = StoryCaptionContent(text)
        self.content = content
        let shape = content.measure(width: width, lineLimit: nil)
        let surface = StoryCaptionSurface(content: content, shape: shape, presentation: .init())
        self.surface = surface
        revision += 1
        accessibilityLinks = content.links.compactMap { link in
            link.title.isEmpty ? nil : StoryInputNoticeLink(owner: self, link: link, revision: revision)
        }
        loom.nativeParagraphAttributedText = content.original
        publishText()
    }

    private var contentFilter: LoomHostTextContentFilter? {
        let filter = presentation.contentFilter
        return filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
    }

    private func publishText() {
        guard let loom, let content, let surface else { return }
        var theme = loom.theme
        let filter = contentFilter
        let changesFilter = theme.hostTextContentFilter?.id != filter?.id
        if changesFilter { theme.hostTextContentFilter = filter }
        let spans: Value
        if let hosted = surface.hosted {
            let generation = registry.register("notice", hosted.withPaletteIdentity(theme.identity))
            spans = .list([.record(["text": .string(content.original.string), "host": .string("notice"), "gen": .int(Int(generation))])])
        } else {
            registry.unregister("notice")
            spans = .list([])
        }
        loom.performPresentationUpdate {
            if changesFilter { loom.theme = theme }
            setFrameSize(surface.shape.size)
            loom.frame = bounds.insetBy(dx: -2, dy: -3)
            loom.runtime.set("content", spans)
            loom.updateNow()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if loom?.theme.hostTextContentFilter?.id != contentFilter?.id { publishText() }
    }

    private func linkValue(_ target: String) -> Any? {
        guard let content, let index = Int(target), content.links.indices.contains(index) else { return nil }
        return content.links[index].value
    }

    private func link(at point: CGPoint) -> (value: Any, frame: CGRect)? {
        guard let loom, let hit = loom.nativeParagraphLink(at: loom.convert(point, from: self)), let value = linkValue(hit.target) else { return nil }
        return (value, convert(hit.frame, from: loom))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        return loom != nil && target === loom ? self : target
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) } else { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard userInteractionEnabled, let window = _window, let hit = link(at: convert(event.locationInWindow, from: nil)) else {
            super.mouseUp(with: event)
            return
        }
        if event.clickCount == 1 {
            if hit.frame.width >= 1, hit.frame.height >= 1, let image = ModalMorphTransition.controlImage(self, rect: hit.frame) {
                ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(convert(hit.frame, to: nil)))
            }
            interactions.processURL(hit.value)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if userInteractionEnabled, mouseInside(), let loom { loom.rightMouseDown(with: event) } else { super.rightMouseDown(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        updateCursor(event)
    }

    override func mouseEntered(with event: NSEvent) {
        if userInteractionEnabled { updateCursor(event) } else { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if userInteractionEnabled { updateCursor(event) } else { super.mouseExited(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if userInteractionEnabled { updateCursor(event) } else { super.mouseMoved(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if userInteractionEnabled { updateCursor(event) } else { super.cursorUpdate(with: event) }
    }

    private func updateCursor(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if userInteractionEnabled, isMousePoint(point, in: visibleRect), mouseInside(), let hit = link(at: point) {
            NSCursor.pointingHand.set()
            interactions.hoverOnLink(.entered(hit.value))
        } else {
            NSCursor.arrow.set()
            interactions.hoverOnLink(.exited)
        }
    }

    private var selectedText: NSAttributedString? {
        guard let content, let range = contextSelection, range.location >= 0, range.location <= content.original.length,
              range.length <= content.original.length - range.location else { return nil }
        return content.original.attributedSubstring(from: range)
    }

    override func responds(to selector: Selector!) -> Bool {
        if selector == #selector(copy(_:)) { return contextSelection != nil }
        return super.responds(to: selector)
    }

    @objc private func copy(_ sender: Any?) {
        if let selectedText, interactions.copy?() != true, !interactions.copyAttributedString(selectedText) {
            LoomView.copyPlainText(selectedText.string)
        }
    }

    private func showMenu(_ request: LoomTextMenu) {
        if contextSelection?.length ?? 0 == 0 { contextSelection = request.selectionRange }
        let target = request.linkValue
        let resolved = target.flatMap(interactions.resolveLink)
        let title = target.map { interactions.localizeLinkCopy(interactions.makeLinkType(($0, request.linkText ?? ""))) } ?? localizedString("Text.Copy")
        let selected = selectedText
        let copySelection = interactions.copy
        let copyAttributed = interactions.copyAttributedString
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(title, handler: { [weak self] in
            guard self != nil else { return }
            if let resolved {
                LoomView.copyPlainText(resolved)
            } else if let selected, copySelection?() != true, !copyAttributed(selected) {
                LoomView.copyPlainText(selected.string)
            }
        }, itemImage: TextView.context_copy_animation))
        if resolved == nil, let window = _window, let text = selected?.string ?? content?.original.string,
           let translate = interactions.translate?(text, window) { menu.addItem(translate) }
        AppMenu.show(menu: menu, event: request.event, for: self)
    }

    private var spokenText: String? {
        guard let content else { return nil }
        let value = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(content.original))
        return value.isEmpty ? nil : value
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, userInteractionEnabled, !accessibilityLinks.isEmpty else { return super.accessibilityChildren() }
        return (super.accessibilityChildren() ?? []) + accessibilityLinks
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) { return !TGUIKitAccessibility.isEnabled || userInteractionEnabled }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    fileprivate func linkFrame(_ range: NSRange, revision: Int) -> CGRect? {
        self.revision == revision ? surface?.frame(for: range) : nil
    }

    fileprivate func activateLink(_ value: Any, revision: Int) -> Bool {
        guard self.revision == revision else { return false }
        interactions.processURL(value)
        return true
    }
}

private final class StoryInputNoticeLink: NSAccessibilityElement {
    private weak var owner: StoryInputNoticeControl?
    private let link: StoryCaptionContent.Link
    private let revision: Int

    init(owner: StoryInputNoticeControl, link: StoryCaptionContent.Link, revision: Int) {
        self.owner = owner
        self.link = link
        self.revision = revision
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { link.title }
    override func accessibilityParent() -> Any? { owner }
    override func isAccessibilityEnabled() -> Bool { owner?.isEnabled ?? false }
    override func accessibilityFrame() -> CGRect {
        guard let owner, let frame = owner.linkFrame(link.range, revision: revision) else { return .zero }
        return NSAccessibility.screenRect(fromView: owner, rect: frame)
    }
    override func accessibilityPerformPress() -> Bool { owner?.activateLink(link.value, revision: revision) ?? false }
}

enum StoryInputNotice {
    static func attributedText(peerTitle: String, context: any AccountContextProtocol) -> NSAttributedString {
        let values = MarkdownTemplateValues()
        let text = L.storyInput.premiumRequiredState(values.insert(peerTitle))
        return values.render(text, attributes: MarkdownAttributes.init(body: MarkdownAttributeSet(font: .normal(.text), textColor: darkAppearance.colors.text), bold: MarkdownAttributeSet(font: .medium(.text), textColor: darkAppearance.colors.text), link: MarkdownAttributeSet(font: .medium(.text), textColor: darkAppearance.colors.link), linkAttribute: { link in
            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(link, { value in
                if value == "premium" {
                    AppActions.perform(.featureShowPremiumBoarding, context, (context.window, nil, false, darkAppearance, nil))
                }
            }))
        }), transform: { $0.detectBold(with: .medium(.text)) })
    }
}

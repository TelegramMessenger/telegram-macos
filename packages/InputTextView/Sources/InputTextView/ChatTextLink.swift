import LoomUI
import Cocoa
import CoreText
import SwiftSignalKit
import InputView

public final class ChatTextLinkHover {
    private var range = NSRange(location: NSNotFound, length: 0)
    private weak var source: AnyObject?
    private var value: ChatTextValue?
    private var timer: SwiftSignalKit.Timer?
    private var preview: Disposable?

    public init() {}

    deinit {
        cancel()
    }

    public func begin(link: Any, range: NSRange, in text: SelectableChatText, over view: NSView, isCurrent: @escaping () -> Bool) {
        guard text.interactions.longHoverOnLink != nil else { return cancel() }
        if source === text.selectionHolder, self.range == range { return }
        if let previous = currentLink {
            if let previous = previous as? String, let link = link as? String, previous == link { return }
            if (previous as AnyObject) === (link as AnyObject) { return }
        }
        cancel()
        guard isCurrent(), self.range.location == NSNotFound else { return }
        self.range = range
        source = text.selectionHolder
        value = text.value
        let timer = SwiftSignalKit.Timer(timeout: 1, repeat: false, completion: { [weak self, weak text, weak view] timer in
            guard let self, self.timer === timer else { return }
            guard let text, let view, isCurrent(), !LoomMenuPresenter.isShown else {
                self.cancel()
                return
            }
            let preview = text.interactions.longHoverOnLink?(link, view)
            guard self.timer === timer, isCurrent() else {
                if self.timer === timer { self.cancel() }
                preview?.dispose()
                return
            }
            self.preview = preview
            self.timer = nil
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }

    public func cancel() {
        guard range.location != NSNotFound else { return }
        let timer = timer, preview = preview
        range = NSRange(location: NSNotFound, length: 0)
        source = nil
        value = nil
        self.timer = nil
        self.preview = nil
        timer?.invalidate()
        preview?.dispose()
    }

    private var currentLink: Any? {
        value?.link(at: range.location)?.value
    }
}

public final class ChatTextLinkElement: NSAccessibilityElement {
    private weak var text: SelectableChatText?
    private let link: Any
    private let label: String
    private let parent: () -> Any?
    private let screenFrame: () -> NSRect
    private let isActive: () -> Bool

    public static func elements(of text: SelectableChatText, parent: @escaping () -> Any?, isActive: @escaping () -> Bool,
                                screenFrame: @escaping (NSRange) -> NSRect) -> [ChatTextLinkElement] {
        var elements: [ChatTextLinkElement] = []
        for (range, link) in text.value.linkRuns {
            let label = String.spokenLabel(text.value.substring(range) ?? "")
            guard !label.isEmpty else { continue }
            elements.append(ChatTextLinkElement(text: text, link: link, label: label, parent: parent, isActive: isActive,
                                                screenFrame: { screenFrame(range) }))
        }
        return elements
    }

    private init(text: SelectableChatText, link: Any, label: String, parent: @escaping () -> Any?, isActive: @escaping () -> Bool,
                 screenFrame: @escaping () -> NSRect) {
        self.text = text
        self.link = link
        self.label = label
        self.parent = parent
        self.isActive = isActive
        self.screenFrame = screenFrame
        super.init()
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .link }
    public override func accessibilityLabel() -> String? { label }
    public override func accessibilityParent() -> Any? { parent() }
    public override func accessibilityFrame() -> NSRect { text == nil ? .zero : screenFrame() }
    public override func isAccessibilityEnabled() -> Bool { isActive() }

    public override func accessibilityPerformPress() -> Bool {
        guard let text, isActive() else { return false }
        text.interactions.processURL(link)
        return true
    }
}

public enum ChatTextLinkGeometry {
    public static func frame(of range: NSRange, lines: [CTLine], origins: [CGPoint], lineHeight: CGFloat) -> CGRect? {
        var frame: CGRect?
        for (line, origin) in zip(lines, origins) {
            guard let part = range.intersection(line.chatStringRange), part.length > 0 else { continue }
            var descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, nil, &descent, &leading)
            let start = CTLineGetOffsetForStringIndex(line, part.location, nil)
            let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(part), nil)
            let rect = CGRect(x: origin.x + min(start, end), y: origin.y - lineHeight + 2,
                              width: abs(end - start), height: lineHeight + ceil(descent - leading))
            frame = frame.map { $0.union(rect) } ?? rect
        }
        return frame
    }
}

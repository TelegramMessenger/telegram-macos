import Cocoa
import TGUIKit

func markInstantPageHeading(_ items: [InstantPageItem], level: Int) {
    for case let item as InstantPageTextItem in items {
        item.accessibilityHeadingLevel = level
    }
}

public final class InstantPageAccessibilityTree {
    weak var container: NSView?
    var openUrl: ((InstantPageUrlItem) -> Void)?
    var effectiveFrame: ((InstantPageItem) -> NSRect)?
    var isCollapsed: (() -> Bool)?
    var items: [InstantPageItem] = [] {
        didSet {
            cache = [:]
        }
    }
    private var cache: [ObjectIdentifier: InstantPageTextAccessibilityElement] = [:]

    func frame(for item: InstantPageItem) -> NSRect {
        return effectiveFrame?(item) ?? item.frame
    }

    func children(itemViews: [NSView]) -> [Any] {
        guard TGUIKitAccessibility.isEnabled, let container = container, isCollapsed?() != true else {
            return []
        }
        var entries: [(y: CGFloat, element: Any)] = []
        for case let textItem as InstantPageTextItem in items {
            let element: InstantPageTextAccessibilityElement
            if let current = cache[ObjectIdentifier(textItem)] {
                element = current
            } else {
                guard !textItem.accessibilityText.isEmpty else {
                    continue
                }
                element = InstantPageTextAccessibilityElement(item: textItem, tree: self)
                cache[ObjectIdentifier(textItem)] = element
            }
            element.setAccessibilityParent(container)
            entries.append((frame(for: textItem).minY, element))
        }
        for view in itemViews {
            entries.append((view.frame.minY, view))
        }
        return entries.sorted(by: { $0.y < $1.y }).map { $0.element }
    }

    func scrollToVisible(_ rect: NSRect) {
        guard let container = container, let scrollView = container.enclosingScrollView else {
            return
        }
        let visible = scrollView.contentView.documentVisibleRect
        let rectInDocument = container.convert(rect, to: scrollView.documentView)
        if visible.contains(rectInDocument) {
            return
        }
        let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - visible.height)
        let y = min(max(0, rectInDocument.minY - 20), maxY)
        scrollView.contentView.scroll(to: NSMakePoint(visible.minX, y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

final class InstantPageTextAccessibilityElement: NSAccessibilityElement {
    let item: InstantPageTextItem
    private weak var tree: InstantPageAccessibilityTree?
    private lazy var links: [InstantPageLinkAccessibilityElement] = makeLinks()

    init(item: InstantPageTextItem, tree: InstantPageAccessibilityTree) {
        self.item = item
        self.tree = tree
        super.init()
    }

    var frameInContainer: NSRect {
        return tree?.frame(for: item) ?? item.frame
    }

    override func isAccessibilityElement() -> Bool {
        return true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return item.accessibilityHeadingLevel != nil ? NSAccessibility.Role(rawValue: "AXHeading") : .staticText
    }

    override func accessibilityLabel() -> String? {
        return item.accessibilityHeadingLevel != nil ? item.accessibilityText : nil
    }

    override func accessibilityValue() -> Any? {
        if let level = item.accessibilityHeadingLevel {
            return NSNumber(value: level)
        }
        return item.accessibilityText
    }

    override func accessibilityFrame() -> NSRect {
        guard let container = tree?.container else {
            return .zero
        }
        return NSAccessibility.screenRect(fromView: container, rect: frameInContainer)
    }

    override func accessibilityChildren() -> [Any]? {
        return links
    }

    override func accessibilityActionNames() -> [NSAccessibility.Action] {
        return [NSAccessibility.Action(rawValue: "AXScrollToVisible")]
    }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if action.rawValue == "AXScrollToVisible" {
            tree?.scrollToVisible(frameInContainer)
        }
    }

    func open(_ url: InstantPageUrlItem) {
        tree?.scrollToVisible(frameInContainer)
        tree?.openUrl?(url)
    }

    func scrollToVisible() {
        tree?.scrollToVisible(frameInContainer)
    }

    private func makeLinks() -> [InstantPageLinkAccessibilityElement] {
        var result: [InstantPageLinkAccessibilityElement] = []
        let string = item.attributedString
        string.enumerateAttribute(.URL, in: NSMakeRange(0, string.length), options: []) { value, range, _ in
            guard let url = value as? InstantPageUrlItem else {
                return
            }
            let text = TGUIKitAccessibility.spokenText(string.attributedSubstring(from: range)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                return
            }
            if let last = result.last, last.url == url, NSMaxRange(last.range) == range.location {
                result[result.count - 1] = InstantPageLinkAccessibilityElement(parent: self, url: url, range: NSUnionRange(last.range, range), text: last.text + text)
            } else {
                result.append(InstantPageLinkAccessibilityElement(parent: self, url: url, range: range, text: text))
            }
        }
        return result
    }

    func rect(for range: NSRange) -> NSRect? {
        var union: NSRect?
        for line in item.lines {
            let intersection = NSIntersectionRange(line.range, range)
            guard intersection.length > 0 else {
                continue
            }
            let start = CTLineGetOffsetForStringIndex(line.line, intersection.location, nil)
            let end = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(intersection), nil)
            var lineX = line.frame.minX
            switch item.alignment {
            case .center:
                lineX += floorToScreenPixels(System.backingScale, (item.frame.width - line.frame.width) / 2)
            case .right:
                lineX = item.frame.width - line.frame.width
            default:
                break
            }
            let rect = NSMakeRect(lineX + min(start, end), line.frame.minY, abs(end - start), line.frame.height)
            union = union.map { $0.union(rect) } ?? rect
        }
        return union
    }
}

final class InstantPageLinkAccessibilityElement: NSAccessibilityElement {
    private weak var parentElement: InstantPageTextAccessibilityElement?
    let url: InstantPageUrlItem
    let range: NSRange
    let text: String

    init(parent: InstantPageTextAccessibilityElement, url: InstantPageUrlItem, range: NSRange, text: String) {
        self.parentElement = parent
        self.url = url
        self.range = range
        self.text = text
        super.init()
    }

    override func isAccessibilityElement() -> Bool {
        return true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .link
    }

    override func accessibilityLabel() -> String? {
        return text
    }

    override func accessibilityParent() -> Any? {
        return parentElement
    }

    override func accessibilityFrame() -> NSRect {
        guard let parent = parentElement, let rect = parent.rect(for: range) else {
            return parentElement?.accessibilityFrame() ?? .zero
        }
        let parentFrame = parent.accessibilityFrame()
        return NSMakeRect(parentFrame.minX + rect.minX, parentFrame.maxY - rect.maxY, rect.width, rect.height)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let parent = parentElement else {
            return false
        }
        parent.open(url)
        return true
    }

    override func accessibilityActionNames() -> [NSAccessibility.Action] {
        return [.press, NSAccessibility.Action(rawValue: "AXScrollToVisible")]
    }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if action == .press {
            _ = accessibilityPerformPress()
        } else if action.rawValue == "AXScrollToVisible" {
            parentElement?.scrollToVisible()
        }
    }
}

public final class InstantPageDocumentView: View {
    public let accessibilityTree = InstantPageAccessibilityTree()

    public override init() {
        super.init()
        accessibilityTree.container = self
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        accessibilityTree.container = self
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        return accessibilityTree.children(itemViews: subviews.filter { !($0 is InstantPageTileView) && !($0 is InstantPageLinkSelectionView) && !$0.isHidden })
    }
}

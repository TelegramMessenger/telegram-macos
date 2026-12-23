import PlatformServices
import LoomUI
import Foundation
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

    public func begin(link: Any, range: NSRange, in text: SelectableChatText, over view: LoomView, isCurrent: @escaping () -> Bool) {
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

public final class ChatTextLinkElement: PlatformAccessibilityNode {
    public private(set) lazy var exposed = Platform.current.accessibility.element(for: self)
    private weak var text: SelectableChatText?
    private let link: Any
    public let label: String?
    private let ancestor: () -> Any?
    private let frame: () -> NSRect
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
        ancestor = parent
        self.isActive = isActive
        frame = screenFrame
    }

    public var role: PlatformAccessibilityRole { .link }
    public var parent: Any? { ancestor() }
    public var screenFrame: CGRect { text == nil ? .zero : frame() }
    public var isEnabled: Bool { isActive() }
    public var commands: [PlatformAccessibilityCommand] { [.press] }

    public func perform(_ command: PlatformAccessibilityCommand) -> Bool {
        guard command == .press, let text, isActive() else { return false }
        text.interactions.processURL(link)
        return true
    }
}

public enum ChatTextLinkGeometry {
    public static func frame(of range: NSRange, lines: [some PlatformTextLine], origins: [CGPoint], lineHeight: CGFloat) -> CGRect? {
        var frame: CGRect?
        for (line, origin) in zip(lines, origins) {
            guard let part = range.intersection(line.stringRange), part.length > 0 else { continue }
            let metrics = line.metrics
            let start = line.offset(at: part.location)
            let end = line.offset(at: NSMaxRange(part))
            let rect = CGRect(x: origin.x + min(start, end), y: origin.y - lineHeight + 2,
                              width: abs(end - start), height: lineHeight + ceil(metrics.descent - metrics.leading))
            frame = frame.map { $0.union(rect) } ?? rect
        }
        return frame
    }
}

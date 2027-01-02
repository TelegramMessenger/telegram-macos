import Colors; import Foundation; import PlatformServices
import InputDataUI
import LoomCore
import LoomUI
import ChatModeTypes
import TelegramCore
import TelegramTheme
import TelegramUtils

final class ChatCompactAppUpdate {
    struct Layout: Equatable {
        let size: CGSize
        let toggle: CGRect?
        let tailMaxX: CGFloat
        let texts: [Text]
    }

    struct Text: Equatable {
        let frame: CGRect
        let string: String
        let font: LoomFont
    }

    static let toggleAnchor = "appUpdate:toggle"
    static let maximumWidth: CGFloat = 420
    static let screenId = "chat.history.appupdate"
    private static let source = LoomScreenSource.bundled(id: screenId, bundle: .module)
    private static let expansionLock = NSLock()
    private static var expandedMessages: Set<EngineMessage.Id> = []

    private struct Key: Hashable {
        let width: CGFloat
        let expanded: Bool
    }

    let messageId: EngineMessage.Id
    let text: String
    private let fontSize: CGFloat
    private let textColor: String
    private let secondaryColor: String
    private let linkColor: String
    private let lock = NSLock()
    private var layouts: [Key: Layout] = [:]

    init(messageId: EngineMessage.Id, text: String, presentation: TelegramPresentationTheme, isIncoming: Bool, bubbled: Bool) {
        let bubble = presentation.chat.bubble(isIncoming, bubbled)
        self.messageId = messageId
        self.text = text
        self.fontSize = presentation.fontSize
        self.textColor = ChatLoomTextBubble.color(bubble.text)
        self.secondaryColor = ChatLoomTextBubble.color(bubble.grayText)
        self.linkColor = ChatLoomTextBubble.color(bubble.link)
    }

    static func isExpanded(_ messageId: EngineMessage.Id) -> Bool {
        expansionLock.withLock { expandedMessages.contains(messageId) }
    }

    static func toggleExpanded(_ messageId: EngineMessage.Id) {
        expansionLock.lock()
        defer { expansionLock.unlock() }
        if !expandedMessages.insert(messageId).inserted { expandedMessages.remove(messageId) }
    }

    var isExpanded: Bool { Self.isExpanded(messageId) }

    func value(width: CGFloat, expanded: Bool) -> Value {
        .record(LoomRecord([
            "t": .string(text), "fs": .double(Double(fontSize)), "w": .double(Double(width)), "ex": .bool(expanded),
            "tc": .string(textColor), "sc": .string(secondaryColor), "lc": .string(linkColor)
        ]))
    }

    func placement(_ layout: Layout, origin: CGPoint) -> Value {
        .record(LoomRecord([
            "u": value(width: layout.size.width, expanded: isExpanded),
            "x": .double(Double(origin.x)), "y": .double(Double(origin.y)),
            "w": .double(Double(layout.size.width)), "h": .double(Double(layout.size.height))
        ]))
    }

    func layout(width: CGFloat) -> Layout? {
        let proposal = floor(min(width, Self.maximumWidth))
        guard proposal > 0 else { return nil }
        let key = Key(width: proposal, expanded: isExpanded)
        if let cached = lock.withLock({ layouts[key] }) { return cached }
        guard let layout = Self.measure(value(width: proposal, expanded: key.expanded), proposal: proposal) else { return nil }
        lock.withLock { layouts[key] = layout }
        return layout
    }

    static func measure(_ value: Value, proposal: CGFloat) -> Layout? {
        guard let document = try? source.bundledDocument() else { return nil }
        var toggle: CGRect?
        var tailMaxX: CGFloat = 0
        var texts: [Text] = []
        func visit(_ id: String, _ frame: CGRect, _ leaf: Bool, _ text: String?, _ font: FontSpec) {
            if id == "auToggle" { toggle = frame }
            guard frame.width > 0, frame.height > 0 else { return }
            if leaf { tailMaxX = frame.maxX }
            if let text, !text.isEmpty { texts.append(Text(frame: frame, string: text, font: LoomTheme.light.font(font))) }
        }
        let system = TextSystem(theme: .light), state = ["u": value]
        guard let size = system.inspectLayout(document: document, state: state, environment: LoomStrings.shared, trust: .app, maxWidth: proposal, visit) else { return nil }
        let selectable = texts.filter { text in toggle.map { !$0.contains(CGPoint(x: text.frame.midX, y: text.frame.midY)) } ?? true }
        return Layout(size: size, toggle: toggle, tailMaxX: ceil(tailMaxX), texts: selectable)
    }

    static func selectable(_ text: Text, color: PlatformColor) -> (host: LoomHostTextLayout, spans: ChatTextSpans)? {
        let spans = ChatTextSpans(text.string, color: color, font: text.font)
        guard let layout = spans.layout(width: ceil(text.frame.width), alignment: .leading, mode: .standard), layout.selectionText != nil else { return nil }
        return (layout.host, spans)
    }
}

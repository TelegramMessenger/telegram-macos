import Colors; import Foundation; import LoomAppKit; import PlatformServices
import InputDataUI
import Localization
import LoomCore
import LoomUI
import ChatModeTypes
import Postbox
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
    private static let environment = Environment()
    private static let expansionLock = NSLock()
    private static var expandedMessages: Set<MessageId> = []

    private struct Key: Hashable {
        let width: CGFloat
        let expanded: Bool
    }

    let messageId: MessageId
    let text: String
    private let fontSize: CGFloat
    private let textColor: String
    private let secondaryColor: String
    private let linkColor: String
    private let lock = NSLock()
    private var layouts: [Key: Layout] = [:]

    init?(message: Message, presentation: TelegramPresentationTheme, isIncoming: Bool, bubbled: Bool) {
        guard let text = AppUpdateMessage.text(of: message) else { return nil }
        let chat = presentation.chat
        self.messageId = message.id
        self.text = text
        self.fontSize = presentation.fontSize
        self.textColor = ChatLoomTextBubble.color(chat.bubble(isIncoming, bubbled).text)
        self.secondaryColor = ChatLoomTextBubble.color(chat.bubble(isIncoming, bubbled).grayText)
        self.linkColor = ChatLoomTextBubble.color(chat.bubble(isIncoming, bubbled).link)
    }

    static func isExpanded(_ messageId: MessageId) -> Bool {
        expansionLock.lock()
        defer { expansionLock.unlock() }
        return expandedMessages.contains(messageId)
    }

    static func toggleExpanded(_ messageId: MessageId) {
        expansionLock.lock()
        defer { expansionLock.unlock() }
        if expandedMessages.contains(messageId) {
            expandedMessages.remove(messageId)
        } else {
            expandedMessages.insert(messageId)
        }
    }

    var isExpanded: Bool {
        Self.isExpanded(messageId)
    }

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
        lock.lock()
        let cached = layouts[key]
        lock.unlock()
        if let cached { return cached }
        guard let layout = Self.measure(value(width: proposal, expanded: key.expanded), proposal: proposal) else { return nil }
        lock.lock()
        layouts[key] = layout
        lock.unlock()
        return layout
    }

    static func measure(_ value: Value, proposal: CGFloat, document: Document? = nil) -> Layout? {
        guard let document = document ?? (try? source.bundledDocument()) else { return nil }
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["u": value], lazy: false, trust: .app)
        let engine = LayoutEngine(measurer: TextSystem(theme: .light))
        let measured = engine.size(runtime.root, CGSize(width: proposal, height: .infinity))
        guard measured.width.isFinite, measured.height.isFinite, measured.width > 0, measured.height > 0 else { return nil }
        let size = CGSize(width: min(ceil(measured.width), proposal), height: ceil(measured.height))
        engine.layout(runtime.root, in: size)
        var toggle: CGRect?
        var tailMaxX: CGFloat = 0
        var texts: [Text] = []
        visit(runtime.root, origin: .zero) { element, frame in
            if element.style.id == "auToggle" {
                toggle = frame
            }
            if element.children.isEmpty, frame.width > 0, frame.height > 0 {
                tailMaxX = frame.maxX
            }
            if element.kind == .text, frame.width > 0, frame.height > 0 {
                let string = element.style.text
                if !string.isEmpty {
                    texts.append(Text(frame: frame, string: string, font: LoomTheme.light.font(element.style.font)))
                }
            }
        }
        let selectable = texts.filter { text in toggle.map { !$0.contains(CGPoint(x: text.frame.midX, y: text.frame.midY)) } ?? true }
        return Layout(size: size, toggle: toggle, tailMaxX: ceil(tailMaxX), texts: selectable)
    }

    static func selectable(_ text: Text, color: PlatformColor) -> (host: LoomHostTextLayout, spans: ChatTextSpans)? {
        let spans = ChatTextSpans(text.string, color: color, font: text.font)
        guard let layout = spans.layout(width: ceil(text.frame.width), alignment: .leading, mode: .standard), layout.selectionText != nil else { return nil }
        return (layout.host, spans)
    }

    private static func visit(_ element: Element, origin: CGPoint, _ body: (Element, CGRect) -> Void) {
        let transparent = element.kind.isTransparent
        let frame = transparent ? CGRect(origin: origin, size: .zero) : element.frame.offsetBy(dx: origin.x, dy: origin.y)
        if !transparent {
            body(element, frame)
        }
        let childOrigin = transparent ? origin : frame.origin
        for child in element.children {
            visit(child, origin: childOrigin, body)
        }
    }

    private final class Environment: LoomEnvironment {
        func localized(_ key: String) -> String {
            _NSLocalizedString(key)
        }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            let arguments: [CVarArg] = args.map { value in
                switch value {
                case let .int(number): return number
                case let .double(number): return number
                default: return value.text
                }
            }
            let text = translate(key: key, arguments)
            return text == "UndefinedKey" ? nil : text
        }
    }
}

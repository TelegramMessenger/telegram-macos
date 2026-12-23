import Foundation

enum StudioStageSurface: String, CaseIterable {
    case floatingPanel, sidePanel, settings, tab, widget, chatInputAccessory, page, chatListMenu, emptyChat, modal, command, link

    static let defaultSize = CGSize(width: 360, height: 480)

    func size(compact: Bool) -> CGSize {
        switch self {
        case .sidePanel: return CGSize(width: 320, height: 560)
        case .settings: return CGSize(width: 420, height: 480)
        case .tab: return CGSize(width: 380, height: 620)
        case .widget: return CGSize(width: 290, height: compact ? 156 : 320)
        case .chatInputAccessory: return CGSize(width: 420, height: 44)
        case .page, .chatListMenu, .emptyChat: return CGSize(width: 640, height: 560)
        case .modal: return CGSize(width: 440, height: 520)
        case .floatingPanel, .command, .link: return Self.defaultSize
        }
    }

    var opensImmediately: Bool {
        switch self {
        case .floatingPanel, .sidePanel, .settings, .tab, .widget, .chatInputAccessory, .page, .modal: return true
        case .chatListMenu, .emptyChat, .command, .link: return false
        }
    }

    var payload: String {
        switch self {
        case .command: return "status"
        case .link: return "demo"
        default: return ""
        }
    }

    func invocation(plugin: String, trigger: String?) -> String {
        switch self {
        case .command: return "/\(trigger ?? "") \(payload)"
        case .link: return "tg://plugin?id=\(plugin)&route=\(trigger ?? "")&payload=\(payload)"
        default: return ""
        }
    }

    static func contentSize(surface: CGSize, chromeHeight: CGFloat, showsPlugin: Bool) -> CGSize {
        CGSize(width: chromeWidth(surface: surface), height: chromeHeight + (showsPlugin ? surface.height + 14 : 0))
    }

    static func chromeWidth(surface: CGSize) -> CGFloat {
        max(420, surface.width + 28)
    }
}

struct StudioStageLog {
    static let limit = 40
    static let visibleLimit = 8

    private(set) var lines: [String] = []

    var visible: [(key: String, text: String)] {
        let shown = lines.suffix(Self.visibleLimit)
        return zip(shown.indices, shown).map { (key: "\($0)", text: $1) }
    }

    mutating func append(_ line: String) {
        lines.append(line)
        lines.removeFirst(max(0, lines.count - Self.limit))
    }
}

enum StudioBubbleLayout {
    static let cardSize = CGSize(width: 376, height: 488)
    static let margin: CGFloat = 32
    static let size = CGSize(width: cardSize.width + 2 * margin, height: cardSize.height + 2 * margin)

    static func frame(in host: CGSize) -> CGRect {
        CGRect(x: host.width - 16 + margin - size.width, y: 42 - margin, width: size.width,
               height: max(0, min(size.height, host.height - 110 + 2 * margin)))
    }
}

import AppKit

class ChatListRow {
    let initialSize: NSSize
    init(_ size: NSSize) { initialSize = size }
    var stableId: AnyHashable { 0 }
    var height: CGFloat { 0 }
    func viewClass() -> AnyClass { NSView.self }
    var accessibilityLabel: String? { nil }
    var accessibilityIsSpacer: Bool { false }
}

typealias ChatListEmptyRowView = NSView
func remainingTableHeight(for item: ChatListRow) -> CGFloat { 0 }
protocol AccountContextProtocol {}
struct RowContext: AccountContextProtocol {}
enum PeerListMode { case chats, forum }
enum SplitViewState { case dual, minimisize }

enum TestFontSize { case text, title }
extension NSFont {
    static func normal(_ size: TestFontSize) -> NSFont { .systemFont(ofSize: 14) }
    static func medium(_ size: TestFontSize) -> NSFont { .systemFont(ofSize: 14, weight: .medium) }
    static func bold(_ size: TestFontSize) -> NSFont { .boldSystemFont(ofSize: 14) }
}

struct RowTheme {
    struct Colors {
        let text = NSColor.labelColor
        let link = NSColor.linkColor
        let grayText = NSColor.secondaryLabelColor
    }
    let colors = Colors()
}
let theme = RowTheme()
let presentation = theme
extension String {
    var nsstring: NSString { self as NSString }
}

enum L {
    enum chatList {
        static let filterEmpty = "Missing bundled ordinary-folder text"
        static let emptyForum = "Empty forum"
        static let emptyText = "Empty chat list"
    }
}

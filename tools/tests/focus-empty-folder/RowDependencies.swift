import AppKit

class TableRowItem {
    init(_ size: NSSize) {}
    var stableId: AnyHashable { 0 }
    var height: CGFloat { 0 }
    func viewClass() -> AnyClass { NSView.self }
    var accessibilityLabel: String? { nil }
    var accessibilityIsSpacer: Bool { false }
}

typealias ChatListEmptyRowView = NSView
func remainingTableHeight(for item: TableRowItem) -> CGFloat { 0 }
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

struct RowStrings {
    let chatListFilterEmpty = "Missing bundled ordinary-folder text"
    let chatListEmptyForum = "Empty forum"
    let chatListEmptyText = "Empty chat list"
}
func strings() -> RowStrings { RowStrings() }

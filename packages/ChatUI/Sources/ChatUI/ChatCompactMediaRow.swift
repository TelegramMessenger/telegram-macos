import Cocoa

protocol ChatCompactMediaHostedRow: ChatCompactMediaChromeRow {
    var geometry: ChatCompactMediaGeometry { get }
    var fullDate: String { get }
    var caption: ChatHostSelectableText? { get }
    var date: ChatHostSelectableText { get }
    var backdrop: ChatLoomBubbleBackdrop? { get }
    var pill: ChatLoomVisualBubble.Pill? { get }
    func select(at point: CGPoint?, selected: Bool?)
    var reactionsFrame: CGRect? { get }
}

extension ChatCompactMediaHostedRow {
    var reactionsFrame: CGRect? { nil }
}

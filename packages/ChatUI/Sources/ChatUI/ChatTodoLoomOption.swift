import Cocoa
import TelegramCore

struct ChatTodoLoomOption {
    let nameText: ChatDrawnSelectableText
    let author: ChatDrawnSelectableText?
    let isSelected: Bool
    let canFinish: Bool
    let peer: EnginePeer?
    let contentSize: NSSize
    let leftOptionInset: CGFloat
}

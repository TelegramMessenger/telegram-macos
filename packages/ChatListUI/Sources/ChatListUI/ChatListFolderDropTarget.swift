import Cocoa
import TelegramCore
import TelegramContext
import TelegramTheme
import LoomCore
import LoomUI

public final class ChatListFolderDropTarget {
    private let surface: ChatListFolderDropSurface

    public init(context: any AccountContextProtocol, view: LoomView, scrollId: String, horizontal: Bool, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [CGImage?]) -> ChatListFolderDropAppearance? = { _, _ in nil }, selectionFrame: @escaping () -> (ChatListFilter, NSRect)? = { nil }) {
        let filter: (Int32) -> ChatListFilter? = { id in
            targets().first(where: { ChatListUIHooks.shared.chatListFilterId($0.0) == id })?.0
        }
        let policy = ChatListFolderDropSurface.Policy(isFrozen: { context.isFrozen }, canScroll: {
            ChatListFolderDrop.canScroll($0, context: context)
        }, revision: {
            ChatListFolderDrop.revision($0)
        }, validate: { sender, id in
            guard let filter = filter(id) else { return [] }
            return ChatListFolderDrop.validate(sender, context: context, filter: filter)
        }, perform: { sender, id, destination, completed in
            guard let filter = filter(id) else { return false }
            return ChatListFolderDrop.perform(sender, context: context, filter: filter, destination: destination, completed: completed)
        }, backdropColor: {
            theme.colors.accent.withAlphaComponent(0.14).cgColor
        }, maskColor: { theme.colors.text })
        surface = ChatListFolderDropSurface(policy: policy, view: view, scrollId: scrollId, horizontal: horizontal, targets: {
            targets().map { (ChatListUIHooks.shared.chatListFilterId($0.0), $0.1, $0.2) }
        }, appearance: appearance, selectionFrame: {
            selectionFrame().map { (ChatListUIHooks.shared.chatListFilterId($0.0), $0.1) }
        })
    }

    static func stripTargets(_ tabs: [ChatListFilter], in view: LoomView) -> [(ChatListFilter, String, [String])] {
        let present = Set(view.elements(where: { $0.style.id.hasPrefix("folder.title.") || $0.style.id.hasPrefix("folder.badge.") }).map(\.style.id))
        return tabs.map { filter in
            let id = String(ChatListUIHooks.shared.chatListFilterId(filter))
            return (filter, "folder." + id, ["folder.title." + id, "folder.badge." + id].filter { present.contains($0) })
        }
    }

    public func update(_ sender: NSDraggingInfo) -> NSDragOperation { surface.update(sender) }
    public func perform(_ sender: NSDraggingInfo) -> Bool { surface.perform(sender) }
    public func exit() { surface.exit() }
}

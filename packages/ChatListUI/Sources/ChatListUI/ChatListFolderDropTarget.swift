import TelegramCore; import Foundation; import LoomApp
import TelegramContext
import LoomUI
import InputDataUI

public final class ChatListFolderDropTarget {
    private let surface: ChatListFolderDropSurface

    public init?(context: any AccountContextProtocol, screen: LoomScreenController, scrollId: String, horizontal: Bool, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> ChatListFolderDropAppearance? = { _, _ in nil }, selectionFrame: @escaping () -> (ChatListFilter, NSRect)? = { nil }) {
        guard let view = screen.platformView else { return nil }
        let filter: (Int32) -> ChatListFilter? = { id in
            targets().first(where: { $0.0.folderId == id })?.0
        }
        let policy = ChatListFolderDropSurface.Policy(isFrozen: { context.isFrozen }, follows: {
            ChatListFolderDrop.accepts($0, context: context)
        }, validate: { source, id in
            guard let filter = filter(id) else { return false }
            return ChatListFolderDrop.accepts(source, context: context, filter: filter)
        }, perform: { source, id, destination, completed in
            guard let filter = filter(id) else { return false }
            return ChatListFolderDrop.perform(source, context: context, filter: filter, destinationFrame: destination, completed: completed)
        })
        surface = ChatListFolderDropSurface(policy: policy, view: view, scrollId: scrollId, horizontal: horizontal, targets: {
            targets().map { ($0.0.folderId, $0.1, $0.2) }
        }, appearance: appearance, selectionFrame: {
            selectionFrame().map { ($0.0.folderId, $0.1) }
        })
    }

    static func stripTargets(_ tabs: [ChatListFilter], in page: any LoomPageView) -> [(ChatListFilter, String, [String])] {
        return tabs.map { filter in
            let id = String(filter.folderId)
            return (filter, "folder." + id, ["folder.title." + id, "folder.badge." + id].filter { page.pageRect(id: $0) != nil })
        }
    }

    public func handle(_ event: String, _ args: [Value]) {
        guard event == "chatDrag" || event == "chatDrop", args.count == 2 else { return }
        guard let source = ChatListFolderDragSource.current, source.token == args[1].text else { return surface.exit() }
        if event == "chatDrop" { return Int32(args[0].text).map { surface.perform(source, on: $0) } ?? surface.exit() }
        source.follower = args[0].isTruthy ? surface : nil
        if args[0].isTruthy { surface.update(source) } else { surface.exit() }
    }
    public func exit() { surface.exit() }
}

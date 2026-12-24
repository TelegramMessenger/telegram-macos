import TelegramCore; import Foundation; import LoomCore; import PlatformServices
import TelegramContext
import LoomUI

public final class ChatListFolderDropTarget: PlatformDropHandler {
    public let dropTypes = [ChatListFolderDrop.pasteboardType]
    private let surface: ChatListFolderDropSurface

    public init(context: any AccountContextProtocol, view: LoomView, scrollId: String, horizontal: Bool, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> ChatListFolderDropAppearance? = { _, _ in nil }, selectionFrame: @escaping () -> (ChatListFilter, NSRect)? = { nil }) {
        let filter: (Int32) -> ChatListFilter? = { id in
            targets().first(where: { $0.0.folderSharingId == id })?.0
        }
        let policy = ChatListFolderDropSurface.Policy(isFrozen: { context.isFrozen }, canScroll: {
            ChatListFolderDrop.canScroll($0, context: context)
        }, revision: {
            ChatListFolderDrop.revision($0)
        }, validate: { sender, id in
            guard let filter = filter(id) else { return false }
            return ChatListFolderDrop.validate(sender, context: context, filter: filter)
        }, perform: { sender, id, destination, completed in
            guard let filter = filter(id) else { return false }
            return ChatListFolderDrop.perform(sender, context: context, filter: filter, destinationFrame: destination, completed: completed)
        })
        surface = ChatListFolderDropSurface(policy: policy, view: view, scrollId: scrollId, horizontal: horizontal, targets: {
            targets().map { ($0.0.folderSharingId, $0.1, $0.2) }
        }, appearance: appearance, selectionFrame: {
            selectionFrame().map { ($0.0.folderSharingId, $0.1) }
        })
    }

    static func stripTargets(_ tabs: [ChatListFilter], in view: LoomView) -> [(ChatListFilter, String, [String])] {
        let present = Set(view.elements(where: { $0.style.id.hasPrefix("folder.title.") || $0.style.id.hasPrefix("folder.badge.") }).map(\.style.id))
        return tabs.map { filter in
            let id = String(filter.folderSharingId)
            return (filter, "folder." + id, ["folder.title." + id, "folder.badge." + id].filter { present.contains($0) })
        }
    }

    public func accepts(_ drop: PlatformDrop) -> Bool { surface.update(drop) }
    public func receive(_ drop: PlatformDrop) -> Bool { surface.perform(drop) }
    public func exit() { surface.exit() }
}

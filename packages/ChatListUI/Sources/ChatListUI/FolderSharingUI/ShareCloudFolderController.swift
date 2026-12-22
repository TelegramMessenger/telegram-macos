import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore

public final class FolderLinkBinding: LoomBoundLibrary {
    public let id: Int32
    public let link: ExportedChatFolderLink?
    public let included: [PeerId]
    public let exposed: [PeerId]
    public var saved: ExportedChatFolderLink?
    public var deleted = false

    private let filter: ChatListFilter, updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let filter: ChatListFilter = arguments.native("filter"),
              let updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = arguments.native("updated") else { return nil }
        (self.filter, self.updated, link) = (filter, updated, arguments.native("link"))
        let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
        id = filter.folderSharingId
        included = (filter.data?.includePeers.peers ?? []).filter { visibility.isVisible($0) }
        exposed = (link?.peerIds ?? []).filter { visibility.isVisible($0) }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["folderName"] = filter.data == nil ? .null : .string(filter.title)
        screen.state["includedIds"] = .record(included.reduce(into: [:]) { $0[String($1.toInt64())] = .bool(true) })
        screen.state["link"] = link.map { ["url": .string($0.link), "title": .string($0.title), "peers": exposed.loomValue] } ?? .null
    }

    public func finish(_ result: Value) {
        guard let link else { return }
        if result == "saved", let saved { updated(link, saved) }
        if result == "deleted", deleted { updated(link, nil) }
    }
}

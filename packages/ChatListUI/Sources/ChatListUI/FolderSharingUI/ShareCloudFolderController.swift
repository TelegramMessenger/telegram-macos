import FeatureNavigation
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore

public final class FolderLinkBinding {
    public let id: Int32
    public let link: ExportedChatFolderLink?
    public let included: [PeerId]
    public let exposed: [PeerId]
    public var saved: ExportedChatFolderLink?
    public var deleted = false

    init(context: any AccountContextProtocol, filter: ChatListFilter, link: ExportedChatFolderLink?) {
        let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
        id = filter.folderSharingId
        self.link = link
        included = (filter.data?.includePeers.peers ?? []).filter { visibility.isVisible($0) }
        exposed = (link?.peerIds ?? []).filter { visibility.isVisible($0) }
    }
}

func folderLink(_ args: LoomScreenArguments) -> LoomScreenConfiguration? {
    guard let context = args.context, let filter: ChatListFilter = args.native("filter"),
          let updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = args.native("updated") else { return nil }
    let link: ExportedChatFolderLink? = args.native("link")
    let binding = FolderLinkBinding(context: context, filter: filter, link: link)
    let state: [String: Value] = [
        "folderName": filter.data == nil ? .null : .string(filter.title),
        "includedIds": .record(binding.included.reduce(into: [:]) { $0[String($1.toInt64())] = .bool(true) }),
        "link": link.map { ["url": .string($0.link), "title": .string($0.title), "peers": .list(binding.exposed.map { .string(String($0.toInt64())) })] } ?? .null
    ]
    return LoomScreenConfiguration(state: state, meta: link == nil ? ["button": .null] : [:], onResult: { result in
        guard let link else { return }
        if result == "saved", let saved = binding.saved { updated(link, saved) }
        if result == "deleted", binding.deleted { updated(link, nil) }
    }, configure: { _ = ($0 as? LoomScreenModal)?.screen.hostObject("folderLink") { binding } })
}

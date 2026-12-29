import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

public final class FolderLinkBinding: LoomBoundLibrary, LoomAppDataHost {
    public let id: Int32
    public let link: ExportedChatFolderLink?
    public let included: [EnginePeer.Id]
    public let exposed: [EnginePeer.Id]
    public var saved: ExportedChatFolderLink?
    public var deleted = false

    private let context: any AccountContextProtocol
    private let avatars: any LoomPeerAvatarSource
    private let filter: ChatListFilter, updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let filter: ChatListFilter = arguments.native("filter"),
              let updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void = arguments.native("updated") else { return nil }
        (self.context, self.filter, self.updated, link) = (context, filter, updated, arguments.native("link"))
        avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let visibility = HiddenChatsContext.context(for: context.account).current
        id = filter.folderId
        included = (filter.data?.includePeers.peers ?? []).filter { visibility.isVisible($0) }
        exposed = (link?.peerIds ?? []).filter { visibility.isVisible($0) }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.images = avatars
        screen.state["folderName"] = filter.data == nil ? .null : .string(filter.title)
        screen.state["includedIds"] = .record(included.reduce(into: [:]) { $0[String($1.toInt64())] = .bool(true) })
        screen.state["link"] = link.map { ["url": .string($0.link), "title": .string($0.title), "peers": exposed.loomValue] } ?? .null
    }

    public func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case .linkPeers = request.fields else { return {} }
        var seen = Set<EnginePeer.Id>()
        let ids = (exposed + included).filter { seen.insert($0).inserted }
        let list = context.engine.data.subscribe(EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        let visibility = HiddenChatsContext.context(for: context.account).visibility
        let records = LoomAppDataRecords(accountPeerId: context.account.peerId)
        return (combineLatest(list, visibility) |> deliverOnMainQueue).start(next: { [avatars] items, visibility in
            let peers = items.compactMap { $0 }.filter { visibility.isVisible($0.id) && ($0._asPeer() as? TelegramGroup)?.migrationReference == nil }
            avatars.update(peers.map { $0._asPeer() })
            let rows = peers.map { peer in records.peer(peer, presence: nil) { $0["eligible"] = .bool(peerCanBeSharedInFolder(peer._asPeer())) } }
            update(["ready": true, "peers": .list(rows)])
        }).dispose
    }

    public func write(_ request: LoomWriteRequest, call: LoomCall) {
        switch request.fields {
        case let .editLink(title, peers): editFolderLink(title, peers, call)
        case .deleteLink:
            guard let link else { return call.fail("failed") }
            call.complete(context.engine.peers.deleteChatFolderLink(filterId: id, link: link) |> map { _ -> Void in } |> then(.single(())), value: { [weak self] _ in
                self?.saved = nil
                self?.deleted = true
                return "deleted"
            })
        default: call.fail("failed")
        }
    }

    private func editFolderLink(_ title: String, _ peers: [Value], _ call: LoomCall) {
        guard let link else { return call.fail("failed") }
        let selected = Set(peers.compactMap(EnginePeer.Id.init(loomArgument:))), original = Set(link.peerIds), additions = selected.subtracting(original), removals = original.intersection(exposed).subtracting(selected)
        guard !selected.isEmpty, additions.isSubset(of: included), selected.intersection(original).isSubset(of: exposed) else { return call.fail("failed") }
        let engine = context.engine, visibility = HiddenChatsContext.context(for: context.account).visibility
        let latest = additions.isEmpty && removals.isEmpty ? .single(nil) : engine.peers.getExportedChatFolderLinks(id: id) |> castError(String.self) |> mapToSignal { links -> Signal<[EnginePeer.Id]?, String> in
            guard let now = links?.first(where: { $0.slug == link.slug })?.peerIds else { return .fail("failed") }
            return .single(now.filter { !removals.contains($0) } + additions.subtracting(now).sorted())
        }
        let request = latest |> mapToSignal { [id] changed -> Signal<ExportedChatFolderLink, String> in
            combineLatest(engine.data.get(EngineDataMap((changed ?? []).map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))), visibility) |> take(1) |> castError(String.self) |> mapToSignal { peers, visibility in
                for peerId in changed ?? [] {
                    guard let peer = peers[peerId] ?? nil, PeerReference(peer._asPeer()) != nil else { return .fail("unresolved") }
                    if additions.contains(peerId) && (!visibility.isVisible(peerId) || !peerCanBeSharedInFolder(peer._asPeer())) { return .fail("failed") }
                }
                return engine.peers.editChatFolderLink(filterId: id, link: link, title: title == link.title ? nil : title, peerIds: changed, revoke: false) |> mapError { _ in "failed" }
            }
        }
        call.complete(request, value: { [weak self] saved in
            self?.saved = saved
            self?.deleted = false
            return "saved"
        }, error: Value.string)
    }

    public func finish(_ result: Value) {
        guard let link else { return }
        if result == "saved", let saved { updated(link, saved) }
        if result == "deleted", deleted { updated(link, nil) }
    }
}

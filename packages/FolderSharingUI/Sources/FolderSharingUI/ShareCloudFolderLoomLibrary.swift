import Cocoa
import HiddenChatHooks
import PeerAvatarHooks
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

enum ShareCloudFolderLoomLibrary {
    static func make(
        context: any AccountContextProtocol,
        environment: FolderSharingUIEnvironment,
        filter: ChatListFilter,
        link: ExportedChatFolderLink?,
        updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void
    ) -> (state: [String: Value], meta: [String: Value], libraries: LoomLibraries, images: any FeaturePeerAvatarSource, onResult: (Value) -> Void) {
        let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
        let linkIds = link?.peerIds ?? []
        let visibleLinkIds = linkIds.filter { visibility.isVisible($0) }
        let hiddenLinkIds = Set(linkIds).subtracting(visibleLinkIds)
        let visibleIncludedIds = (filter.data?.includePeers.peers ?? []).filter { visibility.isVisible($0) }
        let ids = filter.data == nil ? [] : (visibleLinkIds + visibleIncludedIds).uniqueElements
        let libraries = LoomLibraries([LoomTelegramLibraries.shareCloudFolder])
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let request = ShareCloudFolderLinkRequest()

        libraries.implementSource("shareCloudFolder.peers") { _, _, update in
            let peers = ids.isEmpty ? Signal<[Peer?], NoError>.single([]) : combineLatest(ids.map {
                folderSharingPeerView(peerId: $0, postbox: context.account.postbox)
            })
            let disposable = (peers |> deliverOnMainQueue).start(next: { peers in
                let visible = peers.compactMap { $0 }.filter { ($0 as? TelegramGroup)?.migrationReference == nil }
                avatars.update(visible)
                request.eligibleIds.formUnion(visible.filter { peerCanBeSharedInFolder($0) }.map(\.id))
                update(peerData(visible))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("shareCloudFolder.copy") { _, _ in
            if let link { environment.copyToClipboard(link.link) }
        }
        libraries.implementAction("shareCloudFolder.share") { _, _ in
            if let link { environment.shareLink(link.link) }
        }
        libraries.implementAction("shareCloudFolder.rename") { args, call in
            guard link != nil else { return }
            environment.promptLinkName(initialText: args[1].text) { name in
                call.send(args[0].text, [.string(name)])
            }
        }
        libraries.implementAction("shareCloudFolder.save") { args, call in
            let event = args[0].text
            let selected = Set(args[2].asList?.map(\.text) ?? [])
            let allowed = request.eligibleIds.union(visibleLinkIds)
            let visibleIds = allowed.filter { selected.contains(String($0.toInt64())) }
            guard let link, !visibleIds.isEmpty, Set(visibleIds.map { String($0.toInt64()) }) == selected else {
                call.send(event, [.string("failed")])
                return
            }
            let chosen = visibleIds.union(hiddenLinkIds)
            let peerIds = linkIds.filter { chosen.contains($0) } + visibleIds.subtracting(linkIds).sorted()
            let edit = folderSharingEditLink(context: context, filterId: filter.folderSharingId, link: link, title: args[1].text, peerIds: Set(peerIds) == Set(linkIds) ? nil : peerIds)
            request.start(edit, window: context.window, event: event, call: call)
        }
        libraries.implementAction("shareCloudFolder.delete") { args, call in
            guard let link else { return }
            let deletion = context.engine.peers.deleteChatFolderLink(filterId: filter.folderSharingId, link: link)
            let outcome = Signal<ShareCloudFolderLinkResult, NoError> { subscriber in
                deletion.start(error: { _ in
                    subscriber.putNext(.failed)
                    subscriber.putCompletion()
                }, completed: {
                    subscriber.putNext(.deleted)
                    subscriber.putCompletion()
                })
            }
            request.start(outcome, window: context.window, event: args[0].text, call: call)
        }

        return (input(filter: filter, link: link, visibleLinkIds: visibleLinkIds, visibleIncludedIds: visibleIncludedIds), presentation(link), libraries, avatars, { value in
            guard let link else { return }
            request.finish(value, original: link, updated: updated)
        })
    }

    static func input(filter: ChatListFilter, link: ExportedChatFolderLink?, visibleLinkIds: [PeerId], visibleIncludedIds: [PeerId]) -> [String: Value] {
        let includedIds = visibleIncludedIds.reduce(into: [String: Value]()) { ids, id in
            ids[String(id.toInt64())] = .bool(true)
        }
        return [
            "folderName": filter.data == nil ? .null : .string(filter.title),
            "includedIds": .record(includedIds),
            "link": link.map { link in
                .record([
                    "url": .string(link.link),
                    "title": .string(link.title),
                    "peers": .list(visibleLinkIds.map { .string(String($0.toInt64())) }),
                ])
            } ?? .null,
        ]
    }

    static func presentation(_ link: ExportedChatFolderLink?) -> [String: Value] {
        link == nil ? ["button": .null] : [:]
    }

    static func peerData(_ peers: [Peer]) -> Value {
        let records = peers.map { peer -> Value in
            .record([
                "id": .string(String(peer.id.toInt64())),
                "title": .string(FeaturePeerAvatars.peerDisplayTitle(peer)),
                "eligible": .bool(peerCanBeSharedInFolder(peer)),
                "bot": .bool(peer.isBot),
                "user": .bool(peer.isUser),
                "channel": .bool(peer.isChannel),
            ])
        }
        return .record(["ready": .bool(true), "peers": .list(records)])
    }
}

private enum ShareCloudFolderLinkResult {
    case saved(ExportedChatFolderLink)
    case deleted
    case failed
    case unresolved

    var status: String {
        switch self {
        case .saved: return "saved"
        case .deleted: return "deleted"
        case .failed: return "failed"
        case .unresolved: return "unresolved"
        }
    }
}

private func folderSharingEditLink(context: any AccountContextProtocol, filterId: Int32, link: ExportedChatFolderLink, title: String, peerIds: [PeerId]?) -> Signal<ShareCloudFolderLinkResult, NoError> {
    let resolved: Signal<Bool, NoError>
    if let peerIds {
        resolved = context.engine.data.get(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
        |> map { peers in
            peerIds.allSatisfy { id in
                guard let peer = peers[id] ?? nil else { return false }
                return PeerReference(peer._asPeer()) != nil
            }
        }
    } else {
        resolved = .single(true)
    }
    return resolved |> mapToSignal { resolved -> Signal<ShareCloudFolderLinkResult, NoError> in
        guard resolved else {
            return .single(.unresolved)
        }
        return context.engine.peers.editChatFolderLink(filterId: filterId, link: link, title: title, peerIds: peerIds, revoke: false)
        |> map { ShareCloudFolderLinkResult.saved($0) }
        |> `catch` { _ -> Signal<ShareCloudFolderLinkResult, NoError> in .single(.failed) }
    }
}

private final class ShareCloudFolderLinkRequest {
    private let disposable = MetaDisposable()
    private var result: ShareCloudFolderLinkResult?
    var eligibleIds: Set<PeerId> = []

    func start(_ signal: Signal<ShareCloudFolderLinkResult, NoError>, window: Window, event: String, call: LoomCall) {
        result = nil
        var delivered = false
        let tracked = signal |> afterDisposed {
            DispatchQueue.main.async {
                if !delivered { call.send(event, [.string("cancelled")]) }
            }
        }
        disposable.set(showModalProgress(signal: tracked, for: window).start(next: { [weak self] result in
            delivered = true
            self?.result = result
            call.send(event, [.string(result.status)])
        }))
    }

    func finish(_ value: Value, original: ExportedChatFolderLink, updated: (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) {
        guard let result, value.asString == result.status else { return }
        self.result = nil
        switch result {
        case let .saved(link): updated(original, link)
        case .deleted: updated(original, nil)
        case .failed, .unresolved: break
        }
    }

    deinit {
        disposable.dispose()
    }
}

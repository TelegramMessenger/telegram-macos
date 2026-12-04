import Cocoa
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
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
    ) -> (state: [String: Value], meta: [String: Value], libraries: LoomLibraries, images: LoomPeerAvatars, onResult: (Value) -> Void) {
        let visibility = HiddenChatsContext.context(for: context.account).current
        let linkIds = link?.peerIds ?? []
        let visibleLinkIds = linkIds.filter { visibility.isVisible($0) }
        let hiddenLinkIds = Set(linkIds).subtracting(visibleLinkIds)
        let included = filter.data?.includePeers.peers ?? []
        let includedIds = Set(included)
        let ids = filter.data == nil ? [] : (linkIds + included).uniqueElements.filter { visibility.isVisible($0) }
        let libraries = LoomLibraries([LoomTelegramLibraries.shareCloudFolder])
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let request = ShareCloudFolderLinkRequest()

        libraries.implementSource("shareCloudFolder.peers") { _, _, update in
            let peers = ids.isEmpty ? Signal<[Peer?], NoError>.single([]) : combineLatest(ids.map {
                folderSharingPeerView(peerId: $0, postbox: context.account.postbox)
            })
            let disposable = (peers |> deliverOnMainQueue).start(next: { peers in
                let visible = peers.compactMap { $0 }.filter { ($0 as? TelegramGroup)?.migrationReference == nil }
                avatars.update(visible)
                request.eligibleIds.formUnion(visible.filter { peerCanBeSharedInFolder($0) }.map(\.id))
                request.peerNames = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0.displayTitle) })
                update(peerData(visible, included: includedIds))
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
            let allowed = request.eligibleIds.union(linkIds)
            let visibleIds = allowed.filter { !hiddenLinkIds.contains($0) && selected.contains(String($0.toInt64())) }
            guard let link, !visibleIds.isEmpty, Set(visibleIds.map { String($0.toInt64()) }) == selected else {
                call.send(event, [.string("failed")])
                return
            }
            let peerIds = visibleIds.union(hiddenLinkIds)
            let edit = folderSharingEditLink(context: context, filterId: filter.folderSharingId, link: link, title: args[1].text, selected: peerIds)
                |> map { ShareCloudFolderLinkResult.saved($0) }
                |> `catch` { error -> Signal<ShareCloudFolderLinkResult, NoError> in
                    switch error {
                    case let .unresolvedPeers(ids):
                        return .single(.unresolved(ids))
                    case .generic:
                        return .single(.failed)
                    }
                }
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

        return (input(filter: filter, link: link, visibleLinkIds: visibleLinkIds), presentation(link), libraries, avatars, { value in
            guard let link else { return }
            request.finish(value, original: link, updated: updated)
        })
    }

    static func input(filter: ChatListFilter, link: ExportedChatFolderLink?, visibleLinkIds: [PeerId]) -> [String: Value] {
        [
            "folderName": .string(filter.title),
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

    static func peerData(_ peers: [Peer], included: Set<PeerId>) -> Value {
        let sorted = peers.filter { peerCanBeSharedInFolder($0) } + peers.filter { !peerCanBeSharedInFolder($0) }
        let records = sorted.map { peer -> Value in
            .record([
                "id": .string(String(peer.id.toInt64())),
                "avatar": .string(LoomPeerAvatars.name(peer.id)),
                "title": .string(peer.displayTitle),
                "eligible": .bool(peerCanBeSharedInFolder(peer)),
                "included": .bool(included.contains(peer.id)),
                "kind": .string(peer.isBot ? "bot" : peer.isUser ? "user" : peer.isChannel ? "channel" : "group"),
            ])
        }
        return .record(["ready": .bool(true), "peers": .list(records)])
    }
}

private enum ShareCloudFolderLinkResult {
    case saved(ExportedChatFolderLink)
    case deleted
    case failed
    case unresolved([PeerId])

    var status: String {
        switch self {
        case .saved: return "saved"
        case .deleted: return "deleted"
        case .failed: return "failed"
        case .unresolved: return "unresolved"
        }
    }
}

private final class ShareCloudFolderLinkRequest {
    private let disposable = MetaDisposable()
    private var result: ShareCloudFolderLinkResult?
    var eligibleIds: Set<PeerId> = []
    var peerNames: [PeerId: String] = [:]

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
            if case let .unresolved(ids) = result {
                let names = ids.map { id in
                    if let name = self?.peerNames[id], !name.isEmpty {
                        return name
                    }
                    return L.shareFolder.unresolvedPeerId("\(id.toInt64())")
                }
                call.send("unresolvedPeers", [.string(L.shareFolder.unresolvedPeers(names.joined(separator: ", ")))])
            }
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

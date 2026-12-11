import Cocoa
import PeerAvatarHooks
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum FolderSharingLoomLibrary {
    static func input(_ content: JoinCloudFolderMode) -> Value {
        let mode: String
        let filter: ChatListFilter?
        switch content {
        case .join:
            mode = "join"
            filter = nil
        case .joinChats:
            mode = "updates"
            filter = nil
        case let .remove(value, _, _):
            mode = "remove"
            filter = value
        case let .sharedLinks(value, _):
            mode = "links"
            filter = value
        }

        let title = filter != nil && filter?.data == nil ? nil : content.title
        let joined = content.alreadyMemberPeerIds
        return .record([
            "mode": .string(mode),
            "name": title.map(Value.string) ?? .null,
            "nameSpans": title.map { titleSpans($0, entities: content.titleEntities) } ?? .null,
            "localFilterId": content.localFilterId.map { .int(Int($0)) } ?? .null,
            "hasSharedLinks": .bool(filter?.data?.hasSharedLinks == true),
            "defaultSelection": content.initialSelection.map { .list($0.map { .string(String($0.toInt64())) }) } ?? .null,
            "peers": .list(content.peers.map { peer in
                .record([
                    "id": .string(String(peer.id.toInt64())),
                    "title": .string(FeaturePeerAvatars.peerDisplayTitle(peer)),
                    "joined": .bool(joined.contains(peer.id)),
                    "isChannel": .bool(peer.isChannel),
                    "isForum": .bool(peer.isForum),
                ])
            }),
        ])
    }

    static func presentation(_ content: JoinCloudFolderMode) -> [String: Value] {
        if case .sharedLinks = content {
            return ["button": .null, "analytics": .string("settings.folders.sharing.links")]
        }
        return [:]
    }

    static func make(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, content: JoinCloudFolderMode) -> (libraries: LoomLibraries, images: any FeaturePeerAvatarSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.folderSharing])
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let store = FolderSharingLinkStore(content.inviteLinks ?? [])
        let joinRequest = FolderSharingRequest()
        let createRequest = FolderSharingRequest()
        let peers = content.peers

        avatars.update(peers)
        libraries.implementSource("folderSharing.memberCounts") { _, _, update in
            guard !peers.isEmpty else { return {} }
            let items = peers.map { TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: $0.id) }
            let disposable = (context.engine.data.get(EngineDataMap(items)) |> deliverOnMainQueue).start(next: { counts in
                var record: [String: Value] = [:]
                for (id, count) in counts {
                    if let count {
                        record[String(id.toInt64())] = .int(count)
                    }
                }
                update(.record(record))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("folderSharing.links") { _, _, update in
            let disposable = store.values.get().start(next: { update(.list($0)) })
            return { disposable.dispose() }
        }
        libraries.implementAction("folderSharing.join") { args, call in
            let ids = peerIds(args[1], peers: peers)
            let signal: Signal<[Value], JoinChatFolderLinkError>
            switch content {
            case let .join(slug, _):
                signal = context.engine.peers.joinChatFolderLink(slug: slug, peerIds: ids)
                |> map { result in [.string(""), .int(Int(result.folderId)), .string(result.title.text), .int(result.newChatCount)] }
            case let .joinChats(updates, _, filter):
                signal = Signal { subscriber in
                    context.engine.peers.joinAvailableChatsInFolder(updates: updates, peerIds: ids).start(error: subscriber.putError, completed: {
                        subscriber.putNext([.string(""), .null, filter.data == nil ? .null : .string(filter.title), .int(ids.count)])
                        subscriber.putCompletion()
                    })
                }
            case .remove, .sharedLinks:
                return
            }

            let reply = args[0].text
            var delivered = false
            let tracked = signal |> afterDisposed {
                DispatchQueue.main.async {
                    if !delivered {
                        call.send(reply, [.string("cancelled")])
                    }
                }
            }
            let result = showModalProgress(signal: tracked, for: context.window)
                |> `catch` { error -> Signal<[Value], NoError> in .single([.string(joinError(error))]) }
            joinRequest.disposable.set(result.start(next: { values in
                delivered = true
                call.send(reply, values)
            }))
        }
        libraries.implementAction("folderSharing.dismissUpdates") { _, _ in
            guard case let .joinChats(_, _, filter) = content else { return }
            _ = context.engine.peers.hideChatFolderUpdates(folderId: filter.folderSharingId).startStandalone()
        }
        libraries.implementAction("folderSharing.remove") { args, _ in
            guard case let .remove(filter, _, _) = content else { return }
            _ = context.engine.peers.leaveChatFolder(folderId: filter.folderSharingId, removePeerIds: peerIds(args[0], peers: peers)).startStandalone()
        }
        libraries.implementAction("folderSharing.createLink") { args, call in
            guard case let .sharedLinks(filter, _) = content, let data = filter.data else {
                call.send(args[0].text, [.string("generic")])
                return
            }
            let includedIds = data.includePeers.peers
            let eligible = context.account.postbox.transaction { transaction in
                includedIds.compactMap(transaction.getPeer).contains { peerCanBeSharedInFolder($0) }
            }
            let limits = environment.sharingLimits(current: filter, links: store.visibleLinks)
            let reply = args[0].text
            createRequest.disposable.set((combineLatest(limits, eligible) |> take(1) |> deliverOnMainQueue |> mapToSignal { limits, eligible -> Signal<[Value], NoError> in
                guard eligible else { return .single([.string(""), .null]) }
                if limits.limitFilters { return .single([.string("sharedFolders")]) }
                if limits.limitInvites { return .single([.string("sharedInvites")]) }
                return context.engine.peers.exportChatFolder(filterId: filter.folderSharingId, title: "", peerIds: includedIds)
                |> deliverOnMainQueue
                |> map { link in
                    store.append(link)
                    return [.string(""), .string(link.slug)]
                }
                |> `catch` { error -> Signal<[Value], NoError> in .single([.string(exportError(error))]) }
            }).start(next: { call.send(reply, $0) }))
        }
        libraries.implementAction("folderSharing.openLink") { args, _ in
            guard case let .sharedLinks(filter, _) = content, filter.data != nil else { return }
            let link = args[0] == .null ? nil : store.link(args[0].text)
            guard args[0] == .null || link != nil else { return }
            let controller = ShareCloudFolderController(context: context, environment: environment, filter: filter, link: link, updated: { [weak store] old, updated in
                store?.update(old, with: updated)
            })
            if let controller {
                showModal(with: controller, for: context.window)
            }
        }
        libraries.implementAction("folderSharing.deleteLink") { args, call in
            guard case let .sharedLinks(filter, _) = content, let link = store.link(args[0].text) else { return }
            store.beginDeletion(link)
            let reply = args[1].text
            let request = context.engine.peers.deleteChatFolderLink(filterId: filter.folderSharingId, link: link)
            let disposable = (request |> deliverOnMainQueue).start(error: { [weak store] _ in
                store?.finishDeletion(link, succeeded: false)
                call.send(reply, [.bool(false)])
            }, completed: { [weak store] in
                store?.finishDeletion(link, succeeded: true)
                call.send(reply, [.bool(true)])
            })
            store.deletions.set(disposable, forKey: link.slug)
        }
        libraries.implementAction("folderSharing.copyLink") { args, _ in
            if let link = store.link(args[0].text) {
                environment.copyToClipboard(link.link)
            }
        }
        libraries.implementAction("folderSharing.showLimit") { args, _ in
            switch args[0].text {
            case "folders": environment.showPremiumLimit(.folders)
            case "sharedFolders": environment.showPremiumLimit(.sharedFolders)
            case "sharedInvites": environment.showPremiumLimit(.sharedInvites)
            case "channels": environment.showPremiumLimit(.channels)
            case "inactiveChannels": environment.showInactiveChannels()
            default: break
            }
        }
        libraries.implementAction("folderSharing.notify") { args, _ in
            environment.notify(args[1].text, title: args[0].text)
        }
        libraries.implementAction("folderSharing.showFolder") { args, _ in
            if let id = args[0].asInt, let folderId = Int32(exactly: id) {
                environment.navigateToFilter(folderId)
            }
        }
        return (libraries, avatars)
    }

    private static func peerIds(_ value: Value, peers: [Peer]) -> [PeerId] {
        let selected = Set(value.asList?.map(\.text) ?? [])
        return peers.map(\.id).filter { selected.contains(String($0.toInt64())) }
    }

    private static func titleSpans(_ title: String, entities: [MessageTextEntity]) -> Value {
        let text = title as NSString
        var spans: [Value] = []
        var offset = 0
        for entity in entities.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard case let .CustomEmoji(_, fileId) = entity.type, entity.range.lowerBound >= offset,
                  entity.range.upperBound <= text.length, !entity.range.isEmpty else { continue }
            if entity.range.lowerBound > offset {
                spans.append(.record(["text": .string(text.substring(with: NSRange(location: offset, length: entity.range.lowerBound - offset)))]))
            }
            spans.append(.record(["text": .string(text.substring(with: NSRange(entity.range))), "emoji": .string(String(fileId))]))
            offset = entity.range.upperBound
        }
        if offset < text.length {
            spans.append(.record(["text": .string(text.substring(from: offset))]))
        }
        return .list(spans)
    }

    private static func joinError(_ error: JoinChatFolderLinkError) -> String {
        switch error {
        case .dialogFilterLimitExceeded: return "folders"
        case .sharedFolderLimitExceeded: return "sharedFolders"
        case .tooManyChannels: return "inactiveChannels"
        case .tooManyChannelsInAccount: return "channels"
        case .generic: return "generic"
        }
    }

    private static func exportError(_ error: ExportChatFolderError) -> String {
        switch error {
        case .limitExceeded: return "sharedInvites"
        case .sharedFolderLimitExceeded: return "sharedFolders"
        case .tooManyChannels: return "inactiveChannels"
        case .tooManyChannelsInAccount: return "channels"
        case .someUserTooManyChannels: return "someUserTooManyChannels"
        case .generic: return "generic"
        }
    }
}

private final class FolderSharingRequest {
    let disposable = MetaDisposable()

    deinit {
        disposable.dispose()
    }
}

private final class FolderSharingLinkStore {
    let values = ValuePromise<[Value]>([], ignoreRepeated: true)
    let deletions = DisposableDict<String>()
    private var links: [ExportedChatFolderLink]
    private var deleting: Set<String> = []

    init(_ links: [ExportedChatFolderLink]) {
        self.links = links
        publish()
    }

    deinit {
        deletions.dispose()
    }

    var visibleLinks: [ExportedChatFolderLink] {
        links.filter { !deleting.contains($0.slug) }
    }

    func link(_ slug: String) -> ExportedChatFolderLink? {
        visibleLinks.first { $0.slug == slug }
    }

    func append(_ link: ExportedChatFolderLink) {
        links.append(link)
        publish()
    }

    func update(_ original: ExportedChatFolderLink, with updated: ExportedChatFolderLink?) {
        guard let index = links.firstIndex(where: { $0.link == original.link }) else { return }
        if let updated {
            links[index] = updated
        } else {
            links.remove(at: index)
        }
        publish()
    }

    func beginDeletion(_ link: ExportedChatFolderLink) {
        deleting.insert(link.slug)
        publish()
    }

    func finishDeletion(_ link: ExportedChatFolderLink, succeeded: Bool) {
        deleting.remove(link.slug)
        if succeeded {
            update(link, with: nil)
        }
        publish()
    }

    private func publish() {
        values.set(visibleLinks.map { link in
            .record([
                "id": .string(link.slug),
                "title": .string(link.title),
                "url": .string(link.link),
                "peerIds": .list(link.peerIds.map { .int(Int($0.toInt64())) }),
                "revoked": .bool(link.isRevoked),
            ])
        })
    }
}

import Cocoa
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum CommunityAddLoomLibrary {
    private final class Store {
        var request: MetaDisposable?
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()
        libraries.implementSource("community.addChatMemberCount") { args, _, update in
            guard let peerId = args.first.flatMap(decodePeerId) else { return {} }
            let request = MetaDisposable()
            store.request = request
            let disposable = memberCount(context: context, peerId: peerId) { count in
                update(count.map(Value.int) ?? .null)
            }
            return {
                disposable.dispose()
                request.dispose()
                if store.request === request {
                    store.request = nil
                }
            }
        }
        libraries.implementAction("community.addChat") { args, call in
            guard args.count == 3, let communityId = decodePeerId(args[0]), let peerId = decodePeerId(args[1]), let request = store.request else {
                call.send("addChatResult", [.string("generic")])
                return
            }
            request.set((context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: peerId, action: .link(visible: args[2].isTruthy))
                |> deliverOnMainQueue).start(error: { error in
                    switch error {
                    case .requestCreated:
                        call.send("addChatResult", [.string("requestCreated")])
                    case .peersTooMuch:
                        call.send("addChatResult", [.string("peersTooMuch")])
                    case .adminRequired:
                        call.send("addChatResult", [.string("adminRequired")])
                    case .generic:
                        call.send("addChatResult", [.string("generic")])
                    case let .serverProvided(text):
                        call.send("addChatResult", [.string("serverProvided"), .string(text)])
                    }
                }, completed: {
                    call.send("addChatResult", [.string("added")])
                }))
        }
        return libraries
    }

    static func memberCount(context: any AccountContextProtocol, peerId: PeerId, update: @escaping (Int?) -> Void) -> Disposable {
        let disposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
            |> deliverOnMainQueue).start(next: { cachedData in
                let count: Int?
                if let channel = cachedData as? CachedChannelData {
                    count = channel.participantsSummary.memberCount.map(Int.init)
                } else if let group = cachedData as? CachedGroupData {
                    count = group.participants?.participants.count
                } else {
                    count = nil
                }
                update(count)
            })
        context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
        return disposable
    }

    static func decodePeerId(_ value: Value) -> PeerId? {
        Int64(value.text).map { PeerId($0) }
    }
}

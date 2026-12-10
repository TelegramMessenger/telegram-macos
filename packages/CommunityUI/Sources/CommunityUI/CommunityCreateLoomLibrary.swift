import Cocoa
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum CommunityCreateLoomLibrary {
    private final class Store {
        var request: MetaDisposable?
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()
        libraries.implementSource("community.addChatMemberCount") { args, _, update in
            guard let peerId = args.first.flatMap(CommunityAddLoomLibrary.decodePeerId) else { return {} }
            let request = MetaDisposable()
            store.request = request
            let disposable = CommunityAddLoomLibrary.memberCount(context: context, peerId: peerId) { count in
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
        libraries.implementAction("community.create") { args, call in
            guard args.count == 3, let peerId = CommunityAddLoomLibrary.decodePeerId(args[0]), let request = store.request else {
                call.send("createResult", [.string("generic")])
                return
            }
            request.set((context.engine.peers.createCommunity(title: args[1].text, about: nil, peerId: peerId, visible: args[2].isTruthy)
                |> deliverOnMainQueue).start(next: { _ in
                    call.send("createResult", [.string("created")])
                }, error: { error in
                    switch error {
                    case .adminRequired:
                        call.send("createResult", [.string("adminRequired")])
                    case .generic:
                        call.send("createResult", [.string("generic")])
                    }
                }))
        }
        return libraries
    }
}

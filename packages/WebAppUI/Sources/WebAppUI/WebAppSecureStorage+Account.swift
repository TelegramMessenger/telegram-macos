import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import WebAppState

extension WebAppSecureStorage.Account {
    init(_ context: any AccountContextProtocol) {
        self.init(
            uuid: context.engine.peers.secureBotStorageUuid(),
            activeUuids: context.sharedContext.activeAccounts
                |> take(1)
                |> mapToSignal { _, accountContexts, _ in
                    combineLatest(accountContexts.map { TelegramEngine(account: $0.1).peers.secureBotStorageUuid() }) |> map(Set.init)
                },
            displayName: context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> map { $0?._asPeer().displayTitle ?? "" }
        )
    }
}

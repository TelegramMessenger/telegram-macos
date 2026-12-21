import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public let maximumNumberOfAccounts = 3

private func activeAccountWithPeer(_ account: Account, sharedContext: any SharedAccountContextProtocol) -> Signal<AccountRecordId?, NoError> {
    let peerAndUnread: Signal<(Peer?, Int32), NoError> = combineLatest(
        account.postbox.peerView(id: account.peerId),
        renderedTotalUnreadCount(accountManager: sharedContext.accountManager, postbox: account.postbox)
    ) |> map { view, count in (view.peers[view.peerId], count.0) }
    return peerAndUnread
        |> distinctUntilChanged { arePeersEqual($0.0, $1.0) && $0.1 == $1.1 }
        |> map { $0.0 == nil ? nil : account.id }
}

public func otherActiveAccountCount(context: any AccountContextProtocol) -> Signal<Int, NoError> {
    let sharedContext = context.sharedContext
    return sharedContext.activeAccounts |> mapToSignal { primary, accounts, _ in
        let primaryId = primary?.id
        return combineLatest(accounts.map { activeAccountWithPeer($0.1, sharedContext: sharedContext) }) |> map { ids in
            ids.filter { $0 != nil && $0 != primaryId }.count
        }
    }
}

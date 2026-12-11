import Cocoa
import TelegramContext
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings

public let maximumNumberOfAccounts = 3


private func accountWithPeer(_ account: Account, sharedContext: any SharedAccountContextProtocol) -> Signal<(Account, Peer, Int32)?, NoError> {
    let peerViewSignal = account.postbox.peerView(id: account.peerId)
    let unreadSignal = renderedTotalUnreadCount(accountManager: sharedContext.accountManager, postbox: account.postbox)
    let combined = combineLatest(peerViewSignal, unreadSignal)
    let peerAndUnread: Signal<(Peer?, Int32), NoError> = combined |> map { view, totalUnreadCount -> (Peer?, Int32) in
        return (view.peers[view.peerId], totalUnreadCount.0)
    }
    let distinct: Signal<(Peer?, Int32), NoError> = peerAndUnread |> distinctUntilChanged { lhs, rhs in
        return arePeersEqual(lhs.0, rhs.0) && lhs.1 == rhs.1
    }
    return distinct |> map { peer, totalUnreadCount -> (Account, Peer, Int32)? in
        if let peer = peer {
            return (account, peer, totalUnreadCount)
        } else {
            return nil
        }
    }
}

public func activeAccountsAndPeers(context: any AccountContextProtocol, includePrimary: Bool = false) -> Signal<((Account, Peer)?, [(Account, Peer, Int32)]), NoError> {
    let sharedContext = context.sharedContext
    let activeAccountsSignal = sharedContext.activeAccounts
    return activeAccountsSignal |> mapToSignal { primary, activeAccounts, _ -> Signal<((Account, Peer)?, [(Account, Peer, Int32)]), NoError> in
        var accounts: [Signal<(Account, Peer, Int32)?, NoError>] = []
        for (_, account, _) in activeAccounts {
            accounts.append(accountWithPeer(account, sharedContext: sharedContext))
        }
        let combinedAccounts: Signal<[(Account, Peer, Int32)?], NoError> = combineLatest(accounts)
        return combinedAccounts |> map { accounts -> ((Account, Peer)?, [(Account, Peer, Int32)]) in
            var primaryRecord: (Account, Peer)?
            if let primaryId = primary?.id {
                for case let (account, peer, _)? in accounts where account.id == primaryId {
                    primaryRecord = (account, peer)
                    break
                }
            }
            var accountRecords: [(Account, Peer, Int32)] = []
            for case let record? in accounts {
                if includePrimary || record.0.id != primary?.id {
                    accountRecords.append(record)
                }
            }
            return (primaryRecord, accountRecords)
        }
    }
}

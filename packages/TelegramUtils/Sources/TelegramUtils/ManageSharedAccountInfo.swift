import Foundation
import FoundationUtils
import SwiftSignalKit
import TelegramCore

private func accountInfo(account: Account) -> Signal<StoredAccountInfo, NoError> {
    let peerName = TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> map { peer -> String in
        guard let peer = peer?._asPeer() else { return "" }
        return peer.addressName ?? peer.displayTitle
    }
    let primaryDatacenterId = Int32(account.network.datacenterId)
    let context = account.network.context
    var datacenters: [Int32: AccountDatacenterInfo] = [:]
    for id in context.knownDatacenterIds() {
        guard let authInfo = context.authInfoForDatacenter(withId: id, selector: .persistent), let authKey = authInfo.authKey else { continue }
        let scheme = context.chooseTransportSchemeForConnection(toDatacenterId: id, schemes: context.transportSchemesForDatacenter(withId: id, media: true, enforceMedia: false, isProxy: false))
        var addresses: [AccountDatacenterAddress] = []
        if let address = scheme?.address, let host = address.host {
            addresses.append(AccountDatacenterAddress(host: host, port: Int32(address.port), isMedia: address.preferForMedia, secret: address.secret))
        }
        datacenters[Int32(id)] = AccountDatacenterInfo(masterKey: AccountDatacenterKey(id: authInfo.authKeyId, data: authKey), addressList: addresses)
    }
    return combineLatest(peerName, masterNotificationsKey(account: account, ignoreDisabled: false)) |> map { peerName, key in
        StoredAccountInfo(id: account.id.int64, primaryId: primaryDatacenterId, isTestingEnvironment: account.testingEnvironment, peerName: peerName, datacenters: datacenters, notificationKey: AccountNotificationKey(id: key.id, data: key.data))
    }
}

public func sharedAccountInfos(accountManager: AccountManager<TelegramAccountManagerTypes>, accounts: Signal<[Account], NoError>) -> Signal<StoredAccountInfos, NoError> {
    combineLatest(accountManager.sharedData(keys: [SharedDataKeys.proxySettings]), accounts) |> mapToSignal { sharedData, accounts in
        let proxy = sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self)?.effectiveActiveServer.flatMap { server -> AccountProxyConnection? in
            switch server.connection {
            case let .socks5(username, password):
                return AccountProxyConnection(host: server.host, port: server.port, username: username, password: password, secret: nil)
            case let .mtp(secret):
                return AccountProxyConnection(host: server.host, port: server.port, username: nil, password: nil, secret: secret)
            case .web:
                return nil
            }
        }
        return combineLatest(accounts.map(accountInfo)) |> map { StoredAccountInfos(proxy: proxy, accounts: $0) }
    }
}

public func storeAccountsData(rootPath: String, accounts: StoredAccountInfos) {
    guard let data = try? JSONEncoder().encode(accounts) else {
        Logger.shared.log("storeAccountsData", "Error encoding data")
        return
    }
    if (try? data.write(to: URL(fileURLWithPath: rootPath + "/accounts-shared-data"))) == nil {
        Logger.shared.log("storeAccountsData", "Error saving data")
    }
}

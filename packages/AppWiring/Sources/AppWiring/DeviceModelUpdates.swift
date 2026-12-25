import ApiCredentials
import Foundation
import NetworkPrimitives
import SwiftSignalKit
import TelegramContext
import TelegramCore

public func followDeviceModel(_ accounts: Signal<OpenAccounts.State, NoError>, rename: @escaping (MTApiEnvironment, String) -> MTApiEnvironment?) -> Disposable {
    let names = Signal<String?, NoError> { subscriber in
        subscriber.putNext(ApiEnvironment.deviceModel)
        let observer = NotificationCenter.default.addObserver(forName: ApiEnvironment.deviceModelDidChange, object: nil, queue: nil) { _ in subscriber.putNext(ApiEnvironment.deviceModel) }
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    }
    let networks = accounts |> map { state in state.accounts.map { $0.1.network } + (state.currentAuth.map { [$0.network] } ?? []) }
    return combineLatest(networks, names).start(next: { networks, name in
        guard let name else { return }
        for network in networks { network.context.updateApiEnvironment { $0.flatMap { $0.deviceModel == name ? nil : rename($0, name) } } }
    })
}

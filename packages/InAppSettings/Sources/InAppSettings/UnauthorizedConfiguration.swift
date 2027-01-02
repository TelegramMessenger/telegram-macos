import TelegramCore

import SwiftSignalKit

public enum QRLoginType : String {
    case primary = "primary"
    case secondary = "secondary"
    case disabled = "disabled"
}
public struct UnauthorizedConfiguration : Equatable {
    public let qr: QRLoginType
}

public func unauthorizedConfiguration(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<UnauthorizedConfiguration, NoError> {
    let key = ApplicationSharedPreferencesKeys.appConfiguration
    return accountManager.sharedData(keys: [key]) |> mapToSignal { view in
        guard let configuration = view.entries[key]?.get(AppConfiguration.self) else { return .never() }
        let rawType = configuration.data?["qr_login_code"] as? String
        return .single(UnauthorizedConfiguration(qr: rawType.flatMap(QRLoginType.init(rawValue:)) ?? .disabled))
    } |> deliverOnMainQueue
}

public func managedAppConfigurationUpdates(accountManager: AccountManager<TelegramAccountManagerTypes>, network: Network) -> Signal<Void, NoError> {
    let poll = Signal<Void, NoError> { subscriber in
        return (accountManager.transaction { transaction -> Int32 in
            let entry = transaction.getSharedData(ApplicationSharedPreferencesKeys.appConfiguration)
            return entry?.get(AppConfiguration.self)?.hash ?? AppConfiguration.defaultValue.hash
        } |> mapToSignal { hash in
            return (requestAppConfiguration(network: network, hash: hash)
                           |> retryRequest
                           |> mapToSignal { result -> Signal<Void, NoError> in
                               guard case let .updated(data, hash) = result else { return .single(()) }
                               return accountManager.updateSetting(ApplicationSharedPreferencesKeys.appConfiguration, default: AppConfiguration.defaultValue) { configuration in
                                   var configuration = configuration
                                   configuration.data = data
                                   configuration.hash = hash
                                   return configuration
                               }
                            })
        }).start()
        
    }
    return (poll |> then(.complete() |> suspendAwareDelay(12.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}

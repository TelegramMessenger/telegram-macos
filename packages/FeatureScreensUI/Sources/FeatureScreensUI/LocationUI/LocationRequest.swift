import PlatformServices
import SwiftSignalKit

public enum UserLocationResult: Equatable { case success(PlatformLocationFix) }

public enum UserLocationError: Equatable { case restricted, notDetermined, denied, wifiRequired, disabled }

public func requestUserLocation(accuracy: PlatformLocationAccuracy = .neighborhood) -> Signal<UserLocationResult, UserLocationError> {
    return Signal { subscriber in
        let request = Platform.current.location.requestFix(accuracy: accuracy) { result in
            switch result {
            case let .success(fix):
                subscriber.putNext(.success(fix))
                subscriber.putCompletion()
            case .failure(.disabled): subscriber.putError(.disabled)
            case .failure(.restricted): subscriber.putError(.restricted)
            case .failure(.denied): subscriber.putError(.denied)
            case .failure(.unavailable): subscriber.putError(.wifiRequired)
            }
        }
        return ActionDisposable { request.cancel() }
    }
}

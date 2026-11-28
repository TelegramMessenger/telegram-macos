import Foundation
import Localization
import SwiftSignalKit

public struct LocalAgentMacLocation: Equatable {
    public let latitude: Double
    public let longitude: Double
    public let accuracy: Double

    public init(latitude: Double, longitude: Double, accuracy: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }

    var json: [String: Any] {
        return ["latitude": latitude, "longitude": longitude, "accuracy_m": Int(accuracy.rounded()), "map": "https://maps.apple.com/?ll=\(latitude),\(longitude)"]
    }
}

public enum LocalAgentMacLocationResult: Equatable {
    case found(LocalAgentMacLocation)
    case unavailable(String)
}

public protocol LocalAgentMacLocationEnvironment: AnyObject {
    func macLocation() -> LocalAgentMacLocationResult
}

public extension LocalAgentMacLocationEnvironment {
    func macLocation() -> LocalAgentMacLocationResult {
        return .unavailable("this Mac's location isn't available here")
    }
}

extension LocalAgentActionDispatcher {
    func performMacLocation(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "my_location" else {
            return nil
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.macLocationActionsShareYourLocationWithTheAgentQuestion, text: L10n.macLocationActionsShareLocationConfirmation, actionTitle: L10n.macLocationActionsShare)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.macCoordinates().map { $0.json }
        }
    }

    func macCoordinates() -> Result<LocalAgentMacLocation, LocalAgentActionError> {
        switch environment.macLocation() {
        case let .found(location):
            return .success(location)
        case let .unavailable(reason):
            return .failure(.failed(reason))
        }
    }

    func coordinates(_ params: [String: Any]) -> Result<(latitude: Double, longitude: Double)?, LocalAgentActionError> {
        if params["here"] as? Bool == true || LocalAgentActionDispatcher.string(params["here"])?.lowercased() == "true" {
            return macCoordinates().map { ($0.latitude, $0.longitude) }
        }
        guard let latitude = LocalAgentActionDispatcher.double(params["latitude"]), let longitude = LocalAgentActionDispatcher.double(params["longitude"]), (-90 ... 90).contains(latitude), (-180 ... 180).contains(longitude) else {
            return .success(nil)
        }
        return .success((latitude, longitude))
    }
}

extension TelegramAgentEnvironment {
    func macLocation() -> LocalAgentMacLocationResult {
        guard let hook = LocalAgentHooks.shared?.macLocation else {
            return .unavailable(L10n.macLocationActionsLocationUnavailable)
        }
        return wait(hook() |> take(1), timeout: 30) ?? .unavailable(L10n.macLocationActionsLocationTimedOut)
    }
}

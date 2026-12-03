import Cocoa
import AppAnalytics
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

public enum SettingsPremiumSource: String {
    case settings
    case business
    case businessStandalone
    case translations
    case messagePrivacy
    case lastSeen
}

public enum SettingsPremiumLimit {
    case accounts(Int)
    case caption(Int)
    case about(Int)
}

public struct SettingsCachedInstantPage {
    public let webPage: TelegramMediaWebpage
    public let timestamp: Int32
    public init(webPage: TelegramMediaWebpage, timestamp: Int32) {
        self.webPage = webPage
        self.timestamp = timestamp
    }
}

public struct SettingsUserLocation {
    public let latitude: Double
    public let longitude: Double
    public let city: String?
    public init(latitude: Double, longitude: Double, city: String?) {
        self.latitude = latitude
        self.longitude = longitude
        self.city = city
    }
}

public struct SettingsUserLocationError: Error {
    public init() {
    }
}

public enum SettingsStarsCurrency {
    case stars
    case ton
}

public struct SettingsNavigationHooks {
    public var requestUserLocation: () -> Signal<SettingsUserLocation, SettingsUserLocationError> = { .fail(SettingsUserLocationError()) }

    public init() {
    }

    private static var _shared: SettingsNavigationHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: SettingsNavigationHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("SettingsNavigationHooks.install must be called before settings screens are used")
        return SettingsNavigationHooks()
    }

    public static func install(_ hooks: SettingsNavigationHooks) {
        assert(Thread.isMainThread, "SettingsNavigationHooks.install must be called on the main thread")
        _shared = hooks
    }
}

import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class PremiumPrivacy: LoomBoundLibrary {
    private let libraries = LoomLibraries([LoomTelegramLibraries.premiumPrivacy])

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        libraries.bindAction("premiumPrivacy.update") { (readTime: Bool, _) in
            _ = (context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).startStandalone(next: { privacy in
                if readTime {
                    var settings = privacy.globalSettings
                    settings.hideReadTime = false
                    _ = context.engine.privacy.updateGlobalPrivacySettings(settings: settings).start()
                } else {
                    _ = context.engine.privacy.updateSelectiveAccountPrivacySettings(type: .presence, settings: .enableEveryone(disableFor: [:])).start()
                }
            })
        }
        libraries.bindAction("premiumPrivacy.subscribe") { _ in
            prem(with: LoomScreens.controller("premium.boarding", context: context, state: ["sourceName": "lastSeen", "openFeatures": .bool(true)]), for: context.hostWindow)
        }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.libraries = libraries }
}

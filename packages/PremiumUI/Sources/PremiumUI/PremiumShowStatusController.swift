import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore

func premiumPrivacyLibraries(_ context: any AccountContextProtocol) -> LoomLibraries {
    let libraries = LoomLibraries([LoomTelegramLibraries.premiumPrivacy])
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
        prem(with: PremiumBoardingController(context: context, source: .last_seen, openFeatures: true), for: context.window)
    }
    return libraries
}

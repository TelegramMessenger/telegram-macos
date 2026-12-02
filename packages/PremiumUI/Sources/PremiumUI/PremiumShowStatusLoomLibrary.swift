import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum PremiumShowStatusLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.premiumPrivacy])
        libraries.implementAction("premiumPrivacy.update") { args, call in
            let runtime = (call.origin as? LoomView)?.runtime
            let readTime = args[0].isTruthy
            _ = (context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).startStandalone(next: { privacy in
                if readTime {
                    var settings = privacy.globalSettings
                    settings.hideReadTime = false
                    _ = context.engine.privacy.updateGlobalPrivacySettings(settings: settings).start()
                } else {
                    _ = context.engine.privacy.updateSelectiveAccountPrivacySettings(type: .presence, settings: .enableEveryone(disableFor: [:])).start()
                }
                if let runtime, runtime.handle("privacyUpdated", [.bool(readTime)]),
                   let notice = runtime.value(of: "successNotice")?.asString {
                    showModalText(for: context.window, text: notice)
                }
            })
        }
        libraries.implementAction("premiumPrivacy.subscribe") { _, _ in
            prem(with: PremiumBoardingController(context: context, source: .last_seen, openFeatures: true), for: context.window)
        }
        return libraries
    }
}

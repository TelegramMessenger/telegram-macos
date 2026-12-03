import Cocoa
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public extension AppAction where Input == EnginePeer, Output == Void {
    static var verifyAgeOpenBotMainApp: Self { .init("verifyAge.openBotMainApp") }
}

public enum VerifyAgeLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementAction("ageVerification.openBot") { _, call in
            guard let view = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: view),
                  let context = screen.account as? any AccountContextProtocol else { return }
            let username = context.appConfiguration.getStringValue("verify_age_bot_username", orElse: "")
            guard !username.isEmpty else { return }
            let lookup = context.engine.peers.resolvePeerByName(name: username, referrer: nil)
            |> filter {
                if case .progress = $0 {
                    return false
                }
                return true
            }
            |> take(1)
            _ = showModalProgress(signal: lookup, for: (view.window as? Window) ?? context.window).startStandalone(next: { [weak context] result in
                guard let context, case let .result(peer?) = result else { return }
                AppActions.perform(.verifyAgeOpenBotMainApp, context, peer)
            })
        }
    }

    public static func badge(accent: NSColor, foreground: NSColor) -> CGImage? {
        let icon = TelegramThemeHooks.shared.image(.iconAgeVerification).precomposed(foreground)
        return generateImage(NSMakeSize(90, 90), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.setFillColor(accent.cgColor)
            context.fillEllipse(in: size.bounds)
            context.draw(icon, in: size.bounds.focus(icon.backingSize))
        })
    }
}

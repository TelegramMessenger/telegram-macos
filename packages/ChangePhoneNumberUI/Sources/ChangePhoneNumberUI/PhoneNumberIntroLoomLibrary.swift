import Cocoa
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegram
import PhoneNumberUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum PhoneNumberIntroLoomLibrary {
    static func make(context: any AccountContextProtocol, showsPhone: Bool = true, showsSticker: Bool = true) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("changePhoneIntro.state") { _, call, update in
            let screen = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
            let sticker = Value.bool(showsSticker && LocalAnimatedSticker.change_sim.data != nil)
            update(.record(["ready": .bool(false), "phone": .null, "sticker": sticker]))
            let disposable = (context.account.postbox.loadedPeerWithId(context.peerId) |> deliverOnMainQueue).start(next: { [weak screen] peer in
                let phone = showsPhone ? (peer as? TelegramUser)?.phone : nil
                let formatted = phone.map { formatPhoneNumber("+" + $0) }
                screen?.titleText = formatted ?? ""
                update(.record([
                    "ready": .bool(true),
                    "phone": formatted.map { .string($0) } ?? .null,
                    "sticker": sticker
                ]))
            })
            return { disposable.dispose() }
        }
        return libraries
    }
}

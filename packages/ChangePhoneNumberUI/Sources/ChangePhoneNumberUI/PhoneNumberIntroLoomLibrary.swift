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
            let stickerAvailable: Value = showsSticker ? .bool(LocalAnimatedSticker.change_sim.data != nil) : .null
            let initial: [String: Value] = [
                "peer": .null,
                "showsSticker": .bool(showsSticker),
                "stickerAvailable": stickerAvailable
            ]
            update(.record(initial))
            let disposable = (context.account.postbox.loadedPeerWithId(context.peerId) |> deliverOnMainQueue).start(next: { [weak screen] peer in
                let phone = showsPhone ? (peer as? TelegramUser)?.phone : nil
                let formatted = phone.map { formatPhoneNumber("+" + $0) }
                screen?.titleText = formatted ?? ""
                var loaded = initial
                loaded["peer"] = .record(["formattedPhone": formatted.map(Value.string) ?? .null])
                update(.record(loaded))
            })
            return { disposable.dispose() }
        }
        return libraries
    }
}

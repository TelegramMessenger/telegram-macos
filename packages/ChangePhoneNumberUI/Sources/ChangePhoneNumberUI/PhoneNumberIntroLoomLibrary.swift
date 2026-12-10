import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import libphonenumber

enum PhoneNumberIntroLoomLibrary {
    private static let phoneNumberUtil = NBPhoneNumberUtil()

    private static func formatPhoneNumber(_ string: String) -> String {
        guard string.utf16.prefix(4097).count <= 4096 else { return string }
        do {
            let number = try phoneNumberUtil.parse("+" + string, defaultRegion: nil)
            let formatted = try phoneNumberUtil.format(number, numberFormat: .INTERNATIONAL)
            if phoneNumberDigits(formatted) == phoneNumberDigits(string) {
                return formatted
            }
            return phoneNumberAsTyped(string, countryCode: number.countryCode?.stringValue ?? "") ?? string
        } catch _ {
            return string
        }
    }

    private static func phoneNumberDigits(_ string: String) -> String {
        return String(string.filter { ("0"..."9").contains($0) })
    }

    private static func phoneNumberAsTyped(_ string: String, countryCode: String) -> String? {
        guard !countryCode.isEmpty, phoneNumberDigits(string).hasPrefix(countryCode) else {
            return nil
        }
        var rest = Substring(string.drop(while: { !("0"..."9").contains($0) }))
        var remaining = countryCode.count
        while remaining > 0, let first = rest.first {
            if ("0"..."9").contains(first) {
                remaining -= 1
            }
            rest = rest.dropFirst()
        }
        let national = rest.trimmingCharacters(in: .whitespaces)
        return national.isEmpty ? "+" + countryCode : "+" + countryCode + " " + national
    }
    static func make(context: any AccountContextProtocol, showsPhone: Bool = true, showsSticker: Bool = true) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("changePhoneIntro.state") { _, call, update in
            let screen = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
            let stickerAvailable: Value = showsSticker ? .bool(LocalBundleResources.bytes(name: "change_sim", ext: "tgs") != nil) : .null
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

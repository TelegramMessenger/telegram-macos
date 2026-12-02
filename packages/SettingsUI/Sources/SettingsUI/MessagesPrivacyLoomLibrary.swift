import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum MessagesPrivacyLoomLibrary {
    public static func implementFormatters(_ libraries: LoomLibraries) {
        libraries.implement("messagesPrivacy.stars") { args in
            guard let count = args.first?.asInt else { return .null }
            return .string(L.star.listItemCount(count).replacingOccurrences(of: String(count), with: count.formattedWithSeparator))
        }
        libraries.implement("messagesPrivacy.usdAmount") { args in
            guard let amount = args.first?.asDouble, amount.isFinite else { return .null }
            return .string(String(amount).prettyCurrencyNumberUsd)
        }
        libraries.implement("messagesPrivacy.priceInput") { args in
            guard args.count == 2, let input = args[0].asString, !input.isEmpty,
                  let maximum = args[1].asInt, maximum > 0, maximum <= Int32.max,
                  input.utf8.allSatisfy({ (48 ... 57).contains($0) }) else { return .null }
            var price = 0
            for digit in input.utf8 {
                price = min(maximum + 1, price * 10 + Int(digit - 48))
            }
            return .int(price)
        }
    }

    public static func makePriceEditor() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.messagesPrivacy])
        implementFormatters(libraries)
        return libraries
    }

    static func make(
        context: any AccountContextProtocol,
        noPaidMessages: SelectivePrivacySettings,
        globalSettings: GlobalPrivacySettings,
        updated: @escaping (SelectivePrivacySettings, GlobalPrivacySettings) -> Void
    ) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.messagesPrivacy])
        implementFormatters(libraries)
        let config = context.appConfiguration
        let premium = context.isPremium
        let maximum = Int(max(1, Int32(exactly: config.getGeneralValueDouble("stars_paid_message_amount_max", orElse: 10_000)) ?? 10_000))
        let initial: Value = .record([
            "selection": selection(globalSettings.nonContactChatsPrivacy),
            "premium": .bool(premium),
            "contactsAvailable": .bool(premium || config.getBoolValue("new_noncontact_peers_require_premium_without_ownpremium", orElse: false)),
            "paidAvailable": .bool(config.getBoolValue("stars_paid_messages_available", orElse: false)),
            "maximum": .int(maximum),
            "commission": .int(Int(config.getGeneralValue("stars_paid_message_commission_permille", orElse: 850))),
            "exceptionCount": .int(countForSelectivePeers(exceptionPeers(noPaidMessages)))
        ])
        var exceptions = noPaidMessages

        libraries.implementSource("messagesPrivacy.initial") { _, _, update in
            update(initial)
            return {}
        }
        libraries.implementAction("messagesPrivacy.openExceptions") { [weak context] args, call in
            guard args.count == 2, let context, let controller = selectivePrivacyPeersController(
                context,
                title: args[1].text,
                initialPeers: exceptionPeers(exceptions),
                premiumUsers: nil,
                enableForBots: nil,
                feeExceptions: true,
                updated: { peers in
                    exceptions = peers == exceptionPeers(noPaidMessages)
                        ? noPaidMessages
                        : .enableContacts(enableFor: peers, disableFor: [:], enableForPremium: false, enableForBots: false)
                    call.send(args[0].text, [.int(countForSelectivePeers(peers)), .bool(exceptions != noPaidMessages)])
                }
            ) else { return }
            context.bindings.rootNavigation().push(controller)
        }
        libraries.implementAction("messagesPrivacy.editPrice") { [weak context] args, call in
            guard args.count == 3, let context,
                  let modal = LoomScreens.controller(
                    "settings.privacy.messages.price",
                    context: context,
                    state: ["maximum": args[1], "commission": args[2]],
                    onResult: { price in call.send(args[0].text, [price]) }
                  ) as? ModalViewController else { return }
            showModal(with: modal, for: ((call.origin as? NSView)?.window as? Window) ?? context.window)
        }
        libraries.implementAction("messagesPrivacy.save") { [weak context] args, _ in
            guard let context, let value = args.first, let settings = applying(value, to: globalSettings) else { return }
            let settingsChanged = settings.nonContactChatsPrivacy != globalSettings.nonContactChatsPrivacy
            let exceptionsChanged = exceptions != noPaidMessages
            guard settingsChanged || exceptionsChanged else { return }
            if settingsChanged {
                _ = context.engine.privacy.updateNonContactChatsPrivacy(value: settings.nonContactChatsPrivacy).start()
            }
            if exceptionsChanged {
                _ = context.engine.privacy.updateSelectiveAccountPrivacySettings(type: .noPaidMessages, settings: exceptions).start()
            }
            updated(exceptions, settings)
        }
        return libraries
    }

    private static func exceptionPeers(_ settings: SelectivePrivacySettings) -> [PeerId: SelectivePrivacyPeer] {
        if case let .enableContacts(peers, _, _, _) = settings { return peers }
        return [:]
    }

    private static func selection(_ privacy: GlobalPrivacySettings.NonContactChatsPrivacy) -> Value {
        switch privacy {
        case .everybody:
            return .record(["mode": .string("everyone"), "price": .int(0), "nanos": .int(0)])
        case .requirePremium:
            return .record(["mode": .string("contacts"), "price": .int(0), "nanos": .int(0)])
        case let .paidMessages(amount):
            return .record(["mode": .string("paid"), "price": .int(Int(amount.value)), "nanos": .int(Int(amount.nanos))])
        }
    }

    private static func applying(_ selection: Value, to settings: GlobalPrivacySettings) -> GlobalPrivacySettings? {
        guard case let .record(fields) = selection else { return nil }
        var result = settings
        switch fields["mode"]?.asString {
        case "everyone":
            result.nonContactChatsPrivacy = .everybody
        case "contacts":
            result.nonContactChatsPrivacy = .requirePremium
        case "paid":
            guard let price = fields["price"]?.asInt,
                  let nanos = fields["nanos"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
            result.nonContactChatsPrivacy = .paidMessages(.init(value: Int64(price), nanos: nanos))
        default:
            return nil
        }
        return result
    }
}

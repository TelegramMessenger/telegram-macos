import AlertsUI
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum StarGiftOfferLoomLibrary {
    public static func make(context: any AccountContextProtocol, peer: EnginePeer, gift: StarGift.UniqueGift, resultToken: String = UUID().uuidString) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.giftOffer])
        libraries.implementSource("giftOffer.details") { _, _, update in
            let config = context.appConfiguration
            update(.record([
                "giftTitle": .string(gift.title),
                "giftNumber": .int(Int(gift.number)),
                "peerTitle": .string(peer._asPeer().displayTitle),
                "compactPeerTitle": .string(peer._asPeer().compactDisplayTitle),
                "minStars": .double(gift.minOfferStars.map(Double.init) ?? config.getGeneralValueDouble("stars_stargift_resale_amount_min", orElse: 125)),
                "maxStars": .double(config.getGeneralValueDouble("stars_stargift_resale_amount_max", orElse: 100_000)),
                "minTon": .double(config.getGeneralValueDouble("ton_stargift_resale_amount_min", orElse: 1)),
                "maxTon": .double(config.getGeneralValueDouble("ton_stargift_resale_amount_max", orElse: 10_000)),
                "starRate": .double(config.getGeneralValueDouble("star_usd_rate", orElse: 0.013)),
                "tonRate": .double(config.getGeneralValueDouble("ton_usd_rate", orElse: 3)),
                "debug": .bool(context.debug),
            ]))
            return {}
        }
        libraries.implementSource("giftOffer.balances") { _, _, update in
            let fee = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.SendPaidMessageStars(id: peer.id))
            let disposable = (combineLatest(context.starsContext.state, context.tonContext.state, fee) |> deliverOnMainQueue).start(next: { stars, ton, fee in
                update(.record([
                    "stars": .int(Int(stars?.balance.value ?? 0)),
                    "ton": .int(Int(ton?.balance.value ?? 0)),
                    "messageFee": fee.map { .record(["value": .int(Int($0.value)), "nanos": .int(Int($0.nanos))]) } ?? .null,
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implement("giftOffer.tonAmount") { args in
            let raw = args[0].text
            guard FragmentGiftPriceLimits.allowsReplacementText(raw) else { return .null }
            let text = raw.first == "." || raw.first == "," ? "0" + raw : raw
            if let amount = fragmentGiftPriceNanotons(text) {
                return .int(Int(amount))
            }
            let parts = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "." || $0 == "," })
            guard parts.count <= 2, parts.count == 1 || parts[1].count <= 9,
                  parts.allSatisfy({ $0.allSatisfy { $0 == "0" } }) else { return .null }
            return .int(0)
        }
        libraries.implement("giftOffer.amountLabel") { args in
            guard let amount = args[1].asInt else { return .string("") }
            if args[0].text == "TON" {
                return .string(fragmentGiftDisplayPrice(Int64(amount)))
            }
            return .string(CurrencyAmount(amount: StarsAmount(value: Int64(amount), nanos: 0), currency: .stars).fullyFormatted)
        }
        libraries.implement("giftOffer.amountValue") { args in
            guard let amount = args[1].asInt else { return .string("") }
            let currency: CurrencyAmount.Currency = args[0].text == "TON" ? .ton : .stars
            return .string(CurrencyAmount(amount: StarsAmount(value: Int64(amount), nanos: 0), currency: currency).formatted)
        }
        libraries.implementAction("giftOffer.confirm") { args, call in
            guard args.count == 6 else { return }
            let event = args[0].text
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            let list: [Value] = args[5].asList ?? []
            let rows = list.compactMap { row -> ModalAlertData.TableRow? in
                guard case let .record(fields) = row else { return nil }
                let icon: ModalAlertData.TableRow.Icon?
                switch fields["currency"]?.asString {
                case "TON":
                    icon = .init(key: "TON", image: TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(), accessibilityLabel: "TON")
                case "XTR":
                    icon = .init(key: "XTR", image: TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(), accessibilityLabel: L.voiceOver.commonStars)
                default:
                    icon = nil
                }
                return .init(title: fields["label"]?.text ?? "", value: fields["value"]?.text ?? "", valueLineLimit: 1, icon: icon)
            }
            let data = ModalAlertData(title: args[1].text, info: args[2].text, description: nil, ok: args[3].text, options: [], mode: .confirm(text: args[4].text, isThird: false), footer: ModalAlertData.Footer.table(id: "footer", rows: rows))
            showModalAlert(for: window, data: data, completion: { _ in
                call.send(event, [])
            })
        }
        libraries.implement("giftOffer.fiat") { args in
            let value = args[0].asDouble ?? 0
            let usd = value * (args[1].asDouble ?? 0)
            return .string(value > 0 && usd.isFinite ? "~$" + String(usd).prettyCurrencyNumberUsd : "")
        }
        libraries.implement("giftOffer.confirmedResult") { args in
            .record(["offer": args[0], "token": .string(resultToken)])
        }
        libraries.implementAction("giftOffer.fund") { args, call in
            guard let amount = args[1].asInt, amount > 0 else { return }
            if args[0].text == "TON" {
                LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(amount)], presentation: .modal)
            } else if args[0].text == "XTR" {
                let window = (call.origin as? NSView)?.window as? Window ?? context.window
                let source: Star_ListScreenSource = .buy(suffix: nil, amount: Int64(amount))
                if let controller = Star_ListScreen(context: context, source: source) {
                    showModal(with: controller, for: window)
                }
            }
        }
        return libraries
    }

    static func result(_ value: Value, token: String) -> (CurrencyAmount, Int32, StarsAmount?)? {
        guard case let .record(payload) = value, payload["token"]?.asString == token,
              case let .record(result)? = payload["offer"],
              let currency = result["currency"]?.asString, currency == "TON" || currency == "XTR",
              let amount = result["amount"]?.asInt, amount > 0,
              let duration = result["duration"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
        let fee: StarsAmount?
        if case let .record(fields)? = result["fee"],
           let value = fields["value"]?.asInt, let nanos = fields["nanos"]?.asInt.flatMap(Int32.init(exactly:)) {
            fee = StarsAmount(value: Int64(value), nanos: nanos)
        } else {
            fee = nil
        }
        return (CurrencyAmount(amount: StarsAmount(value: Int64(amount), nanos: 0), currency: .init(currency)), duration, fee)
    }
}

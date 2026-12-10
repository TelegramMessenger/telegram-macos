import Cocoa
import ChatHistoryModel
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public enum EditPostSuggestionLoomLibrary {
    public static func state(context: any AccountContextProtocol, data: ChatInterfaceState.ChannelSuggestPost) -> [String: Value] {
        let config = context.appConfiguration.data
        func limit(_ key: String) -> Value {
            (config?[key] as? Double).map { .int(Int($0)) } ?? .null
        }
        func rate(_ key: String) -> Value {
            (config?[key] as? Double).map { .double($0) } ?? .null
        }
        let mode: String
        switch data.mode {
        case .new: mode = "new"
        case .edit: mode = "edit"
        case .suggest: mode = "suggest"
        }
        return [
            "mode": .string(mode),
            "date": data.date.map { .int(Int($0)) } ?? .null,
            "opening": .record([
                "currency": data.amount.map { .string($0.currency.stringValue) } ?? .null,
                "amount": data.amount.map { .int(Int($0.amount.value)) } ?? .null,
                "nanos": data.amount.map { .int(Int($0.amount.nanos)) } ?? .null,
            ]),
            "limits": .record([
                "minStars": limit("stars_suggested_post_amount_min"),
                "maxStars": limit("stars_suggested_post_amount_max"),
                "minNanotons": limit("ton_suggested_post_amount_min"),
                "maxNanotons": limit("ton_suggested_post_amount_max"),
            ]),
            "rates": .record([
                "stars": rate("star_usd_rate"),
                "ton": rate("ton_usd_rate"),
            ]),
        ]
    }

    public static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.suggestedPost])
        libraries.implementSource("suggestedPost.details") { _, _, update in
            let peer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.RenderedPeer(id: peerId))
            let disposable = (combineLatest(context.starsContext.state, context.tonContext.state, peer) |> deliverOnMainQueue).start(next: { stars, ton, peer in
                let peerTitle = peer?.chatOrMonoforumMainPeer?._asPeer().displayTitle
                update(.record([
                    "stars": stars.map { .int(Int($0.balance.value)) } ?? .null,
                    "starsNanos": stars.map { .int(Int($0.balance.nanos)) } ?? .null,
                    "ton": ton.map { .int(Int($0.balance.value)) } ?? .null,
                    "peer": peerTitle.map { .string($0) } ?? .null,
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implement("suggestedPost.dateLabel") { args in
            guard let seconds = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return .null }
            return .string(stringForDate(timestamp: seconds))
        }
        libraries.implementAction("suggestedPost.pickDate") { args, call in
            guard args.count == 4 else { return }
            let event = args[0].text
            let title = args[1].text
            let done = args[2].text
            let mode: ChatDateSelectorMode = args[3].text.isEmpty
                ? .date(title: title, doneTitle: done)
                : .dateAction(title: title, done: { _ in done }, action: .init(string: args[3].text, callback: {
                    call.send(event, [.null])
                }))
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            showDateSelector(chatDateSelector(context: context, mode: mode, selectedAt: { date, _ in
                call.send(event, [.int(Int(date.timeIntervalSince1970))])
            }), for: window)
        }
        libraries.implementAction("suggestedPost.topUp") { args, call in
            guard args.count == 3, let amount = args[1].asInt, let shortfall = args[2].asInt else { return }
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            if args[0].text == "TON" {
                if let modal = LoomScreens.modal("ton.add_funds", context: context, state: ["tonAmount": .int(shortfall)]) {
                    showModal(with: modal, for: window)
                }
            } else {
                AppActions.perform(.featureShowStarsPurchase, context, (window, .stars, nil, Int64(amount), nil))
            }
        }
        return libraries
    }

    static func apply(_ value: Value, mode: ChatInterfaceState.ChannelSuggestPost.Mode, to interaction: ChatInteraction?) {
        guard case let .record(fields) = value,
              let amount = fields["amount"]?.asInt,
              let nanos = fields["nanos"]?.asInt.flatMap(Int32.init(exactly:)),
              let currency = fields["currency"]?.asString else { return }
        let date = fields["date"]?.asInt.flatMap(Int32.init(exactly:))
        let post = ChatInterfaceState.ChannelSuggestPost(
            amount: .init(amount: .init(value: Int64(amount), nanos: nanos), currency: .init(currency)),
            date: date,
            mode: mode
        )
        interaction?.update {
            $0.updatedInterfaceState { $0.withUpdatedSuggestPost(post) }
        }
    }
}

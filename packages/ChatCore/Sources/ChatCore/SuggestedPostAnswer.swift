import AppAnalytics
import ChatModeTypes
import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public struct SuggestedPostAnswer {
    private struct Post: Hashable { let account: EnginePeer.Id, message: EngineMessage.Id }
    private static var busy: Set<Post> = []

    let context: any AccountContextProtocol, id: EngineMessage.Id, analyticsContext: AnalyticsContext
    let load: Signal<EngineRawMessage?, NoError>, perform: (LoomRecord) -> Signal<Never, NoError>

    public static func markup(_ message: EngineRawMessage) -> ReplyMarkupMessageAttribute? {
        guard message.replyMarkup == nil, let facts = facts(message), let rows = ChatPresentationDocument.actions.value("suggestButtons", facts, slot: "spec")?.asList, !rows.isEmpty else { return nil }
        return ReplyMarkupMessageAttribute(rows: rows.map { row in
            ReplyMarkupRow(buttons: (row.asList ?? []).compactMap { button in
                guard case let .record(button) = button, let title = button["title"]?.asString, let command = button["command"]?.asString else { return nil }
                return ReplyMarkupButton(title: title, titleWhenForwarded: nil, action: .url(command), style: nil)
            })
        }, flags: [.inline], placeholder: nil)
    }

    private static func facts(_ message: EngineRawMessage) -> [String: Value]? {
        guard let post = message.suggestPostAttribute, let peer = message.peers[message.id.peerId] as? TelegramChannel, peer.isMonoForum else { return nil }
        let access = (peer.linkedMonoforumId.flatMap { message.peers[$0] } ?? peer).groupAccess
        var facts: [String: Value] = [
            "answered": .bool(post.state != nil), "incoming": .bool(message.flags.contains(.Incoming)), "admin": .bool(access.canManageDirect),
            "canPost": .bool(access.canPostMessages), "author": .string(message.author?.displayTitle ?? ""), "timestamp": post.timestamp.map { .int(Int($0)) } ?? .null
        ]
        if let amount = post.amount, amount.amount > .zero {
            facts["currency"] = .string(amount.currency == .ton ? "ton" : "stars")
            facts["value"] = .int(Int(amount.amount.value))
            facts["nanos"] = .int(Int(amount.amount.nanos))
        }
        return facts
    }

    func approve(agreed: Value = .null, publish: Value = .null) { answer("approveSuggested", ["agreed": agreed, "publish": publish]) }

    func decline(_ comment: String) { answer("declineSuggested", ["comment": .string(comment)]) }

    private func answer(_ handler: String, _ given: [String: Value]) {
        let post = Post(account: context.peerId, message: id)
        guard Self.busy.insert(post).inserted else { return }
        let shown = ProcessInfo.processInfo.systemUptime + 0.5
        var isSent = false
        let step = facts() |> deliverOnMainQueue |> mapToSignal { facts -> Signal<LoomRecord, NoError> in
            guard let step = ChatPresentationDocument.actions.record(handler, facts.merging(given) { $1 }) else { return .complete() }
            guard step["action"] == "approve" || step["action"] == "decline" else { return .single(step) |> delay(max(0, shown - ProcessInfo.processInfo.systemUptime), queue: .mainQueue()) }
            isSent = true
            return Signal { subscriber in
                _ = (perform(step) |> then(load |> ignoreValues) |> deliverOnMainQueue).startStandalone(completed: {
                    Self.busy.remove(post)
                    subscriber.putCompletion()
                })
                return EmptyDisposable
            }
        } |> afterDisposed { if !isSent { Self.busy.remove(post) } }
        _ = pendingToast(step, for: context.window).startStandalone(next: show)
    }

    private func facts() -> Signal<[String: Value], NoError> {
        load |> mapToSignal { message in
            guard let message, var facts = Self.facts(message) else { return .complete() }
            let currency = message.suggestPostAttribute?.amount?.currency ?? .stars
            facts["commission"] = .int(Int(context.appConfiguration.getGeneralValue("\(currency == .ton ? "ton" : "stars")_suggested_post_commission_permille", orElse: 850)))
            guard facts["currency"] != nil, facts["admin"] != .bool(true) else { return .single(facts) }
            let funds = context.currencyContext(currency)
            funds.load(force: true)
            return funds.state |> filter { $0 != nil } |> take(1) |> timeout(3, queue: .mainQueue(), alternate: .single(nil)) |> map { state in
                guard let balance = state?.balance else { return facts }
                return facts.merging(["balance": .int(Int(balance.value)), "balanceNanos": .int(Int(balance.nanos))]) { $1 }
            }
        }
    }

    private func show(_ step: LoomRecord) {
        let text = { (key: String) in step[key]?.asString ?? "" }, agreed = step["agreed"] ?? .null
        switch text("action") {
        case "topUp" where text("currency") == "ton":
            LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": step["amount"] ?? .int(0)], presentation: .modal)
        case "topUp":
            context.showStars(.buy(amount: step["amount"]?.asInt.map(Int64.init)), analyticsContext: analyticsContext)
        case "date":
            showDateSelector(context: context, mode: .publishDate(title: text("title"), doneTitleKey: "Chat.SuggestPost.Publish.DateConfirm", info: text("info"), action: text("now"), callback: {
                analyticsContext.withChatPresentation { approve(agreed: agreed, publish: .int(0)) }
            }), analyticsContext: analyticsContext, selectedAt: { date, _ in approve(agreed: agreed, publish: .int(Int(date.timeIntervalSince1970))) })
        case "ask":
            LoomAppUI.ask(text("text"), title: text("title"), ok: text("ok"), for: context.window) { if $0.ok { approve(agreed: agreed, publish: step["publish"] ?? .null) } }
        default: break
        }
    }
}

extension SuggestedPostAnswer {
    init(context: any AccountContextProtocol, id: EngineMessage.Id, analyticsContext: AnalyticsContext) {
        let messages = context.engine.messages
        self.init(context: context, id: id, analyticsContext: analyticsContext, load: messages.getMessagesLoadIfNecessary([id], strategy: .cloud(skipLocal: true)) |> mapToSignal { result in
            guard case let .result(found) = result else { return .complete() }
            return .single(found.first)
        } |> `catch` { _ in .single(nil) }, perform: { step in
            messages.monoforumPerformSuggestedPostAction(id: id, action: step["action"] == "decline" ? .reject(comment: step["comment"]?.asString) : .approve(timestamp: step["timestamp"]?.asInt.map { Int32(clamping: $0) }))
        })
    }
}

import Foundation
import Colors
import PlatformServices
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import InputDataUI
import ChatModeTypes
import LoomCore
import LoomUI

final class StoryStreamSession {
    private typealias Message = GroupCallMessagesContext.Message
    let registry = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    let images: StoryStreamImages
    private let factory: StoryStreamRowFactory
    private var rows: [String: StoryStreamRow] = [:]
    private var fixedRows: [String: (message: Message, value: Value)] = [:]

    init(context: any AccountContextProtocol) {
        images = StoryStreamImages(context: context)
        factory = StoryStreamRowFactory(context: context, registry: registry, images: images)
    }

    private func facts(_ messages: [Message], prefix: String) -> Value {
        .list(messages.enumerated().map { index, message in
            .record(["id": .string(prefix + String(message.stableId)), "index": .int(index),
                     "author": .string(message.author.map { LoomPeerAvatars.name($0.id) } ?? ""),
                     "stars": message.paidStars.map { .int(Int($0)) } ?? .null,
                     "date": .int(Int(message.date)), "lifetime": .int(Int(message.lifetime))])
        })
    }

    func update(_ screen: LoomEmbeddedScreen, state: GroupCallMessagesContext.State, arguments: StoryArguments, hidden: Bool, animated: Bool) -> Bool {
        let call = arguments.interaction.presentation.mediaCall
        let now = arguments.context.timestamp
        let runtime = screen.view.runtime
        let input: Value = .record([
            "messages": facts(state.messages, prefix: "ssm."), "pinned": facts(state.pinnedMessages, prefix: "ssf."),
            "now": .int(Int(now)), "time": .double(PlatformClock.now), "animated": .bool(animated),
            "minimum": call?.state?.messagesEnabled?.sendPaidMessagesStars.map { .int(Int($0)) } ?? .null,
            "me": .string(LoomPeerAvatars.name(call?.state?.myPeerId ?? arguments.context.peerId)),
            "top": .list((call?.messages?.topStars ?? []).map { .string($0.peerId.map(LoomPeerAvatars.name) ?? "") })
        ])
        guard runtime.handle("prepareStream", [input]), case let .record(plan)? = runtime.value(of: "streamPlan"),
              let messages = plan["rows"]?.asList, let pins = plan["fixed"]?.asList else { return false }

        var next: [String: StoryStreamRow] = [:]
        let values = messages.compactMap { item -> Value? in
            guard case let .record(item) = item, let id = item["id"]?.asString, let index = item["index"]?.asInt, state.messages.indices.contains(index) else { return nil }
            let message = state.messages[index]
            let position = item["position"]?.asInt.flatMap(Int32.init(exactly:))
            let existing = rows.removeValue(forKey: id)
            if let existing, existing.message == message, existing.position == position {
                next[id] = existing
                return existing.value
            }
            if let existing { factory.release(existing) }
            let row = factory.makeRow(message, id: id, position: position)
            next[id] = row
            return row.value
        }
        rows.values.forEach(factory.release)
        rows = next

        var pinned: [String: (message: Message, value: Value)] = [:]
        let fixed = pins.compactMap { item -> Value? in
            guard case let .record(item) = item, let id = item["id"]?.asString, let index = item["index"]?.asInt, state.pinnedMessages.indices.contains(index) else { return nil }
            let message = state.pinnedMessages[index]
            let old = fixedRows[id]
            guard let value = old?.message == message ? old?.value : factory.pinned(message, id: id, now: now) else { return nil }
            pinned[id] = (message, value)
            return value
        }
        fixedRows = pinned
        images.replace(peers: (rows.values.map(\.message) + pinned.values.map(\.message)).compactMap { $0.author?._asPeer() })
        let size = screen.view.frame.size
        _ = screen.handle("commitStream", [.record([
            "w": .double(size.width), "h": .double(size.height), "hidden": .bool(hidden), "animated": .bool(animated),
            "rows": .list(values), "fixed": .list(fixed), "star": .string(StoryStreamImages.starName(.white))
        ])])
        screen.view.updateNow()
        return plan["scroll"]?.isTruthy == true
    }

    func target(id: String) -> (message: GroupCallMessagesContext.Message, text: ChatTextSpans?, full: Bool)? {
        if let row = rows[id] {
            return (row.message, row.copyText, true)
        }
        if let row = fixedRows[id] {
            return (row.message, nil, false)
        }
        return nil
    }

    func rowId(of message: GroupCallMessagesContext.Message) -> String? {
        rows.values.first(where: { $0.message.id == message.id })?.id
    }
}

final class StoryStreamPreview: LoomScreenLibrary {
    private let registry = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    private let context: any AccountContextProtocol, images: StoryStreamImages
    private let factory: StoryStreamRowFactory
    private let myPeer: EnginePeer
    private let text: String
    private let entities: [MessageTextEntity]
    private var cached: (stars: Int64, row: StoryStreamRow)?

    init(context: any AccountContextProtocol, myPeer: EnginePeer, text: String, entities: [MessageTextEntity]) {
        self.context = context
        self.myPeer = myPeer
        self.text = text
        self.entities = entities
        images = StoryStreamImages(context: context)
        factory = StoryStreamRowFactory(context: context, registry: registry, images: images)
        images.replace(peers: [myPeer._asPeer()])
    }

    private func row(stars: Int64) -> StoryStreamRow {
        if let cached, cached.stars == stars {
            return cached.row
        }
        if let cached {
            factory.release(cached.row)
        }
        let message = GroupCallMessagesContext.Message(id: .init(space: .local, id: 0), stableId: 0, isIncoming: false, author: myPeer, isFromAdmin: false, text: text, entities: entities, date: 0, lifetime: 10, paidStars: stars)
        let row = factory.makeRow(message, id: "ssm.0", position: nil, preview: true)
        cached = (stars, row)
        return row
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let presentation = darkAppearance, tiers = StoryLiveStreamStarConfig.tiers + [(Int64.min, StoryLiveStreamStarConfig.fallback)]
        screen.environment = InputDataUIHooks.shared.loomEnvironment(presentation) ?? screen.environment
        (screen.images, screen.hostTextRegistry, screen.presentation) = (images.source, registry, presentation)
        screen.buttonTheme = { .init(text: presentation.colors.text, background: presentation.colors.background, listBackground: presentation.colors.background) }
        screen.state["preview"] = record(stars: Int64(screen.state["amount"]?.asInt ?? 10))
        screen.state["perkTiers"] = .list(tiers.map { threshold, config in
            .record(["minimum": .int(Int(threshold)), "period": .int(config.period), "length": .int(config.length), "emojis": .int(config.emojis)])
        })
        screen.state["colorTiers"] = .list(tiers.map { threshold, _ in
            .record(["minimum": .int(Int(threshold)), "rgb": .int(Int(getStarAmountColorMapping(value: threshold).rgb))])
        })
    }

    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self, weak screen] value in
            if let self, let amount = value.asInt { screen?.set("preview", record(stars: Int64(amount))) }
        }
    }

    func finish(_ result: Value) {
        guard case let .record(fields) = result, fields["topUp"]?.isTruthy == true, let amount = fields["amount"]?.asInt else { return }
        StoriesHooks.shared.showStarsTopupPurchase(context, myPeer, Int64(amount), context.hostWindow)
    }

    private func record(stars: Int64) -> Value {
        row(stars: stars).value
    }
}

import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientNewsReactions {
    typealias Reaction = MessageReaction.Reaction

    let engine: TelegramEngine
    let media: ClientMedia

    func observe(_ message: Message) -> Signal<State, NoError> {
        typealias Item = TelegramEngine.EngineData.Item
        let data = engine.data.subscribe(Item.Messages.Message(id: message.id), Item.Peer.AllowedReactions(id: message.id.peerId),
                                         Item.Peer.Peer(id: engine.account.peerId), Item.Configuration.UserLimits(isPremium: true))
        return combineLatest(data, engine.stickers.availableReactions()) |> deliverOnMainQueue |> map { [engine, media] data, catalog in
            let (current, access, account, limits) = data
            guard let post = current?._asMessage() else { return State(nil) }
            let enabled = catalog?.reactions.filter(\.isEnabled) ?? []
            let options: [Reaction]
            switch access.knownValue ?? .all {
            case .all:
                options = enabled.filter { !$0.isPremium }.map(\.value)
            case let .limited(list):
                options = list.filter { value in
                    if case .custom = value { return true }
                    return enabled.contains { $0.value == value }
                }
            case .empty:
                return State(post, media: media)
            }
            let limit = account?.isPremium == true ? Int(limits.maxReactionsPerMessage) : 1
            return State(post, media: media, options: options, limit: limit) { values in
                engine.messages.setMessageReactions(ids: [post.id], reactions: values)
            }
        }
    }

    struct State {
        let chips: [Value]
        let allowed: [Value]
        let canReact: Bool
        private let change: (String) -> Bool

        init(_ message: Message?, media: ClientMedia? = nil, options: [Reaction] = [], limit: Int = 1, send: (([UpdateMessageReaction]) -> Void)? = nil) {
            let reactions = message?.effectiveReactions(isTags: false) ?? []
            let selected = reactions.filter { $0.isSelected && $0.value != .stars }
                .sorted { ($0.chosenOrder ?? 0) < ($1.chosenOrder ?? 0) }.map(\.value)
            func file(_ id: Int64) -> TelegramMediaFile? {
                message?.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: id)] as? TelegramMediaFile
            }
            var actions: [String: Reaction] = [:]
            func chip(_ value: Reaction, count: String) -> Value? {
                let id: String
                var emoji = Value.null, icon = Value.null
                switch value {
                case let .builtin(text):
                    id = "b:" + text
                    emoji = .string(text)
                case let .custom(number):
                    id = "c:\(number)"
                    if let file = file(number), let alt = TelegramMediaFile.Accessor(file).customEmojiAlt { emoji = .string(alt) }
                    if let media {
                        media.custom(number, message)
                        icon = .string(ClientMedia.emoji + String(number))
                    } else if emoji == .null { return nil }
                case .stars:
                    return nil
                }
                let chosen = selected.contains(value)
                if chosen || options.contains(value) { actions[id] = value }
                return ["id": .string(id), "emoji": emoji, "file": icon, "stars": false, "count": .string(count), "chosen": .bool(chosen)]
            }
            chips = reactions.sorted { $0.count > $1.count }.compactMap { chip($0.value, count: String($0.count)) }
            allowed = options.compactMap { chip($0, count: "") }
            canReact = send != nil && !actions.isEmpty
            change = { id in
                guard let send, let value = actions[id] else { return false }
                var values = selected
                if let index = values.firstIndex(of: value) {
                    values.remove(at: index)
                } else {
                    values.append(value)
                    values = Array(values.suffix(max(1, limit)))
                }
                send(values.compactMap { reaction in
                    switch reaction {
                    case let .builtin(text): return .builtin(text)
                    case let .custom(number): return .custom(fileId: number, file: file(number))
                    case .stars: return nil
                    }
                })
                return true
            }
        }

        func record(y: Double = 0) -> Value {
            guard !chips.isEmpty else { return .null }
            return ["y": .double(y), "chips": .list(chips), "canReact": .bool(canReact), "motion": false, "pulse": .null]
        }

        @discardableResult
        func toggle(_ id: String) -> Bool { change(id) }
    }
}

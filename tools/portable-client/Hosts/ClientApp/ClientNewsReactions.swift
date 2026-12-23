import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientNewsReactions {
    typealias Reaction = MessageReaction.Reaction

    let engine: TelegramEngine
    let media: ClientMedia

    struct Access {
        var options: [PeerId: [Reaction]] = [:]
        var limit = 1
        var send: ((MessageId, [UpdateMessageReaction]) -> Void)?

        func state(_ message: Message?, media: ClientMedia? = nil, menu: Bool = false) -> State {
            guard let message, let options = options[message.id.peerId], let send else { return State(message, media: media) }
            return State(message, media: media, options: options, limit: limit, menu: menu) { send(message.id, $0) }
        }
    }

    static var catalogKey: EngineDataBuffer {
        let key = EngineDataBuffer(length: MemoryLayout<Int64>.size)
        key.setInt64(0, value: 0)
        return key
    }

    func observe(_ peers: Set<PeerId>) -> Signal<Access, NoError> {
        typealias Item = TelegramEngine.EngineData.Item
        let allowed = EngineDataMap(peers.map { Item.Peer.AllowedReactions(id: $0) })
        let data = engine.data.subscribe(allowed, Item.Peer.Peer(id: engine.account.peerId), Item.Configuration.UserLimits(isPremium: true))
        let catalog = engine.data.subscribe(Item.ItemCache.Item(collectionId: Namespaces.CachedItemCollection.availableReactions, id: Self.catalogKey))
            |> map { $0?.get(AvailableReactions.self) }
        return combineLatest(data, catalog) |> map { [engine] data, catalog in
            let (access, account, limits) = data
            let entries = catalog?.reactions ?? []
            let all = Self.options(.all, catalog: entries)
            let options = access.compactMapValues { value in
                let rule = value.knownValue ?? .all
                return rule == .all ? all : Self.options(rule, catalog: entries)
            }
            let limit = account?.isPremium == true ? Int(limits.maxReactionsPerMessage) : 1
            return Access(options: options, limit: limit) { id, values in
                engine.messages.setMessageReactions(ids: [id], reactions: values)
            }
        }
    }

    static func options(_ access: PeerAllowedReactions, catalog: [AvailableReactions.Reaction]) -> [Reaction]? {
        let enabled = catalog.filter { $0.isEnabled && $0.value != .stars }
        switch access {
        case .all:
            return enabled.filter { !$0.isPremium }.map(\.value)
        case let .limited(list):
            let available = Set(enabled.map(\.value))
            return list.filter { value in
                if case .custom = value { return true }
                return available.contains(value)
            }
        case .empty:
            return nil
        }
    }

    struct State {
        let chips: [Value]
        let allowed: [Value]
        let canReact: Bool
        private let canTapChips: Bool
        private let change: (String) -> Bool

        init(_ message: Message?, media: ClientMedia? = nil, options: [Reaction] = [], limit: Int = 1, menu: Bool = true, send: (([UpdateMessageReaction]) -> Void)? = nil) {
            let reactions = message?.effectiveReactions(isTags: false) ?? []
            let selected = reactions.filter { $0.isSelected && $0.value != .stars }
                .sorted { ($0.chosenOrder ?? 0) < ($1.chosenOrder ?? 0) }.map(\.value)
            func file(_ id: Int64) -> TelegramMediaFile? {
                message?.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: id)] as? TelegramMediaFile
            }
            var actions: [String: Reaction] = [:]
            var allEnabled = true
            func chip(_ value: Reaction, count: String) -> Value? {
                let id: String
                var emoji = Value.null, icon = Value.null
                switch value {
                case let .builtin(text):
                    id = "b:" + text
                    emoji = .string(text)
                    if !count.isEmpty { icon = .string("chat-reaction-emoji:" + text) }
                case let .custom(number):
                    id = "c:\(number)"
                    let alt = file(number).flatMap { TelegramMediaFile.Accessor($0).customEmojiAlt }
                    if let alt { emoji = .string(alt) }
                    if let media {
                        media.custom(number, message)
                        icon = .string(ClientMedia.emoji + String(number) + (alt.map { ":" + $0 } ?? ""))
                    } else if emoji == .null { return nil }
                case .stars:
                    return nil
                }
                let chosen = selected.contains(value)
                let enabled = send != nil && (chosen || options.contains(value))
                if enabled { actions[id] = value } else { allEnabled = false }
                return ["id": .string(id), "emoji": emoji, "file": icon, "stars": false, "count": .string(count), "chosen": .bool(chosen), "canReact": .bool(enabled)]
            }
            chips = reactions.sorted { $0.count > $1.count }.compactMap { chip($0.value, count: String($0.count)) }
            allowed = menu ? options.compactMap { chip($0, count: "") } : []
            canReact = !actions.isEmpty
            canTapChips = canReact && allEnabled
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
            return ["y": .double(y), "chips": .list(chips), "canReact": .bool(canTapChips), "motion": false, "pulse": .null]
        }

        @discardableResult
        func toggle(_ id: String) -> Bool { change(id) }
    }
}

import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import Reactions
import TelegramUtils
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

public enum ReactionsLoomLibrary {
    private final class Holder {
        var store: ReactionsLoomStore?
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder()
        libraries.implementSource("reactions.settings") { args, _, update in
            guard args.count == 3 else { return {} }
            if holder.store == nil, let peer = args[0].asInt {
                holder.store = ReactionsLoomStore(context, peerId: PeerId(Int64(peer)), mode: args[1].text, allowed: args[2])
            }
            guard let store = holder.store else { return {} }
            return store.subscribe(update)
        }
        libraries.implementAction("reactions.setChat") { args, _ in
            guard args.count == 1 else { return }
            holder.store?.setChat(args[0].text)
        }
        libraries.implementAction("reactions.toggle") { args, _ in
            guard args.count == 1 else { return }
            holder.store?.toggle(reaction(args[0].text))
        }
        libraries.implementAction("reactions.toggleAll") { _, _ in
            holder.store?.toggleAll()
        }
        libraries.implementAction("reactions.setQuick") { args, _ in
            guard args.count == 1 else { return }
            holder.store?.setQuick(reaction(args[0].text))
        }
        return libraries
    }

    public static func value(_ allowed: PeerAllowedReactions?) -> Value {
        switch allowed {
        case let .limited(reactions)?:
            return .record(["chat": .string("some"), "ids": .list(reactions.map { .string(id($0)) })])
        case .empty?:
            return .record(["chat": .string("none"), "ids": .list([])])
        case .all?, nil:
            return .record(["chat": .string("all"), "ids": .list([])])
        }
    }

    static func id(_ reaction: MessageReaction.Reaction) -> String {
        switch reaction {
        case let .builtin(value): return value
        case let .custom(fileId): return "custom:\(fileId)"
        case .stars: return "stars"
        }
    }

    static func reaction(_ id: String) -> MessageReaction.Reaction {
        if id == "stars" { return .stars }
        if id.hasPrefix("custom:"), let fileId = Int64(id.dropFirst("custom:".count)) { return .custom(fileId) }
        return .builtin(id)
    }
}

private final class ReactionsLoomStore {
    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let mode: String
    private let disposable = DisposableSet()
    private var enabled: [AvailableReactions.Reaction] = []
    private var selected: [MessageReaction.Reaction] = []
    private var chat = "all"
    private var quick: MessageReaction.Reaction?
    private var loaded = false
    private var changed = false
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0

    init(_ context: any AccountContextProtocol, peerId: PeerId, mode: String, allowed: Value) {
        self.context = context
        self.peerId = peerId
        self.mode = mode
        if case let .record(fields) = allowed {
            chat = fields["chat"]?.asString ?? "all"
            if case let .list(ids)? = fields["ids"] {
                selected = ids.map { ReactionsLoomLibrary.reaction($0.text) }
            }
        }
        if let available = context.reactions.available {
            load(available)
        } else {
            disposable.add((context.reactions.stateValue |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] available in
                if let available = available { self?.load(available) }
            }))
        }
        if mode == "quick" {
            let settings = context.account.postbox.preferencesView(keys: [PreferencesKeys.reactionSettings])
                |> map { view -> MessageReaction.Reaction? in
                    view.values[PreferencesKeys.reactionSettings]?.get(ReactionSettings.self)?.quickReaction ?? ReactionSettings.default.quickReaction
                }
                |> deliverOnMainQueue
            disposable.add(settings.start(next: { [weak self] quick in
                self?.quick = quick
                self?.publish()
            }))
        }
    }

    deinit {
        disposable.dispose()
        guard changed, mode != "quick" else { return }
        let updated: PeerAllowedReactions
        if mode == "group" {
            switch chat {
            case "none": updated = .empty
            case "some": updated = .limited(selected)
            default: updated = .all
            }
        } else if selected.isEmpty {
            updated = .empty
        } else if selected.count == enabled.count {
            updated = .all
        } else {
            updated = .limited(selected)
        }
        _ = context.engine.peers.updatePeerReactionSettings(peerId: peerId, reactionSettings: .init(allowedReactions: updated, maxReactionCount: nil, starsAllowed: nil)).startStandalone()
    }

    private func load(_ available: AvailableReactions) {
        enabled = available.enabled
        if chat == "all" {
            selected = enabled.map { $0.value }
        }
        loaded = true
        publish()
    }

    private var value: Value {
        let rows: [Value] = enabled.enumerated().map { i, reaction in
            let on = mode == "quick" ? (quick.map { $0 == reaction.value } ?? (i == 0)) : selected.contains(reaction.value)
            return .record(["id": .string(ReactionsLoomLibrary.id(reaction.value)), "title": .string(reaction.title), "on": .bool(on)])
        }
        return .record(["chat": .string(chat), "allowed": .bool(!selected.isEmpty), "reactions": .list(rows)])
    }

    private func publish() {
        guard loaded else { return }
        let v = value
        subscribers.values.forEach { $0(v) }
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        if loaded { update(value) }
        return { [weak self] in self?.subscribers[id] = nil }
    }

    func setChat(_ value: String) {
        chat = value
        if value == "some" {
            let first = enabled.count > 2 ? [enabled[0].value, enabled[1].value] : []
            selected = selected.filter { first.contains($0) }
        }
        changed = true
        publish()
    }

    func toggle(_ reaction: MessageReaction.Reaction) {
        if selected.contains(reaction) {
            selected.removeAll(where: { $0 == reaction })
        } else {
            selected.append(reaction)
        }
        changed = true
        publish()
    }

    func toggleAll() {
        let isPremium = context.isPremium
        selected = selected.isEmpty ? enabled.filter { !$0.isPremium || isPremium }.map { $0.value } : []
        changed = true
        publish()
    }

    func setQuick(_ reaction: MessageReaction.Reaction) {
        context.reactions.updateQuick(reaction)
    }
}

public final class ReactionsLoomImages: LoomImageSource {
    private static let prefix = "reaction:"
    private let postbox: Postbox
    private let available: [AvailableReactions.Reaction]
    private var cache: [String: CGImage] = [:]

    public init(context: any AccountContextProtocol) {
        self.postbox = context.account.postbox
        self.available = context.reactions.available?.enabled ?? []
    }

    public func handles(_ name: String) -> Bool {
        name.hasPrefix(ReactionsLoomImages.prefix)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = cache[name] {
            update(image, false)
            return nil
        }
        let id = String(name.dropFirst(ReactionsLoomImages.prefix.count))
        guard let reaction = available.first(where: { ReactionsLoomLibrary.id($0.value) == id }) else { return nil }
        let file = reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse()
        let arguments = TransformImageArguments(corners: .init(), imageSize: NSMakeSize(size.width * 2, size.height * 2), boundingSize: size, intrinsicInsets: NSEdgeInsetsZero, emptyColor: nil)
        let signal = chatMessageSticker(postbox: postbox, file: .standalone(media: file), small: false, scale: scale)
            |> map { value in value.execute(arguments, value.data)?.generateImage() }
            |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] image in
            guard let image = image else { return }
            self?.cache[name] = image
            update(image, false)
        })
        return LoomImageRequest {
            disposable.dispose()
        }
    }
}

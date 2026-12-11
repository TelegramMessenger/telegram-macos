import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

public enum ReactionsLoomLibrary {
    private static let builtinKeyPrefix = "builtin:"

    private final class Holder {
        var store: ReactionsLoomStore?
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder()
        libraries.implementSource("reactions.settings") { args, _, update in
            guard args.count == 3 else { return {} }
            if holder.store == nil, let peer = args[0].asInt {
                holder.store = ReactionsLoomStore(context, peerId: PeerId(Int64(peer)), mode: args[1].text)
            }
            guard let store = holder.store else { return {} }
            return store.subscribe(update)
        }
        libraries.implement("reactions.selectionKey") { args in
            .string(selectionKey(reaction(args[0].text)))
        }
        libraries.implement("reactions.isPremium") { _ in
            .bool(context.isPremium)
        }
        for action in ["setChat", "toggle", "toggleAll", "draftChanged"] {
            libraries.implementAction("reactions." + action) { _, call in
                guard let view = call.origin as? LoomView,
                      case let .record(draft)? = view.runtime.value(of: "draft"),
                      case let .record(selection)? = draft["commit"] else { return }
                holder.store?.stage(selection)
            }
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

    static func selectionKey(_ reaction: MessageReaction.Reaction) -> String {
        if case let .builtin(value) = reaction { return builtinKeyPrefix + value }
        return id(reaction)
    }

    static func selectedReaction(_ key: String) -> MessageReaction.Reaction {
        let prefix = builtinKeyPrefix.utf8
        if key.utf8.starts(with: prefix) {
            return .builtin(String(decoding: key.utf8.dropFirst(prefix.count), as: UTF8.self))
        }
        return reaction(key)
    }
}

private final class ReactionsLoomStore {
    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let mode: String
    private let disposable = DisposableSet()
    private var catalog: [Value]?
    private var quick: MessageReaction.Reaction?
    private var pending: PeerAllowedReactions?
    private var subscribers: [Int: (Value) -> Void] = [:]
    private var nextId = 0

    init(_ context: any AccountContextProtocol, peerId: PeerId, mode: String) {
        self.context = context
        self.peerId = peerId
        self.mode = mode
        if let available = AppActions.perform(.channelSettingsAvailableReactions, context) ?? nil {
            load(available)
        } else {
            disposable.add(((AppActions.perform(.channelSettingsReactionsState, context) ?? .single(nil)) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] available in
                if let available = available { self?.load(available) }
            }))
        }
        if mode == "quick" {
            let settings = context.engine.loomQuickReaction() |> deliverOnMainQueue
            disposable.add(settings.start(next: { [weak self] quick in
                self?.quick = quick
                self?.publish()
            }))
        }
    }

    deinit {
        disposable.dispose()
        save()
    }

    private func save() {
        guard let pending else { return }
        _ = context.engine.peers.updatePeerReactionSettings(peerId: peerId, reactionSettings: .init(allowedReactions: pending, maxReactionCount: nil, starsAllowed: nil)).startStandalone()
    }

    private func load(_ available: AvailableReactions) {
        catalog = available.reactions.map { reaction in
            .record([
                "id": .string(ReactionsLoomLibrary.id(reaction.value)),
                "key": .string(ReactionsLoomLibrary.selectionKey(reaction.value)),
                "title": .string(reaction.title),
                "isEnabled": .bool(reaction.isEnabled),
                "isPremium": .bool(reaction.isPremium)
            ])
        }
        publish()
    }

    private var value: Value? {
        guard let catalog else { return nil }
        return .record([
            "catalog": .list(catalog),
            "quick": quick.map { .string(ReactionsLoomLibrary.selectionKey($0)) } ?? .null
        ])
    }

    private func publish() {
        guard let value else { return }
        subscribers.values.forEach { $0(value) }
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = update
        if let value { update(value) }
        return { [weak self] in self?.subscribers[id] = nil }
    }

    func stage(_ selection: LoomRecord) {
        guard mode != "quick" else { return }
        switch selection["chat"]?.asString {
        case "none":
            pending = .empty
        case "all":
            pending = .all
        case "some":
            guard let keys = selection["keys"]?.asList else { return }
            pending = .limited(keys.map { ReactionsLoomLibrary.selectedReaction($0.text) })
        default:
            return
        }
    }

    func setQuick(_ reaction: MessageReaction.Reaction) {
        AppActions.perform(.channelSettingsUpdateQuickReaction, context, reaction)
    }
}

public final class ReactionsLoomImages: LoomImageSource {
    private static let prefix = "reaction:"
    private let postbox: Postbox
    private let available: [AvailableReactions.Reaction]
    private var cache: [String: CGImage] = [:]

    public init(context: any AccountContextProtocol) {
        self.postbox = context.account.postbox
        self.available = (AppActions.perform(.channelSettingsAvailableReactions, context) ?? nil)?.enabled ?? []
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

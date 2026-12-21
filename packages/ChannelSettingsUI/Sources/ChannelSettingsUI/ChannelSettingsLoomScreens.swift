import ChatModeTypes
import Foundation
import InputDataUI
import LoomCore
import LoomAppKit
import LoomTelegram
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramUtils

public struct ChannelReactionsEmojiPicker {
    public let controller: LoomScreenHost
    public let setSelectedIds: ([Int64]) -> Void

    public init(controller: LoomScreenHost, setSelectedIds: @escaping ([Int64]) -> Void) {
        self.controller = controller
        self.setSelectedIds = setSelectedIds
    }
}

public extension AppAction where Input == (PeerId, [Int64], (StickerPackItem) -> Void), Output == ChannelReactionsEmojiPicker? {
    static var channelSettingsMakeReactionsEmojiPicker: Self { .init("channelSettings.makeReactionsEmojiPicker") }
}

public extension AppAction where Input == (PeerId, ChatCustomContentsProtocol), Output == LoomScreenHost {
    static var channelSettingsMakeCustomChatController: Self { .init("channelSettings.makeCustomChatController") }
}

public extension AppAction where Input == (LoomView, String, Int64, () -> (fileId: Int64, file: TelegramMediaFile?, text: String)?, Int?), Output == Bool {
    static var channelSettingsToggleReactionInput: Self { .init("channelSettings.toggleReactionInput") }
}

extension LoomScreenArguments {
    var peerId: PeerId? {
        native("peerId", as: PeerId.self)
            ?? state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? state["peerId"]?.asString.flatMap(Int64.init).map(PeerId.init)
    }
}

public enum ChannelSettingsLoomScreens {
    private static let paidReactionFile: TelegramMediaFile = {
        let resource = LocalBundleResource(name: "premium_reaction_6", ext: "tgs")
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
    }()

    public static func channelReactionsState(context: any AccountContextProtocol, peerId: PeerId, allowed: PeerAllowedReactions?, maximum: Int32?, paid: Bool?) -> [String: Value] {
        let selection: Value
        switch allowed {
        case .all?: selection = .string("all")
        case .empty?: selection = .string("empty")
        case let .limited(reactions)?:
            selection = .list(reactions.map { reaction in
                switch reaction {
                case let .builtin(emoji): return .record(["builtin": .string(emoji)])
                case let .custom(id): return .record(["custom": .string(String(id))])
                case .stars: return .record(["stars": .bool(true)])
                }
            })
        case nil: selection = .null
        }
        return [
            "peerId": .string(String(peerId.toInt64())),
            "allowed": selection,
            "paid": paid.map(Value.bool) ?? .null,
            "paidId": .string(String(paidReactionFile.fileId.id)),
            "maximum": maximum.map { .int(Int($0)) } ?? .null,
        ]
    }

    static func reactionPicker(_ context: any AccountContextProtocol, _ peerId: PeerId, _ available: AvailableReactions) -> LoomLibraries {
        let session = ChannelReactionsSession(context: context, peerId: peerId, available: available, paidReactionFile: paidReactionFile)
        return LoomTelegramLibraries.requests { command, args, call in
            session.handle(command, args: args, call: call)
            call.reply(.null)
        }
    }

    public static func register() {
        LoomScreenRegistry.register("channel.suggestpost", bundle: .module)
        LoomScreenRegistry.registerScreen("channel.reactions", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let peerId = arguments.peerId,
                  let available = arguments.native("availableReactions", as: AvailableReactions.self) else { return nil }
            let libraries = reactionPicker(context, peerId, available)
            return LoomScreenConfiguration(account: context, state: arguments.state, stickers: [paidReactionFile], libraries: libraries)
        }
        LoomScreenRegistry.register("channel.groupemojipack", bundle: .module)
        LoomScreenRegistry.register("channel.groupstickerset", bundle: .module)
        LoomScreenRegistry.register("channel.discussion", bundle: .module)
        LoomScreenRegistry.register("channel.discussion.set", bundle: .module)
    }
}

private final class ChannelReactionsSession {
    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let builtins: [Int64: MessageReaction.Reaction]
    private let paidReactionFile: TelegramMediaFile
    private let paidId: Int64
    private let paidPickerId: Int64?
    private var picker: ChannelReactionsEmojiPicker?
    private var picked: ((Int64, String) -> Void)?
    private var pickedFiles: [Int64: TelegramMediaFile] = [:]

    init(context: any AccountContextProtocol, peerId: PeerId, available: AvailableReactions, paidReactionFile: TelegramMediaFile) {
        self.context = context
        self.peerId = peerId
        self.paidReactionFile = paidReactionFile
        self.paidId = paidReactionFile.fileId.id
        self.builtins = Dictionary(available.reactions.map { ($0.activateAnimation.fileId.id, $0.value) }, uniquingKeysWith: { first, _ in first })
        self.paidPickerId = available.reactions.first(where: { $0.value == .stars })?.activateAnimation.fileId.id
    }

    deinit {
        picker?.controller.closePopover()
    }

    private func selectedIds(_ selected: Value) -> [Int64] {
        (selected.asList ?? []).compactMap { value in
            Int64(value.text).map { $0 == paidId ? (paidPickerId ?? $0) : $0 }
        }
    }

    func handle(_ command: String, args: [Value], call: LoomCall) {
        switch command {
        case "pick":
            guard args.count == 3, let event = args[0].asString, let anchor = args[1].asString,
                  let view = call.origin as? LoomView, view.element(id: anchor) != nil else { return }
            let picker: ChannelReactionsEmojiPicker
            if let current = self.picker {
                picker = current
            } else {
                guard let created = AppActions.perform(.channelSettingsMakeReactionsEmojiPicker, context, (peerId, selectedIds(args[2]), { [weak self] sticker in
                    guard let self else { return }
                    let file = sticker.file._parse()
                    let id = file.fileId.id
                    let builtinEmoji = self.builtins[id].map { if case let .builtin(value) = $0 { return value }; return "" }
                    let customEmojiText = file.attributes.compactMap { if case let .CustomEmoji(_, _, alt, _) = $0 { return alt }; return nil }.first
                    self.pickedFiles[id] = file
                    self.picked?(id, builtinEmoji ?? customEmojiText ?? file.stickerText ?? clown)
                })) ?? nil else { return }
                picker = created
                self.picker = picker
            }
            picked = { id, emoji in call.send(event, [.string(String(id)), .string(emoji)]) }
            picker.setSelectedIds(selectedIds(args[2]))
            LoomPopovers.show(picker.controller, in: view, element: anchor, edge: .maxY, inset: NSMakePoint(-325, -200), isStatic: true, closeOnMouseExit: false)
        case "syncPicker":
            if let selected = args.first { picker?.setSelectedIds(selectedIds(selected)) }
        case "closePicker":
            picker?.controller.closePopover()
        case "toggle":
            guard args.count == 4, let field = args[0].asString, let id = args[1].asString, let emoji = args[2].asString,
                  let fileId = Int64(id) else { return }
            let prepend = args[3].isTruthy
            let paidId = self.paidId, paidFile = self.paidReactionFile
            guard let view = call.origin as? LoomView,
                  AppActions.perform(.channelSettingsToggleReactionInput, context, (view, field, fileId, {
                      guard !emoji.isEmpty else { return nil }
                      let file = fileId == paidId ? paidFile : self.pickedFiles[fileId]
                      return (fileId, file, emoji)
                  }, prepend ? 0 : nil)) == true else {
                call.send("toggleFallback", [.string(field), .string(id), .string(emoji), .bool(prepend)])
                return
            }
        default:
            break
        }
    }
}

public enum ForumSettingsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("forum.settings", bundle: .module)
    }
}

public enum GigagroupLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("gigagroup.landing", bundle: .module)
    }
}

public enum InactiveChannelsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("channel.inactive", bundle: .module)
    }
}

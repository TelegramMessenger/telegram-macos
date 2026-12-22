import ChatModeTypes
import Foundation
import InputDataUI
import LoomCore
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

public extension AppAction where Input == (LoomView, String, Int64, () -> (fileId: Int64, file: TelegramMediaFile?, text: String)?, Int?), Output == Bool {
    static var channelSettingsToggleReactionInput: Self { .init("channelSettings.toggleReactionInput") }
}

final class ChannelReactionsSession: LoomBoundLibrary {
    private static let paidReactionFile: TelegramMediaFile = {
        let resource = LocalBundleResource(name: "premium_reaction_6", ext: "tgs")
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
    }()

    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let builtins: [Int64: MessageReaction.Reaction]
    private let paidId = ChannelReactionsSession.paidReactionFile.fileId.id
    private let paidPickerId: Int64?
    private let opening: LoomScreenArguments
    private var picker: ChannelReactionsEmojiPicker?
    private var picked: ((Int64, String) -> Void)?
    private var pickedFiles: [Int64: TelegramMediaFile] = [:]

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer() ?? arguments.peer("peer") else { return nil }
        (self.context, self.peerId, opening) = (context, peerId, arguments)
        let available: AvailableReactions? = arguments.native("availableReactions") ?? context.reactions.available
        let reactions = available?.reactions ?? []
        builtins = Dictionary(reactions.map { ($0.activateAnimation.fileId.id, $0.value) }, uniquingKeysWith: { first, _ in first })
        paidPickerId = reactions.first(where: { $0.value == .stars })?.activateAnimation.fileId.id
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = LoomTelegramLibraries.requests { [weak self] command, args, call in
            self?.handle(command, args: args, call: call)
            call.reply(.null)
        }
        let allowed: PeerAllowedReactions? = opening.native("allowed")
        if opening.id == "peerinfo.reactions" {
            screen.images = ReactionsLoomImages(context: context)
            screen.state["hasPicker"] = .bool(context.reactions.available != nil)
            if case let .limited(reactions)? = allowed { screen.state["limited"] = .list(reactions.map { .string(reactionId($0)) }) }
            if case .empty? = allowed { screen.state["disabled"] = true }
        } else {
            screen.stickers.append(Self.paidReactionFile)
            screen.state["paidId"] = .string(String(paidId))
            switch allowed {
            case .all?: screen.state["allowed"] = "all"
            case .empty?: screen.state["allowed"] = "empty"
            case let .limited(reactions)?:
                screen.state["allowed"] = .list(reactions.map { reaction in
                    switch reaction {
                    case let .builtin(emoji): return ["builtin": .string(emoji)]
                    case let .custom(id): return ["custom": .string(String(id))]
                    case .stars: return ["stars": true]
                    }
                })
            case nil: break
            }
        }
    }

    deinit {
        picker?.controller.closePopover()
    }

    private func selectedIds(_ selected: Value) -> [Int64] {
        (selected.asList ?? []).compactMap { value in
            Int64(value.text).map { $0 == paidId ? (paidPickerId ?? $0) : $0 }
        }
    }

    private func handle(_ command: String, args: [Value], call: LoomCall) {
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
            let paidId = self.paidId, paidFile = Self.paidReactionFile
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

import ChatModeTypes
import FeatureNavigation
import Foundation
import LocalAnimations
import InputDataUI
import InputTextView
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramUtils

final class ChannelReactionsSession: LoomBoundLibrary, LoomPageBackend {
    private static let paidReactionFile = LocalAnimatedSticker.premium_reaction_6.file

    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let builtins: [Int64: MessageReaction.Reaction]
    private let paidId = ChannelReactionsSession.paidReactionFile.fileId.id
    private let paidPickerId: Int64?
    private let opening: LoomScreenArguments
    private let boostRequest = MetaDisposable()
    private var picker: (any EmojiPicker)?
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
            screen.images = reactionImages(fallback: screen.images)
            screen.state["hasPicker"] = .bool(context.reactions.available != nil)
            if case let .limited(reactions)? = allowed { screen.state["limited"] = .list(reactions.map { .string($0.loomReaction.id) }) }
            if case .empty? = allowed { screen.state["disabled"] = true }
        } else {
            screen.stickers.append(Self.paidReactionFile)
            screen.state["paidId"] = .string(String(paidId))
            switch allowed {
            case .all?: screen.state["allowed"] = "all"
            case .empty?: screen.state["allowed"] = "empty"
            case let .limited(reactions)?: screen.state["allowed"] = .list(reactions.map { $0.loomReaction.value })
            case nil: break
            }
        }
    }

    deinit { close() }

    func close() {
        boostRequest.dispose()
        picker?.controller.closePopover()
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard case let .channelBoosts(key) = read.fields, opening.id == "channel.reactions",
              context.account === backend.engine.account, key == String(peerId.toInt64()) else { return nil }
        let status = context.engine.peers.getChannelBoostStatus(peerId: peerId) |> map { status in
            LoomAppDataUpdate(["status": status?.loomBoostStatus ?? .null])
        }
        let request = (backend.visible(peerId, status) |> deliverOnMainQueue).start(next: emit)
        boostRequest.set(request)
        return request.dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setReactions(key, fields) = write.fields, let id = backend.peerId(key) else { return false }
        let allowed: PeerAllowedReactions, stars: Bool? = if case let .bool(on)? = fields["starsAllowed"] { on } else { nil }
        switch fields["allowed"] {
        case "all": allowed = .all
        case "empty": allowed = .empty
        case let .list(items)?: allowed = .limited(items.compactMap(LoomAppDataAccountBackend.reaction))
        default: call.fail("invalid"); return true
        }
        let settings = PeerReactionSettings(allowedReactions: allowed, maxReactionCount: fields["maxReactionCount"]?.asInt.flatMap(Int32.init(exactly:)), starsAllowed: stars)
        backend.whenVisible(id, otherwise: { call.fail("hidden") }) {
            backend.complete(call, backend.engine.peers.updatePeerReactionSettings(peerId: id, reactionSettings: settings), error: { $0 == .boostRequired ? "boostRequired" : "failed" })
        }
        return true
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
            if picker == nil {
                picker = AppActions.perform(.featureEmojiPicker, context, ("channelReactions", peerId, selectedIds(args[2]), { [weak self] sticker, _ in
                    guard let self else { return }
                    let file = sticker.file._parse()
                    let id = file.fileId.id
                    let builtinEmoji = self.builtins[id]?.string
                    let customEmojiText = file.attributes.compactMap { if case let .CustomEmoji(_, _, alt, _) = $0 { return alt }; return nil }.first
                    self.pickedFiles[id] = file
                    self.picked?(id, builtinEmoji ?? customEmojiText ?? file.stickerText ?? clown)
                })) ?? nil
            }
            guard let picker else { return }
            picked = { id, emoji in call.send(event, [.string(String(id)), .string(emoji)]) }
            picker.select(selectedIds(args[2]))
            LoomPopovers.show(picker.controller, in: view, element: anchor, edge: .maxY, inset: NSMakePoint(-325, -200), isStatic: true, closeOnMouseExit: false)
        case "syncPicker":
            if let selected = args.first { picker?.select(selectedIds(selected)) }
        case "closePicker":
            picker?.controller.closePopover()
        case "toggle":
            guard args.count == 4, let field = args[0].asString, let id = args[1].asString, let emoji = args[2].asString,
                  let fileId = Int64(id) else { return }
            let prepend = args[3].isTruthy
            guard let view = call.origin as? LoomView,
                  let input = LoomRichInputControl.find(in: view, id: field) else {
                call.send("toggleFallback", [.string(field), .string(id), .string(emoji), .bool(prepend)])
                return
            }
            if !input.removeCustomEmoji(fileId), !emoji.isEmpty {
                let file = fileId == paidId ? Self.paidReactionFile : pickedFiles[fileId]
                input.insert(file.map { .animated($0, text: emoji) } ?? .animated(fileId, text: emoji), at: prepend ? 0 : nil)
            }
        default:
            break
        }
    }

    private func reactionImages(fallback: LoomImageSource?) -> LoomMediaImages {
        let postbox = context.account.postbox
        let available = Dictionary((context.reactions.available?.enabled ?? []).map { ("reaction:" + $0.value.loomReaction.id, $0) }, uniquingKeysWith: { first, _ in first })
        return LoomMediaImages(fallback: fallback) { key in
            guard let reaction = available[key] else { return nil }
            let file = reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse()
            return LoomMediaImages.Item(media: file, dimensions: nil, arguments: { size, _, _ in
                TransformImageArguments(corners: .init(), imageSize: CGSize(width: size.width * 2, height: size.height * 2), boundingSize: size)
            }) { scale in
                chatMessageSticker(postbox: postbox, file: .standalone(media: file), small: false, scale: scale)
            }
        }
    }
}

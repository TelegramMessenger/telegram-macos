import ChatModeTypes
import FeatureNavigation
import Foundation
import LocalAnimations
import Localization
import InputDataUI
import InputTextView
import LoomApp
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramUtils

final class ChannelReactionsSession: LoomBoundLibrary, LoomPageBackend {
    private static let paidReactionFile = LocalAnimatedSticker.premium_reaction_6.file

    private let context: any AccountContextProtocol
    private let peerId: EnginePeer.Id
    private let builtins: [Int64: MessageReaction.Reaction]
    private let paidId = ChannelReactionsSession.paidReactionFile.fileId.id
    private let paidPickerId: Int64?
    private let opening: LoomScreenArguments
    private let boostRequest = MetaDisposable()
    private var picker: (any EmojiPicker)?
    private var picked: ((Int64, String) -> Void)?
    private var pickedFiles: [Int64: TelegramMediaFile] = [:]
    private var opened: PeerReactionSettings?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer() ?? arguments.peer("peer") else { return nil }
        (self.context, self.peerId, opening) = (context, peerId, arguments)
        let reactions = (arguments.native("availableReactions") ?? context.reactions.available)?.reactions ?? []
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
            screen.state["allowed"] = allowed.map { if case let .limited(reactions) = $0 { .list(reactions.map { $0.loomReaction.value }) } else { $0 == .all ? "all" : "empty" } }
        }
    }

    deinit { close() }

    func close() {
        boostRequest.dispose()
        picker?.controller.closePopover()
    }

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.fields {
        case .availableReactions:
            let updates = backend.engine.stickers.availableReactions() |> map { available -> LoomAppDataUpdate in
                guard let available else { return LoomAppDataUpdate(.null) }
                var files: [TelegramMediaFile] = []
                let items = available.reactions.map { item in
                    files.append(item.activateAnimation._parse())
                    let (id, reaction) = item.value.loomReaction
                    return LoomAppData.availableReaction(id: id, title: item.title, isEnabled: item.isEnabled,
                        isPremium: item.isPremium, fileId: String(item.activateAnimation.fileId.id), reaction: reaction)
                }
                return LoomAppDataUpdate(.list(items), native: files)
            }
            return (updates |> deliverOnMainQueue).start(next: emit).dispose
        case let .channelBoosts(key) where opening.id == "channel.reactions" && context.account === backend.engine.account && key == String(peerId.toInt64()):
            let status = context.engine.peers.getChannelBoostStatus(peerId: peerId) |> map { LoomAppDataUpdate(["status": $0?.loomBoostStatus ?? .null]) }
            let request = (backend.visible(peerId, status) |> deliverOnMainQueue).start(next: emit)
            boostRequest.set(request)
            return request.dispose
        default: return nil
        }
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setReactions(key, fields) = write.fields, let id = backend.peerId(key) else { return false }
        guard let own = Self.settings(fields["allowed"], fields["maxReactionCount"], fields["starsAllowed"]) else { call.fail("invalid"); return true }
        let engine = backend.engine, opened = opened, window = context.hostWindow
        let stored = engine.peers.fetchAndUpdateCachedPeerData(peerId: id) |> mapToSignal { $0 ? engine.data.get(TelegramEngine.EngineData.Item.Peer.ReactionSettings(id: id)) : .single(.unknown) }
        let save = stored |> then(.single(.unknown)) |> take(1) |> castError(UpdatePeerAllowedReactionsError.self) |> mapToSignal { now in
            now.knownValue.map { engine.peers.updatePeerReactionSettings(peerId: id, reactionSettings: own.laid(over: $0, since: opened ?? $0)) } ?? .fail(.generic)
        }
        call.waiveTimeout()
        backend.whenVisible(id, otherwise: { call.fail("hidden") }) {
            _ = (save |> deliverOnMainQueue).startStandalone(error: { error in
                if call.isCancelled { LoomAppUI.info(translate(key: "UnknownError", []), for: window) }
                call.fail(error == .boostRequired ? "boostRequired" : "failed")
            }, completed: { call.reply(.null) })
        }
        return true
    }

    private static func settings(_ allowed: Value?, _ maximum: Value?, _ stars: Value?) -> PeerReactionSettings? {
        let listed = allowed?.asList.map { PeerAllowedReactions.limited($0.compactMap(LoomAppDataAccountBackend.reaction)) }, paid: Bool? = if case let .bool(on)? = stars { on } else { nil }
        guard let reactions = allowed == "all" ? .all : allowed == "empty" ? .empty : listed else { return nil }
        return PeerReactionSettings(allowedReactions: reactions, maxReactionCount: maximum?.asInt.flatMap(Int32.init(exactly:)), starsAllowed: paid)
    }

    private func selectedIds(_ selected: Value) -> [Int64] {
        (selected.asList ?? []).compactMap { Int64($0.text).map { $0 == paidId ? (paidPickerId ?? $0) : $0 } }
    }

    private func handle(_ command: String, args: [Value], call: LoomCall) {
        switch command {
        case "opened": opened = Self.settings(args.first, args.dropFirst().first, args.last)
        case "pick":
            guard args.count == 3, let event = args[0].asString, let anchor = args[1].asString,
                  let view = call.origin as? any LoomPageView, view.pageRect(id: anchor) != nil else { return }
            if picker == nil {
                picker = AppActions.perform(.featureEmojiPicker, context, ("channelReactions", peerId, selectedIds(args[2]), { [weak self] sticker, _ in
                    guard let self else { return }
                    let file = sticker.file._parse(), id = file.fileId.id
                    let customEmojiText = file.attributes.compactMap { if case let .CustomEmoji(_, _, alt, _) = $0 { return alt }; return nil }.first
                    self.pickedFiles[id] = file
                    self.picked?(id, self.builtins[id]?.string ?? customEmojiText ?? file.stickerText ?? clown)
                })) ?? nil
            }
            guard let picker else { return }
            picked = { id, emoji in call.send(event, [.string(String(id)), .string(emoji)]) }
            picker.select(selectedIds(args[2]))
            LoomPopovers.show(picker.controller, in: view, element: anchor, edge: .maxY, inset: NSMakePoint(-325, -200), isStatic: true, closeOnMouseExit: false)
        case "syncPicker": if let selected = args.first { picker?.select(selectedIds(selected)) }
        case "closePicker": picker?.controller.closePopover()
        case "toggle":
            guard args.count == 4, let field = args[0].asString, let id = args[1].asString, let emoji = args[2].asString,
                  let fileId = Int64(id) else { return }
            let prepend = args[3].isTruthy
            guard let view = call.origin as? any LoomPageView,
                  let input = LoomRichInputControl.find(in: view, id: field) else {
                return call.send("toggleFallback", [.string(field), .string(id), .string(emoji), .bool(prepend)])
            }
            if !input.removeCustomEmoji(fileId), !emoji.isEmpty {
                let file = fileId == paidId ? Self.paidReactionFile : pickedFiles[fileId]
                input.insert(file.map { .animated($0, text: emoji) } ?? .animated(fileId, text: emoji), at: prepend ? 0 : nil)
            }
        default: break
        }
    }

    private func reactionImages(fallback: LoomImageSource?) -> LoomMediaImages {
        let engine = context.engine
        let available = Dictionary((context.reactions.available?.enabled ?? []).map { ("reaction:" + $0.value.loomReaction.id, $0) }, uniquingKeysWith: { first, _ in first })
        return LoomMediaImages(fallback: fallback) { key in
            guard let reaction = available[key] else { return nil }
            let file = reaction.centerAnimation?._parse() ?? reaction.selectAnimation._parse()
            return LoomMediaImages.Item(media: file, dimensions: nil, arguments: { size, _, _ in
                TransformImageArguments(corners: .init(), imageSize: CGSize(width: size.width * 2, height: size.height * 2), boundingSize: size)
            }) { scale in
                chatMessageSticker(engine: engine, file: .standalone(media: file), small: false, scale: scale)
            }
        }
    }
}

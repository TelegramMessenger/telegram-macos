import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import InputView
import FeatureNavigation
import InputDataUI
import InlineStickerLayer
import LoomCore
import LoomTelegram
import LoomUI
import TelegramMediaResources

public enum ChannelReactionsLoomLibrary {
    private static let paidReactionFile: TelegramMediaFile = {
        let resource = LocalBundleResource(name: "premium_reaction_6", ext: "tgs")
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
    }()

    public static func initialState(context: any AccountContextProtocol, allowed: PeerAllowedReactions?, maximum: Int32?, paid: Bool?) -> [String: Value] {
        initialState(allowed: allowed, maximum: maximum, limit: context.appConfiguration.getGeneralValue("reactions_uniq_max", orElse: 11), paid: paid)
    }

    static func initialState(allowed: PeerAllowedReactions?, maximum: Int32?, limit: Int32, paid: Bool?) -> [String: Value] {
        let selection: Value
        switch allowed {
        case .all?: selection = .string("all")
        case .empty?: selection = .string("empty")
        case let .limited(reactions)?: selection = .list(reactions.map(reactionValue))
        case nil: selection = .null
        }
        return [
            "allowed": selection,
            "paid": paid.map(Value.bool) ?? .null,
            "paidId": .string(String(paidReactionFile.fileId.id)),
            "maximum": maximum.map { .int(Int($0)) } ?? .null,
            "configuredLimit": .int(Int(limit)),
        ]
    }

    private static func reactionValue(_ reaction: MessageReaction.Reaction) -> Value {
        switch reaction {
        case let .builtin(emoji): return .record(["emoji": .string(emoji)])
        case let .custom(id): return .record(["customId": .string(String(id))])
        case .stars: return .string("stars")
        }
    }

    static func availableValue(_ available: AvailableReactions) -> Value {
        .list(available.reactions.map {
            .record(["reaction": reactionValue($0.value), "fileId": .string(String($0.activateAnimation.fileId.id)), "enabled": .bool($0.isEnabled)])
        })
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, available: AvailableReactions) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelReactions])
        let session = Session(context: context, peerId: peerId, available: available)
        libraries.implementSource("channelReactions.available") { _, call, update in
            if let files = (call.origin as? NSView).flatMap({ LoomStickerFiles.owner(of: $0) }) {
                for reaction in available.reactions {
                    files.register(reaction.activateAnimation._parse())
                }
                files.register(paidReactionFile)
            }
            if call.current.isNull { update(availableValue(available)) }
            return {}
        }
        libraries.implementSource("channelReactions.boostLevel") { _, _, update in
            let statuses = combineLatest(context.engine.peers.getChannelBoostStatus(peerId: peerId), context.engine.peers.getMyBoostStatus())
            let request = (statuses |> deliverOnMainQueue).start(next: { stats, myStatus in
                session.stats = stats
                session.myStatus = myStatus
                update(stats.map { .int($0.level) } ?? .null)
            })
            return { request.dispose() }
        }
        libraries.implementAction("channelReactions.pick") { args, call in
            session.pick(event: args[0].text, anchor: args[1].text, selected: args[2], call: call)
        }
        libraries.implementAction("channelReactions.syncPicker") { args, _ in
            session.updatePicker(args[0])
        }
        libraries.implementAction("channelReactions.closePicker") { _, _ in
            session.picker?.controller.closePopover()
        }
        libraries.implementAction("channelReactions.toggle") { args, call in
            session.toggle(field: args[0].text, text: args[1].text, entities: args[2], id: args[3].text, emoji: args[4].text, prepend: args[5].isTruthy, call: call)
        }
        libraries.implementAction("channelReactions.openPackBot") { _, _ in
            AppActions.perform(.channelSettingsOpenStickersBot, context, nil)
        }
        libraries.implementAction("channelReactions.save") { args, call in
            session.save(event: args[0].text, enabled: args[1].isTruthy, selected: args[2], maximum: args[3], paid: args[4], call: call)
        }
        libraries.implementAction("channelReactions.showBoostInfo") { _, call in
            session.showBoostInfo(call)
        }
        return libraries
    }

    private static func edit(text: String, entities: Value, id: String, emoji: String, prepend: Bool) -> (text: Value, entities: Value) {
        guard let fileId = Int64(id) else { return (.string(text), entities) }
        let length = text.utf16.count
        let valid = (entities.asList ?? []).filter { entity in
            guard case let .record(fields) = entity, let offset = fields["offset"]?.asInt, let count = fields["length"]?.asInt else {
                return false
            }
            return offset >= 0 && offset <= length && count > 0 && count <= length - offset
        }
        let state = LoomInputRichText.state(text, .list(valid))
        let draft = NSMutableAttributedString(attributedString: state.attributedString())
        if let range = state.attributes.compactMap({ attribute -> Range<Int>? in
            if case let .animated(range, _, id, _, _) = attribute, id == fileId {
                return range
            }
            return nil
        }).first {
            draft.deleteCharacters(in: NSRange(location: range.lowerBound, length: range.count))
        } else if !emoji.isEmpty {
            draft.insert(.makeAnimated(fileId, text: emoji), at: prepend ? 0 : draft.length)
        }
        return (.string(draft.string), LoomInputRichText.records(chatTextAttributes(from: draft)))
    }

    private final class Session {
        let context: any AccountContextProtocol
        let peerId: PeerId
        let builtins: [Int64: MessageReaction.Reaction]
        let paidId = ChannelReactionsLoomLibrary.paidReactionFile.fileId.id
        let paidPickerId: Int64?
        let saveRequest = MetaDisposable()
        let boostRequest = MetaDisposable()
        var picker: ChannelReactionsEmojiPicker?
        var picked: ((Int64, String) -> Void)?
        var pickedFiles: [Int64: TelegramMediaFile] = [:]
        var stats: ChannelBoostStatus?
        var myStatus: MyBoostStatus?

        init(context: any AccountContextProtocol, peerId: PeerId, available: AvailableReactions) {
            self.context = context
            self.peerId = peerId
            self.builtins = Dictionary(available.reactions.map { ($0.activateAnimation.fileId.id, $0.value) }, uniquingKeysWith: { first, _ in first })
            self.paidPickerId = available.reactions.first(where: { $0.value == .stars })?.activateAnimation.fileId.id
        }

        deinit {
            picker?.controller.closePopover()
            saveRequest.dispose()
            boostRequest.dispose()
        }

        private func selectedIds(_ selected: Value) -> [Int64] {
            (selected.asList ?? []).compactMap { value in
                guard let id = Int64(value.text) else { return nil }
                return id == paidId ? paidPickerId ?? id : id
            }
        }

        func pick(event: String, anchor: String, selected: Value, call: LoomCall) {
            guard let view = call.origin as? LoomView, let control = view.popoverAnchor(id: anchor) else { return }
            let picker: ChannelReactionsEmojiPicker
            if let current = self.picker {
                picker = current
            } else {
                guard let created = AppActions.perform(.channelSettingsMakeReactionsEmojiPicker, context, (peerId, selectedIds(selected), { [weak self] sticker in
                    guard let self else { return }
                    let file = sticker.file._parse()
                    let id = file.fileId.id
                    let builtinEmoji: String? = self.builtins[id].map { reaction in
                        if case let .builtin(value) = reaction { return value }
                        return ""
                    }
                    let customEmojiText: String? = file.attributes.compactMap { attribute in
                        if case let .CustomEmoji(_, _, alt, _) = attribute { return alt }
                        return nil
                    }.first
                    let emoji = builtinEmoji ?? customEmojiText ?? file.stickerText ?? clown
                    self.pickedFiles[id] = file
                    self.picked?(id, emoji)
                })) ?? nil else { return }
                picker = created
                self.picker = picker
            }
            picked = { id, emoji in call.send(event, [.string(String(id)), .string(emoji)]) }
            updatePicker(selected)
            showPopover(for: control, with: picker.controller, edge: .maxY, inset: NSMakePoint(-325, -200), static: true, closeOnMouseExit: false)
        }

        func toggle(field: String, text: String, entities: Value, id: String, emoji: String, prepend: Bool, call: LoomCall) {
            guard let fileId = Int64(id) else { return }
            let paidId = self.paidId
            guard let view = call.origin as? NSView,
                  AppActions.perform(.channelSettingsToggleReactionInput, context, (view, field, fileId, {
                      guard !emoji.isEmpty else { return nil }
                      let file = fileId == paidId ? ChannelReactionsLoomLibrary.paidReactionFile : self.pickedFiles[fileId]
                      return file.map { .makeAnimated($0, text: emoji) } ?? .makeAnimated(fileId, text: emoji)
                  }, prepend ? 0 : nil)) == true else {
                let draft = ChannelReactionsLoomLibrary.edit(text: text, entities: entities, id: id, emoji: emoji, prepend: prepend)
                call.send("input", [.string(field), draft.text, draft.entities])
                return
            }
        }

        func updatePicker(_ selected: Value) {
            picker?.setSelectedIds(selectedIds(selected))
        }

        func save(event: String, enabled: Bool, selected: Value, maximum: Value, paid: Value, call: LoomCall) {
            var seen = Set<Int64>()
            let reactions = (selected.asList ?? []).compactMap { item -> MessageReaction.Reaction? in
                guard let id = Int64(item.text), id != paidId, id != paidPickerId, seen.insert(id).inserted else { return nil }
                return builtins[id] ?? .custom(id)
            }
            let settings = PeerReactionSettings(
                allowedReactions: enabled ? .limited(reactions) : .empty,
                maxReactionCount: maximum.asInt.flatMap(Int32.init(exactly:)),
                starsAllowed: enabled ? (paid == .null ? nil : paid.isTruthy) : false
            )
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            var finished = false
            let signal = context.engine.peers.updatePeerReactionSettings(peerId: peerId, reactionSettings: settings) |> afterDisposed {
                Queue.mainQueue().async {
                    if !finished { call.send(event, [.string("cancelled")]) }
                }
            }
            saveRequest.set(showModalProgress(signal: signal, for: window).start(error: { error in
                finished = true
                switch error {
                case .boostRequired: call.send(event, [.string("boostRequired")])
                case .generic: call.send(event, [.string("failed")])
                }
            }, completed: {
                finished = true
                call.send(event, [.string("saved")])
            }))
        }

        func showBoostInfo(_ call: LoomCall) {
            guard let stats else { return }
            let window = (call.origin as? NSView)?.window as? Window ?? context.window
            let signal = context.account.postbox.loadedPeerWithId(peerId) |> take(1) |> deliverOnMainQueue
            boostRequest.set(signal.start(next: { [weak self] peer in
                guard let self else { return }
                AppActions.perform(.featureShowBoostInfo, self.context, (window, peer, stats, self.myStatus, .reactions, nil))
            }))
        }
    }
}

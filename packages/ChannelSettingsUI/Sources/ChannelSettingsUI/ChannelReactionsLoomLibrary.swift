import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramUtils
import InputView
import InputTextView
import InputDataUI
import LocalAnimations
import EntertainmentUI
import ChatUI
import InlineStickerLayer
import LoomCore
import LoomTelegram
import LoomUI

public enum ChannelReactionsLoomLibrary {
    public static func initialState(context: any AccountContextProtocol, allowed: PeerAllowedReactions?, available: AvailableReactions, maximum: Int32?, paid: Bool?) -> [String: Value] {
        initialState(allowed: allowed, available: available, maximum: maximum, limit: context.appConfiguration.getGeneralValue("reactions_uniq_max", orElse: 11), paid: paid)
    }

    static func initialState(allowed: PeerAllowedReactions?, available: AvailableReactions, maximum: Int32?, limit: Int32, paid: Bool?) -> [String: Value] {
        let draft = initialDraft(allowed: allowed, available: available, paid: paid)
        return [
            "enabled": .bool(allowed != .empty),
            "text": .string(draft.string),
            "entities": LoomRichText.records(chatTextAttributes(from: draft)),
            "builtinIds": .list(available.reactions.map { .string(String($0.activateAnimation.fileId.id)) }),
            "paidId": .string(String(LocalAnimatedSticker.premium_reaction_6.file.fileId.id)),
            "paidPickerId": available.reactions.first(where: { $0.value == .stars }).map { .string(String($0.activateAnimation.fileId.id)) } ?? .null,
            "supportsPaid": .bool(paid != nil),
            "maximum": maximum.map { .int(Int($0)) } ?? .null,
            "limit": .int(Int(max(1, limit))),
        ]
    }

    static func initialDraft(allowed: PeerAllowedReactions?, available: AvailableReactions, paid: Bool?) -> NSAttributedString {
        let draft = NSMutableAttributedString(string: "")
        if paid == true {
            draft.append(.makeAnimated(LocalAnimatedSticker.premium_reaction_6.file, text: "⭐"))
        }
        let reactions: [MessageReaction.Reaction]
        switch allowed {
        case .all?, .empty?:
            reactions = available.reactions.map(\.value)
        case let .limited(values)?:
            reactions = values
        case nil:
            reactions = []
        }
        for reaction in reactions {
            switch reaction {
            case .builtin:
                if let entry = available.reactions.first(where: { $0.value == reaction }) {
                    draft.append(.makeAnimated(entry.activateAnimation._parse(), text: reaction.string))
                }
            case let .custom(fileId):
                draft.append(.makeAnimated(fileId, text: clown))
            case .stars:
                break
            }
        }
        return draft
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, available: AvailableReactions) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.channelReactions])
        let session = Session(context: context, peerId: peerId, available: available)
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
            session.picker?.closePopover()
        }
        libraries.implementAction("channelReactions.toggle") { args, call in
            session.toggle(field: args[0].text, text: args[1].text, entities: args[2], id: args[3].text, emoji: args[4].text, prepend: args[5].isTruthy, call: call)
        }
        libraries.implementAction("channelReactions.openPackBot") { _, _ in
            AppActions.perform(.entertainmentOpenStickersBot, context, nil)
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
        let state = LoomRichText.state(text, .list(valid))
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
        return (.string(draft.string), LoomRichText.records(chatTextAttributes(from: draft)))
    }

    private final class Session {
        let context: any AccountContextProtocol
        let peerId: PeerId
        let builtins: [Int64: MessageReaction.Reaction]
        let paidId = LocalAnimatedSticker.premium_reaction_6.file.fileId.id
        let paidPickerId: Int64?
        let saveRequest = MetaDisposable()
        let boostRequest = MetaDisposable()
        var picker: ViewController?
        let pickerPanel = EmojiesPanel()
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
            picker?.closePopover()
            saveRequest.dispose()
            boostRequest.dispose()
        }

        private func selectedItems(_ selected: Value) -> [EmojiesSectionRowItem.SelectedItem] {
            (selected.asList ?? []).compactMap { value in
                guard let id = Int64(value.text) else { return nil }
                return .init(source: .custom(id == paidId ? paidPickerId ?? id : id), type: .normal)
            }
        }

        func pick(event: String, anchor: String, selected: Value, call: LoomCall) {
            guard let view = call.origin as? LoomView, let control = view.popoverAnchor(id: anchor) else { return }
            let picker: ViewController
            if let current = self.picker {
                picker = current
            } else {
                pickerPanel.setSelectedItems(selectedItems(selected))
                guard let created = EmojiesController(context, mode: .channelReactions, panel: pickerPanel) else { return }
                picker = created
                let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
                interactions.sendAnimatedEmoji = { [weak self] sticker, _, _, _, _ in
                    guard let self else { return }
                    let file = sticker.file._parse()
                    let id = file.fileId.id
                    let emoji = self.builtins[id]?.string ?? file.customEmojiText ?? file.stickerText ?? clown
                    self.pickedFiles[id] = file
                    self.picked?(id, emoji)
                }
                pickerPanel.update(with: interactions, chatInteraction: ChatInteraction(chatLocation: .peer(peerId), context: context))
                self.picker = picker
            }
            picked = { id, emoji in call.send(event, [.string(String(id)), .string(emoji)]) }
            updatePicker(selected)
            showPopover(for: control, with: picker, edge: .maxY, inset: NSMakePoint(-325, -200), static: true, closeOnMouseExit: false)
        }

        func toggle(field: String, text: String, entities: Value, id: String, emoji: String, prepend: Bool, call: LoomCall) {
            guard let fileId = Int64(id) else { return }
            guard let view = call.origin as? NSView, let control = LoomRichInputControl.find(in: view, id: field) else {
                let draft = ChannelReactionsLoomLibrary.edit(text: text, entities: entities, id: id, emoji: emoji, prepend: prepend)
                call.send("input", [.string(field), draft.text, draft.entities])
                return
            }
            if !control.removeCustomEmoji(fileId), !emoji.isEmpty {
                let file = fileId == paidId ? LocalAnimatedSticker.premium_reaction_6.file : pickedFiles[fileId]
                let item: NSAttributedString = file.map { .makeAnimated($0, text: emoji) } ?? .makeAnimated(fileId, text: emoji)
                control.insert(item, at: prepend ? 0 : nil)
            }
        }

        func updatePicker(_ selected: Value) {
            pickerPanel.setSelectedItems(selectedItems(selected))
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

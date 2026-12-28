import ChatCore; import ChatHistoryModel
import Foundation
import LoomCore
import LoomUI; import PlatformServices
import Postbox
import TelegramCore
import ChatModeTypes

extension ChatCompactChrome {
    struct Stamp {
        let edit: Edit?
        let paid: Paid?
        let isPinned: Bool
        let pinLead: CGFloat
        let lead: CGFloat
        private let effect: (value: AvailableMessageEffects.MessageEffect, frame: CGRect)?
        private let marks: [(name: String, mark: ChatLoomTextBubble.Check)]
        private let texts: [(name: String, text: ChatLoomTextBubble.Text)]

        init(channel: Channel? = nil, edit: Edit? = nil, paid: Paid? = nil, pin: LoomPixelImage? = nil, overlay: Bool = false, effect: AvailableMessageEffects.MessageEffect? = nil) {
            self.edit = edit
            self.paid = paid
            isPinned = pin != nil
            let images = [("pin", pin), ("viewsIcon", channel?.viewsIcon), ("paidIcon", paid?.icon)]
            let labels = [("lv", "views", channel?.views), ("lp", "signature", channel?.signature), ("le", "edit", edit?.label), ("$", "paid", paid?.count)]
            guard effect != nil || isPinned || labels.contains(where: { $0.2 != nil }) else {
                (marks, texts, pinLead, lead, self.effect) = ([], [], 0, 0, nil)
                return
            }
            var facts: LoomRecord = ["overlay": .bool(overlay), "effect": .bool(effect != nil), "height": .double(ChatCompactRowGeometry.rightHeight), "m": ChatHistoryMetrics.current.status]
            for (name, image) in images { facts[name] = ChatHistoryStatus.size(image?.backingSize) }
            for (_, name, label) in labels { facts[name] = ChatHistoryStatus.size(label?.layoutSize) }
            let plan = ChatHistoryStatus.plan("leadingParts", .record(facts)) ?? LoomRecord()
            marks = images.compactMap { name, image in image.flatMap { image in ChatHistoryStatus.rect(plan[name]).map { (name, .init(image: image, frame: $0)) } } }
            texts = labels.compactMap { id, name, label in label.flatMap { label in ChatHistoryStatus.rect(plan[name]).map { (id, .init(label, drawingSize: $0.size, origin: $0.origin)) } } }
            pinLead = plan["pinLead"]?.asFiniteDouble ?? 0
            lead = plan["lead"]?.asFiniteDouble ?? 0
            self.effect = effect.flatMap { effect in ChatHistoryStatus.rect(plan["effect"]).map { (effect, $0) } }
        }

        init(_ messages: [Message], entry: ChatHistoryEntry, channel: Channel?, interaction: ChatInteraction, look: ChatHistoryStatus.Look, pins: Bool = true, pays: Bool = true, overlay: Bool = false) {
            self.init(channel: channel, edit: ChatCompactChrome.edit(messages, interaction: interaction, look: look), paid: pays ? ChatCompactChrome.paid(messages.first?.paidStarsAttribute, count: messages.count, peerId: messages.first?.id.peerId, look: look) : nil,
                      pin: pins && messages.contains { $0.tags.contains(.pinned) } ? look.icon("pinIcon") : nil, overlay: overlay, effect: entry.additionalData.messageEffect)
        }

        private var families: ChatLoomBubbleFamilies {
            texts.reduce(marks.isEmpty && texts.isEmpty ? [] : .status) { $0.union(ChatLoomTextBubble.textFamilies($1.text.layout) ?? []) }
        }

        func appendEffect(to chrome: inout ChatLoomDrawnRowChrome, row: any ChatHistoryMessageRow, at stamp: CGRect) {
            effect.map { chrome.addEffectBadge($0.value, row: row, frame: $0.frame.offsetBy(dx: stamp.minX, dy: stamp.minY)) }
        }

        func append(to chrome: inout ChatLoomDrawnRowChrome, row: any ChatHistoryMessageRow, at stamp: CGRect) {
            appendEffect(to: &chrome, row: row, at: stamp)
            chrome.families.formUnion(families)
            chrome.marks += marks.map { .init(image: $0.mark.image, frame: $0.mark.frame.offsetBy(dx: stamp.minX, dy: stamp.minY)) }
            chrome.parts += texts.map { name, text in
                .init(suffix: name, text: .init(text.layout, drawingSize: text.drawingSize, origin: text.origin.offsetBy(dx: stamp.minX, dy: stamp.minY)))
            }
        }

        func append(to extras: inout ChatLoomTextBubble.Extras, families used: inout ChatLoomBubbleFamilies, at stamp: CGRect) {
            used.formUnion(families)
            extras.lead = .init(origin: stamp.origin, texts: texts, marks: marks)
        }
    }
}

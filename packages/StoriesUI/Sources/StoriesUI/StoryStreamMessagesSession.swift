import Cocoa
import CoreText
import TelegramCallsCore
import TGUIKit
import TelegramMedia
import SwiftSignalKit
import TelegramCore
import Postbox
import AvatarUI
import ChatUI
import LocalAnimations
import Localization
import ShortPeerRow
import StarsUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import EmojiReplacements
import Strings
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

final class StoryStreamSession {
    struct Update {
        let rows: [Value]
        let fixed: [Value]
        let hasFixed: Bool
        let reactions: [GroupCallMessagesContext.Message]
        let scrollsToBottom: Bool
        let isInitial: Bool
    }

    static let maximumBubbles = 60

    let registry = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    let images: StoryStreamImages
    var onBubblesChanged: (() -> Void)?

    private let context: any AccountContextProtocol
    private let factory: StoryStreamRowFactory
    private var rows: [String: StoryStreamRow] = [:]
    private var fixedRows: [String: StoryStreamFixedRow] = [:]
    private var previousMessages: [GroupCallMessagesContext.Message] = []
    private var previousEntryCount = 0
    private var flashes: [String: Double] = [:]
    private var ledger = StoryStreamInsertLedger()
    private struct Bubble {
        let imageName: String
        let expires: CFTimeInterval
        let value: Value
    }

    private var bubbles: [Bubble] = []
    private var bubbleIndex = 0
    private var pruneItem: DispatchWorkItem?

    init(context: any AccountContextProtocol, adminCoin: @escaping () -> Bool = { arc4random() % 2 == 0 }) {
        self.context = context
        images = StoryStreamImages(context: context)
        factory = StoryStreamRowFactory(context: context, registry: registry, images: images, adminCoin: adminCoin)
    }

    deinit {
        pruneItem?.cancel()
    }

    var bubbleValues: [Value] {
        bubbles.map(\.value)
    }

    func update(state: GroupCallMessagesContext.State, myPeerId: PeerId, minimumPrice: Int64?, topStarPeers: [PeerId?], now: Int32, animated: Bool) -> Update {
        let plan = StoryStreamPlan.make(messages: state.messages, pinned: state.pinnedMessages, now: now, minimumPrice: minimumPrice, topStarPeers: topStarPeers)
        let isInitial = previousEntryCount == 0
        let delays = isInitial ? StoryStreamPlan.initialInsertDelays(messageCount: plan.rows.count, hasSpacer: plan.hasSpacer) : []

        var nextRows: [String: StoryStreamRow] = [:]
        var values: [Value] = []
        for (index, planned) in plan.rows.enumerated() where nextRows[planned.id] == nil {
            let row: StoryStreamRow
            if let existing = rows[planned.id], existing.matches(planned) {
                row = existing
            } else {
                if let stale = rows.removeValue(forKey: planned.id) {
                    factory.release(stale)
                }
                row = factory.makeRow(planned)
            }
            let insert = ledger.entry(for: planned.id, animated: animated, delay: index < delays.count ? delays[index] : 0, now: CACurrentMediaTime())
            nextRows[planned.id] = row
            values.append(row.value(insert: insert, flash: flashes[planned.id] ?? 0))
        }
        if plan.hasSpacer {
            let spacer: [String: Value] = [
                "id": .string(StoryStreamPlan.spacerId),
                "kind": .string("spacer"),
                "h": .double(Double(StoryStreamPlan.spacerHeight)),
            ]
            values.append(.record(LoomRecord(spacer)))
        }
        for (id, row) in rows where nextRows[id] == nil {
            factory.release(row)
        }

        var nextFixed: [String: StoryStreamFixedRow] = [:]
        var fixedValues: [Value] = []
        for message in plan.fixed where nextFixed[StoryStreamPlan.fixedId(message)] == nil {
            let id = StoryStreamPlan.fixedId(message)
            let row: StoryStreamFixedRow
            if let existing = fixedRows[id], existing.matches(message) {
                row = existing
            } else {
                if let stale = fixedRows.removeValue(forKey: id) {
                    factory.release(stale)
                }
                guard let made = factory.makeFixed(message, now: now) else {
                    continue
                }
                row = made
            }
            let insert = ledger.entry(for: id, animated: animated, delay: 0, now: CACurrentMediaTime())
            nextFixed[id] = row
            fixedValues.append(row.record(insert: insert))
        }
        for (id, row) in fixedRows where nextFixed[id] == nil {
            factory.release(row)
        }

        var authors: [Peer] = []
        var seen = Set<PeerId>()
        for message in plan.rows.map({ $0.message }) + plan.fixed {
            if let peer = message.author?._asPeer(), seen.insert(peer.id).inserted {
                authors.append(peer)
            }
        }
        images.replace(peers: authors)

        let reactions = isInitial ? [] : StoryStreamPlan.reactions(previous: previousMessages, current: plan.rows)
        let scrollsToBottom = StoryStreamPlan.insertsOwnMessage(previous: previousMessages, current: plan.rows, authorId: myPeerId)

        rows = nextRows
        fixedRows = nextFixed
        flashes = flashes.filter { nextRows[$0.key] != nil }
        ledger.retain(Set(nextRows.keys).union(nextFixed.keys))
        previousMessages = plan.rows.map(\.message)
        previousEntryCount = plan.entryCount

        return Update(rows: values, fixed: fixedValues, hasFixed: !plan.fixed.isEmpty, reactions: reactions, scrollsToBottom: scrollsToBottom, isInitial: isInitial)
    }

    func target(id: String) -> (message: GroupCallMessagesContext.Message, text: NSAttributedString, full: Bool)? {
        if let row = rows[id] {
            return (row.message, row.copyText, true)
        }
        if let row = fixedRows[id] {
            return (row.message, NSAttributedString(), false)
        }
        return nil
    }

    func rowId(of message: GroupCallMessagesContext.Message) -> String? {
        rows.values.first(where: { $0.message.id == message.id })?.id
    }

    func flash(id: String) {
        guard rows[id] != nil else {
            return
        }
        flashes[id] = CACurrentMediaTime()
    }

    func spawn(reactions: [GroupCallMessagesContext.Message], height: CGFloat) {
        for message in reactions {
            _ = (storyStreamReactionChip(account: context.account, message: message) |> deliverOnMainQueue).startStandalone(next: { [weak self] image in
                guard let image else {
                    return
                }
                self?.insertBubble(image, height: height)
            })
        }
    }

    private func insertBubble(_ image: CGImage, height: CGFloat) {
        while bubbles.count >= Self.maximumBubbles {
            let dropped = bubbles.removeFirst()
            images.removeReactions([dropped.imageName])
        }
        var generator = SystemRandomNumberGenerator()
        let size = image.backingSize
        let flight = StoryStreamReactionFlight(chip: size, height: height, using: &generator)
        let name = images.putReaction(image)
        bubbleIndex += 1
        let id = "ssr.\(bubbleIndex)"
        let record: [String: Value] = [
            "id": .string(id),
            "n": .string(name),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "x": .double(Double(flight.originX)),
            "y": .double(Double(flight.originY)),
            "dx": Self.numbers(flight.dx),
            "dy": Self.numbers(flight.dy),
            "op": Self.numbers(flight.opacity),
            "sc": Self.numbers(flight.scale),
            "t": Self.numbers(flight.times),
            "dur": .double(flight.duration),
        ]
        bubbles.append(Bubble(imageName: name, expires: CACurrentMediaTime() + flight.duration + 0.25, value: .record(LoomRecord(record))))
        schedulePrune()
        onBubblesChanged?()
    }

    private static func numbers(_ values: [Double]) -> Value {
        let numbers: [Value] = values.map { Value.double($0) }
        return .list(numbers)
    }

    private func schedulePrune() {
        pruneItem?.cancel()
        pruneItem = nil
        guard let next = bubbles.map(\.expires).min() else {
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.pruneBubbles()
        }
        pruneItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, next - CACurrentMediaTime()), execute: item)
    }

    private func pruneBubbles() {
        pruneItem = nil
        let now = CACurrentMediaTime()
        let expired = bubbles.filter { $0.expires <= now }
        guard !expired.isEmpty else {
            schedulePrune()
            return
        }
        bubbles.removeAll { $0.expires <= now }
        images.removeReactions(expired.map(\.imageName))
        schedulePrune()
        onBubblesChanged?()
    }
}

func storyStreamReactionChip(account: Account, message: GroupCallMessagesContext.Message) -> Signal<CGImage?, NoError> {
    if let peer = message.author?._asPeer(), let stars = message.paidStars {
        return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(14 * System.backingScale, 14 * System.backingScale), font: .avatar(9), genCap: false, synchronousLoad: false) |> take(1) |> map { avatar -> CGImage? in
            guard let avatar = avatar.0 else {
                return nil
            }
            let textNode = TextNode.layoutText(.initialize(string: "\(stars)", color: .white, font: .avatar(10)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, 20), nil, false, .center)
            var size = textNode.0.size
            let icon = TelegramThemeHooks.shared.image(.starSmall).precomposed(.white, flipVertical: true, zoom: 0.9)
            size.width += 2 + (14 + icon.backingSize.width) + 4 + 2
            size.height = 16
            return generateImage(size, rotatedContext: { size, ctx in
                let rect = NSMakeRect(0, 0, size.width, size.height)
                ctx.clear(rect)
                ctx.round(size, size.height / 2)
                ctx.setFillColor(NSColor(0xFFAC04).cgColor)
                ctx.fill(rect)
                let avatarRect = rect.focusY(NSMakeSize(14, 14), x: 1)
                ctx.saveGState()
                ctx.translateBy(x: rect.width / 2.0, y: rect.height / 2.0)
                ctx.scaleBy(x: 1, y: -1.0)
                ctx.translateBy(x: -rect.width / 2.0, y: -rect.height / 2.0)
                ctx.draw(avatar, in: avatarRect)
                ctx.restoreGState()
                var iconRect = rect.focusY(icon.backingSize, x: avatarRect.maxX + 3)
                iconRect.origin.y -= 1
                ctx.draw(icon, in: iconRect)
                let textRect = rect.focusY(textNode.0.size, x: iconRect.maxX)
                textNode.1.draw(textRect, in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .clear)
            })
        }
    }
    return .single(nil)
}

final class StoryStreamPreview {
    let registry = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    let images: StoryStreamImages
    private let factory: StoryStreamRowFactory
    private let myPeer: EnginePeer
    private let text: String
    private let entities: [MessageTextEntity]
    private var cached: (stars: Int64, row: StoryStreamRow)?

    init(context: any AccountContextProtocol, myPeer: EnginePeer, text: String, entities: [MessageTextEntity]) {
        self.myPeer = myPeer
        self.text = text
        self.entities = entities
        images = StoryStreamImages(context: context)
        factory = StoryStreamRowFactory(context: context, registry: registry, images: images, adminCoin: { false })
        images.replace(peers: [myPeer._asPeer()])
    }

    func row(stars: Int64) -> StoryStreamRow {
        if let cached, cached.stars == stars {
            return cached.row
        }
        if let cached {
            factory.release(cached.row)
        }
        let message = GroupCallMessagesContext.Message(id: .init(space: .local, id: 0), stableId: 0, isIncoming: false, author: myPeer, isFromAdmin: false, text: text, entities: entities, date: 0, lifetime: 10, paidStars: stars)
        let row = factory.makeRow(StoryStreamPlan.Row(message: message, position: nil), preview: true)
        cached = (stars, row)
        return row
    }

    func record(stars: Int64) -> Value {
        row(stars: stars).value(insert: StoryStreamInsertLedger.Entry(animates: false, delay: 0, began: 0), flash: 0)
    }
}

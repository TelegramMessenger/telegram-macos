import Foundation
import HostedRows
import LoomCore
import FoundationUtils
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme

extension ChatLoomHistoryList {
    final class ResourceState {
        fileprivate var sendFlight: SendFlight?
        fileprivate var publishedFlights: Set<String> = []
        fileprivate let refusals = ChatLoomRefusedRows()
        fileprivate var scheduledRefusalRepublish = false
        fileprivate var scheduledCompactHeights = false
    }

    struct SendFlight {
        let id: String
        let media: MediaId?
        let known: Set<AnyHashable>
    }
    static func isUnsupportedWarning(_ item: HostedRowItem?) -> Bool {
        item is ChatCompactUnsupportedItem
    }

    static func isCompactMessageRow(_ item: HostedRowItem?) -> Bool {
        item is ChatCompactTextItem || item is ChatCompactCardItem || item is ChatCompactAttachmentItem
            || item is ChatCompactMediaHostedRow || item is ChatCompactStickerLocationRow || item is ChatCompactServiceCardItem
            || item is ChatCompactUnsupportedItem
    }

    static func refusalFallback(for item: HostedRowItem, size: NSSize) -> HostedRowItem? {
        guard let row = item as? ChatHistoryMessageRow else { return nil }
        return ChatHistoryContentFallbackItem.make(size, entry: row.entry, interaction: row.chatInteraction, presentation: row.presentation,
                                                   channelCommentButton: row.historyChannelCommentButton, lastResort: true)
    }

    private func refusalContext(_ width: DrawnWidth?) -> (width: CGFloat, palette: Int) {
        (width?.points ?? pendingDrawnPublication?.width.points ?? drawnWidth?.points ?? root.bounds.width, root.theme.identity)
    }

    func withRefusalFallbacks(_ list: [HostedRowItem], width drawn: DrawnWidth?) -> [HostedRowItem] {
        let context = refusalContext(drawn)
        return resources.refusals.resolve(list, width: context.width, palette: context.palette, isCompact: Self.isCompactMessageRow,
                                fallback: { Self.refusalFallback(for: $0, size: NSSize(width: context.width, height: 0)) })
    }

    private func refused(_ item: HostedRowItem) -> ChatLoomDrawnRows.Candidate {
        let context = refusalContext(nil)
        guard context.width.isFinite, context.width > 0, item.oldWidth == context.width, drawnWidth?.isSettled != false else { return .hosted }
        if resources.refusals.record(item, width: context.width, palette: context.palette), !resources.scheduledRefusalRepublish {
            resources.scheduledRefusalRepublish = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.resources.scheduledRefusalRepublish = false
                self.set(newestFirst: self.lastList, animated: false)
            }
        }
        return .hosted
    }

    func drawnCandidate(for key: Int, item: HostedRowItem?) -> ChatLoomDrawnRows.Candidate {
        if let item = item as? ChatLoomHistoryUserInfoItem, let width = drawnWidth {
            return .service(ChatLoomDrawnService.userInfo(item, width: width.points, height: Self.height(item)))
        }
        if let item = item as? ChatLoomHistoryHeaderItem, let width = drawnWidth {
            return .service(ChatLoomDrawnService.header(item, width: width.points))
        }
        if let item = item as? ChatLoomUnreadRowItem, let width = drawnWidth {
            return ChatLoomDrawnService.unread(item, width: width.points, height: Self.height(item)).map { .service($0) } ?? .hosted
        }
        if let item = item as? ChatLoomHistorySeparatorItem, let owner = drawnRows, let width = drawnWidth {
            let hidden = owner.floatingServices.contains(ObjectIdentifier(item))
            if let date = item as? ChatLoomHistoryDateItem {
                let counter = owner.actionsState.dates.preparedCount(for: key, item: date, width: width.points)
                return ChatLoomDrawnService.date(date, width: width.points, height: Self.height(date), hidden: hidden, counter: counter).map { .service($0) } ?? .hosted
            }
            if let topic = item as? ChatLoomHistoryTopicItem {
                return .service(ChatLoomDrawnService.topic(topic, width: width.points, height: Self.height(topic), hidden: hidden))
            }
        }
        if let warning = item as? ChatCompactUnsupportedItem {
            let width = drawnWidth?.points ?? root.bounds.width
            if warning.oldWidth != width { measureCompact(warning, width: width) }
            let scale = root.window?.backingScaleFactor ?? warning.presentation.scaleFactor
            return scale == System.backingScale ? .unsupportedWarning(warning) : .hosted
        }
        if let fallback = item as? ChatHistoryContentFallbackItem, drawnRows?.families.contains(.service) == true {
            let width = drawnWidth?.points ?? root.bounds.width
            if fallback.oldWidth != width { measureCompact(fallback, width: width) }
            return .service(fallback.drawn())
        }
        if let item, Self.isCompactMessageRow(item) {
            return compactCandidate(for: key, item: item)
        }
        let reference = drawnReference(for: item)
        let eligible = drawnCandidateKeys?.contains(key) != false
        if let service = ChatLoomDrawnService.candidate(item, owner: drawnRows, width: drawnWidth, theme: reference, palette: drawnPalette, eligible: eligible) { return service }
        if let card = ChatLoomDrawnCard.candidate(item, key: key, list: self, owner: drawnRows, width: drawnWidth, theme: reference, palette: drawnPalette, eligible: eligible) { return card }
        return .hosted
    }

    private func compactCandidate(for key: Int, item: HostedRowItem) -> ChatLoomDrawnRows.Candidate {
        guard let owner = drawnRows else { return .hosted }
        let width = drawnWidth?.points ?? root.bounds.width
        if item.oldWidth != width { measureCompact(item, width: width) }
        switch item {
        case let text as ChatCompactTextItem:
            let layoutStarted = ChatHistoryTrace.enabled ? ProcessInfo.processInfo.systemUptime : 0
            let prepared = text.textRowLayout(width: width, textOffset: owner.textOffset)
            if ChatHistoryTrace.enabled {
                ChatHistoryTrace.log("textRowLayout \(text.message.map { "\($0.id.peerId.toInt64()):\($0.id.id)" } ?? "-") chars \(text.shownText.length) \(String(format: "%.2f", (ProcessInfo.processInfo.systemUptime - layoutStarted) * 1000)) ms")
            }
            guard let layout = prepared else { return text.typingDraft || text.isThinking || text.isRevealAnimationActive ? .hosted : refused(item) }
            if layout.hidesBody, text.thinkingStatus != nil {
                ChatCompactThinkingLine.observe(text, key: key, owner: owner, list: self)
            }
            return .bubble(layout)
        case let card as ChatCompactCardItem:
            return card.drawnBubble(width: width, textOffset: owner.textOffset,
                                    backingScale: root.window?.backingScaleFactor ?? card.presentation.scaleFactor).map { .bubble($0) } ?? refused(item)
        case let audio as ChatDrawnAudioRow:
            return audio.audioRow(width: width, live: ChatLoomDrawnAudioLive.live(for: owner)).map { .audio($0) } ?? refused(item)
        case let sticker as ChatCompactStickerItem:
            return .sticker(sticker.drawnSticker(textOffset: owner.textOffset))
        case let service as ChatCompactServiceCardItem:
            return service.drawnCard(width: width).map { .card($0) } ?? refused(item)
        case let location as ChatCompactLocationItem:
            return ChatLoomVisualBubble.makeLocation(location, key: key, store: owner.visual).map { .visual($0) } ?? refused(item)
        case let media as ChatCompactMediaItem:
            return ChatLoomVisualBubble.makeCompact(media, key: key, store: owner.visual, textOffset: owner.textOffset).map { .visual($0) } ?? refused(item)
        default:
            return .hosted
        }
    }

    private func measureCompact(_ item: HostedRowItem, width: CGFloat) {
        let height = Self.height(item)
        _ = item.makeSize(width, oldWidth: item.oldWidth)
        guard Self.height(item) != height, !resources.scheduledCompactHeights else { return }
        resources.scheduledCompactHeights = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.resources.scheduledCompactHeights = false
            if self.republishMeasured?() == true {
                return
            }
            self.set(newestFirst: self.lastList, animated: false)
        }
    }

    func reload(_ item: HostedRowItem) {
        guard let key = keys[item.stableId] else { return }
        controls.object(forKey: NSNumber(value: key))?.refresh()
        if drawnRows != nil { republish(forced: [key]) }
    }

    func reload(items: [HostedRowItem]) {
        guard drawnRows != nil else {
            for item in items {
                reload(item)
            }
            return
        }
        var forced = Set<Int>()
        let hasControls = controls.count != 0
        for item in items {
            guard let key = keys[item.stableId] else { continue }
            if hasControls {
                controls.object(forKey: NSNumber(value: key))?.refresh()
            }
            forced.insert(key)
        }
        if !forced.isEmpty {
            republish(forced: forced)
        }
    }

    func refreshRowView(for item: HostedRowItem) {
        if rowView(for: item) == nil, !publishingDrawnRows { loomView?.updateNow() }
    }

    func flightWillLaunch(_ id: String, media: MediaId? = nil) {
        resources.sendFlight = SendFlight(id: id, media: media, known: Set(lastList.map(\.stableId)))
    }

    func publishSendFlights(_ list: [HostedRowItem]) {
        let window = root.window
        if let current = resources.sendFlight, !LoomFlights.isPending(current.id, in: window) {
            resources.sendFlight = nil
        }
        var entries: [String: Value] = [:]
        if let flight = resources.sendFlight, let width = drawnWidth?.points {
            for item in list.prefix(16) where !flight.known.contains(item.stableId) {
                guard let key = keys[item.stableId], let row = item as? ChatHistoryMessageRow else { continue }
                let entry = flight.id == ChatSendFlightIds.text ? textFlightEntry(item, key: key) : mediaFlightEntry(row, key: key, width: width, media: flight.media)
                if let entry { entries["\(key)"] = entry }
            }
        }
        guard !(entries.isEmpty && resources.publishedFlights.isEmpty) else { return }
        resources.publishedFlights = Set(entries.keys)
        root.runtime.set("fly", .record(LoomRecord(entries)))
    }

    private static func flightRect(_ rect: CGRect) -> Value {
        .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }

    private func textFlightEntry(_ item: HostedRowItem, key: Int) -> Value? {
        guard let text = item as? ChatCompactTextItem, let message = text.message, !message.flags.contains(.Incoming),
              !text.isList, text.sendFlightCarriesEverything, let layout = compactTextFlightLayout(text), !layout.hidesBody,
              let first = layout.body.hosted?.host.origins.first, !layout.backdrop.frame.isEmpty else { return nil }
        let body = layout.body
        return .record(["id": .string(ChatSendFlightIds.text), "dx": .double(drawnOffset(key)),
            "bubble": Self.flightRect(layout.backdrop.frame), "origin": .list([.double(body.origin.x), .double(body.origin.y)]),
            "first": .list([.double(first.x), .double(first.y)])])
    }

    private func mediaFlightEntry(_ row: ChatHistoryMessageRow, key: Int, width: CGFloat, media: MediaId?) -> Value? {
        let matches = row.messages.contains { message in
            guard !message.flags.contains(.Incoming), !message.containsSecretMedia,
                  !message.attributes.contains(where: { $0 is MediaSpoilerMessageAttribute }) else { return false }
            if let media { return message.media.contains { $0.id == media } }
            return message.flags.contains(.Unsent) && message.media.contains {
                $0 is TelegramMediaFile || $0 is TelegramMediaImage || $0 is TelegramMediaPaidContent
            }
        }
        guard matches else { return nil }
        return .record(["id": .string(ChatSendFlightIds.media), "dx": .double(drawnOffset(key)),
            "visual": (row as? ChatCompactMediaItem).map { Self.flightRect($0.geometry.media) } ?? .null,
            "hasBubble": .bool(row.hasBubble), "bubble": Self.flightRect(row.drawnBubbleFrame(rowWidth: width)),
            "sticker": (row as? ChatCompactStickerItem).map { Self.flightRect($0.chromeContent) } ?? .null,
            "attachment": (row as? ChatCompactAttachmentItem).map { Self.flightRect($0.contentFrame) } ?? .null])
    }

    func compactTextFlightLayout(_ item: ChatCompactTextItem) -> ChatLoomTextBubble? {
        guard let width = drawnWidth, width.isSettled, let owner = drawnRows else { return nil }
        return item.textRowLayout(width: width.points, textOffset: owner.textOffset)
    }
}

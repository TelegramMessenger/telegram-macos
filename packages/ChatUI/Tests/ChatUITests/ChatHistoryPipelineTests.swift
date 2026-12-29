import Foundation
import ChatHistoryModel
import ChatModeTypes
import HostedRows
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testMakeHistoryEntriesRoutingScrollStatesAndOpeningPolicies() throws {
        try cardContext { _, peer, interaction in
            let imageRep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: 101), progressiveSizes: [], immediateThumbnailData: nil)
            let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 101), representations: [imageRep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            func file(_ id: Int64, _ mime: String, _ size: Int64, preview: [TelegramMediaImageRepresentation] = [], _ attrs: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
                makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), resource: LocalFileMediaResource(fileId: id), previewRepresentations: preview, mimeType: mime, size: size, attributes: attrs)
            }
            func msgEntry(_ id: Int32, text: String = "", media: [EngineRawMedia] = [], groupInfo: EngineMessage.GroupInfo? = nil, timestamp: Int32 = 1_800_000_000, version: UInt32 = 0, data: ChatHistoryEntryData = .init()) -> ChatHistoryEntry {
                let m = makeChatTestMessage(stableId: UInt32(id), stableVersion: version, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), groupingKey: groupInfo.map { Int64($0.stableId) }, groupInfo: groupInfo, timestamp: timestamp, flags: [.Incoming], author: peer, text: text, media: media, peers: EngineSimpleDictionary([peer.id: peer]))
                return .MessageEntry(m, m.index, true, .bubble, groupInfo == nil ? .Full(rank: nil, rankType: .none, header: .normal) : .Short(rank: nil, rankType: .none, header: .short), nil, data)
            }

            let gi = EngineMessage.GroupInfo(stableId: 500)
            let baseIndex = EngineMessage.Index(id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 100), timestamp: 1_700_000_100)
            let nextIndex = EngineMessage.Index(id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 101), timestamp: 1_700_000_101)
            let routingCases: [(String, ChatHistoryEntry, HostedRowItem.Type)] = [
                ("plainText", msgEntry(1, text: "Hello world"), ChatCompactTextItem.self),
                ("emptyFallback", msgEntry(2), ChatCompactUnsupportedItem.self),
                ("image", msgEntry(3, media: [image]), ChatCompactMediaItem.self),
                ("video", msgEntry(4, media: [file(102, "video/mp4", 8192, preview: [imageRep], [.Video(duration: 12, size: PixelDimensions(width: 640, height: 480), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])]), ChatCompactMediaItem.self),
                ("audio", msgEntry(5, media: [file(103, "audio/mpeg", 4096, [.Audio(isVoice: false, duration: 90, title: "Song", performer: "Artist", waveform: nil), .FileName(fileName: "song.mp3")])]), ChatCompactMediaAudioItem.self),
                ("sticker", msgEntry(6, media: [file(104, "image/webp", 2048, [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])]), ChatCompactStickerItem.self),
                ("document", msgEntry(7, media: [file(105, "application/pdf", 16384, [.FileName(fileName: "report.pdf")])]), ChatCompactAttachmentItem.self),
                ("webpage", msgEntry(8, text: "https://example.com", media: [TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 106), content: .Pending(0, "https://example.com"))]), ChatCompactTextItem.self),
                ("phoneCall", msgEntry(9, media: [TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: .missed, duration: nil, isVideo: false))]), ChatCompactCardItem.self),
                ("groupCreated", msgEntry(10, media: [TelegramMediaAction(action: .groupCreated(title: "Team"))]), ChatLoomHistoryServiceItem.self),
                ("location", msgEntry(11, media: [TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)]), ChatCompactLocationItem.self),
                ("dice", msgEntry(12, media: [TelegramMediaDice(emoji: "🎲", value: 4, gameOutcome: nil)]), ChatCompactStickerItem.self),
                ("paidContent", msgEntry(13, media: [TelegramMediaPaidContent(amount: 25, extendedMedia: [.preview(dimensions: PixelDimensions(width: 640, height: 480), immediateThumbnailData: nil, videoDuration: nil)])]), ChatCompactMediaItem.self),
                ("expired", msgEntry(14, media: [TelegramMediaExpiredContent(data: .image)]), ChatLoomHistoryServiceItem.self),
                ("groupedPhotos", .groupedPhotos([msgEntry(20, media: [image], groupInfo: gi), msgEntry(21, media: [image], groupInfo: gi)], groupInfo: gi), ChatCompactMediaItem.self),
                ("dateSeparator", .DateEntry(baseIndex, .bubble, theme, .init()), ChatLoomHistoryDateItem.self),
                ("unread", .UnreadEntry(nextIndex, .bubble, theme, .init()), ChatLoomUnreadRowItem.self),
                ("emptySpacer", .empty(baseIndex, theme), ChatLoomHistorySpacerItem.self),
                ("topThreadInset", .topThreadInset(24, baseIndex, .bubble), ChatLoomHistorySpacerItem.self),
                ("bottomSpacer", .bottom(theme), ChatLoomHistorySpacerItem.self)
            ]
            for (name, entry, expectedClass) in routingCases {
                let rows = prepareRows([entry], interaction: interaction)
                XCTAssertEqual(rows.count, 1, name)
                XCTAssertTrue(type(of: try XCTUnwrap(rows.first, name)) === expectedClass, name)
            }

            let oneEntry = msgEntry(1, text: "Hello")
            let history = makeHistoryView([oneEntry], interaction: interaction)
            let fromHistory = makeHistoryView([oneEntry], interaction: interaction)
            let scrollCases: [(ChatHistoryView?, ChatHistoryViewUpdateType, TableSavingSide?, TableScrollState)] = [
                (nil, .Initial(fadeIn: false), nil, .saveVisible(.upper, true)),
                (nil, .Initial(fadeIn: false), .lower, .saveVisible(.lower, true)),
                (nil, .Initial(fadeIn: true), nil, .saveVisible(.upper, false)),
                (fromHistory, .Generic(type: .Generic), nil, .none(liveUpdate: true)),
                (fromHistory, .Generic(type: .FillHole), nil, .saveVisible(.upper, false)),
                (fromHistory, .Generic(type: .UpdateVisible), nil, .saveVisible(.upper, false))
            ]
            for (fromView, reason, side, expected) in scrollCases {
                XCTAssertEqual(try XCTUnwrap(collectTransitions(from: fromView, to: history, interaction: interaction, scrollPosition: nil, reason: reason, side: side).first).0.state, expected)
            }

            let rowHeights: [CGFloat] = [52, 50, 40, 30, 1, 20]
            var events: [String] = [], measured: [Int] = []
            let centered = chatInitialCenteredRows(count: rowHeights.count, anchor: 2, viewportHeight: 100, hasInnerId: false, focusesWholeRow: true, relativeOffset: 0, makeItem: { (i: Int) -> Int in events.append("make \(i)"); return i }, height: { events.append("measure \($0)"); return rowHeights[$0] })
            XCTAssertEqual(centered.range, 1 ..< 5); XCTAssertEqual(centered.items, [1, 2, 3, 4])
            XCTAssertEqual(events, ["make 2", "measure 2", "make 3", "measure 3", "make 1", "measure 1", "make 4", "measure 4"])
            XCTAssertEqual(chatUnreadOpeningAnchorIndex(divider: 3, previous: 4, available: 70) { measured.append($0); return rowHeights[$0] }, 3)
            XCTAssertEqual(measured, [3, 2])

            var entries: [ChatHistoryEntry] = []
            for id: Int32 in 1...30 {
                entries.append(msgEntry(id, text: "Line \(id)", timestamp: 1_800_000_000 + id))
                if id == 15 { entries.append(.UnreadEntry(EngineMessage.Index(id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 15), timestamp: 1_800_000_015), .bubble, theme, .init())) }
            }
            let fullView = makeHistoryView(entries, interaction: interaction)
            let unread = collectTransitions(from: nil, to: fullView, interaction: interaction, scrollPosition: .unread(index: entries[15].index), reason: .Initial(fadeIn: false))
            guard unread.count == 2, case .initial(_, nil)? = unread[0].1, case .remainder? = unread[1].1 else { return XCTFail() }
            XCTAssertEqual(unread[0].0.state, .saveVisible(.upper, false)); XCTAssertEqual(unread[0].0.inserted.count + unread[1].0.inserted.count, entries.count)

            let target = entries[10]
            let restored = collectTransitions(from: nil, to: fullView, interaction: interaction, scrollPosition: .positionRestoration(index: target.index, relativeOffset: 42), reason: .Initial(fadeIn: false))
            guard restored.count == 2, case let .initial(id, offset)? = restored[0].1, id == AnyHashable(target.stableId), offset == 42 else { return XCTFail() }
            XCTAssertEqual(restored[0].0.inserted.count + restored[1].0.inserted.count, entries.count)

            let bottomBatch = ChatHistoryRowBuilder(from: nil, to: fullView, change: .init(type: .Initial(fadeIn: false)), opens: true, size: CGSize(width: 460, height: 500), interaction: interaction).build()
            guard bottomBatch.opening == nil, let bottomNext = bottomBatch.next, bottomBatch.transition.inserted.count < entries.count else { return XCTFail() }
            guard let bottomRem = bottomNext(), case .remainder? = bottomRem.opening, bottomRem.next == nil else { return XCTFail() }
            XCTAssertEqual(bottomBatch.transition.inserted.count + bottomRem.transition.inserted.count, entries.count)
            var cancelled = false
            let cancelBatch = ChatHistoryRowBuilder(from: nil, to: fullView, change: .init(type: .Initial(fadeIn: false)), opens: true, size: CGSize(width: 460, height: 500), interaction: interaction, isCancelled: { cancelled }).build()
            cancelled = true
            XCTAssertNil(cancelBatch.next?())

            for pos in [TableScrollState.top(id: target.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0), .center(id: target.stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0)] {
                let res = collectTransitions(from: nil, to: fullView, interaction: interaction, scrollPosition: .scroll(pos), reason: .Initial(fadeIn: false))
                guard res.count == 2, case .remainder? = res[1].1 else { return XCTFail() }
                XCTAssertEqual(res[0].0.inserted.count + res[1].0.inserted.count, entries.count)
            }
            let shortEntries = Array(entries.prefix(3)) + [.bottom(theme)]
            let shortTop = collectTransitions(from: nil, to: makeHistoryView(shortEntries, interaction: interaction), interaction: interaction, scrollPosition: .scroll(.top(id: shortEntries[1].stableId, innerId: nil, animated: false, focus: .init(focus: false), inset: 0)), reason: .Initial(fadeIn: false))
            XCTAssertEqual(shortTop.count, 1)
            XCTAssertEqual(shortTop[0].0.inserted.count, shortEntries.count)

            func build(_ count: Int, summarize: Int? = nil, suffix: String = "", version: UInt32 = 0) -> [ChatHistoryEntry] {
                (1...count).map { i in msgEntry(Int32(i), text: "Msg \(i)\(suffix)", timestamp: 1_800_000_000 + Int32(i), version: version, data: summarize == i ? .init(nil, .init(summarize: .complete(toLang: "en"))) : .init()) }
            }
            let base = build(25), fromBase = makeHistoryView(base, interaction: interaction)
            let summarized = build(25, summarize: 12)
            let sumTrans = collectTransitions(from: fromBase, to: makeHistoryView(summarized, interaction: interaction), interaction: interaction, scrollPosition: nil, reason: .Generic(type: .Generic))
            XCTAssertEqual(sumTrans.count, 1)
            XCTAssertEqual(sumTrans[0].0.state, .saveVisible(.aroundIndex(summarized[11].stableId), true))
            let split = collectTransitions(from: fromBase, to: makeHistoryView(build(25, suffix: " edited", version: 1), interaction: interaction), interaction: interaction, scrollPosition: nil, reason: .Generic(type: .Generic), visibleRows: NSRange(location: 0, length: 4))
            XCTAssertEqual(split.map(\.0.updated.count), [12, 13])
            XCTAssertEqual(collectTransitions(from: fromBase, to: makeHistoryView(base + [.bottom(theme)], interaction: interaction), interaction: interaction, scrollPosition: nil, reason: .Generic(type: .Generic)).first?.0.state, .saveVisible(.lower, false))
            XCTAssertEqual(collectTransitions(from: fromBase, to: makeHistoryView(base + [.topThreadInset(20, base[0].index, .bubble)], interaction: interaction), interaction: interaction, scrollPosition: nil, reason: .Generic(type: .Generic)).first?.0.state, .none(liveUpdate: true))
        }
    }

    func testOpeningLoaderYieldsBeforeRemainderAndCancelsOnClose() throws {
        final class DeferredHost: ChatHistoryHost {
            var historyPlace = ChatHistoryMachine.Place()
            var visibleHistoryRows = NSRange(location: 0, length: 0)
            var steps: [ChatHistoryStep] = []
            var pending: (() -> Void)?
            var cancelled = 0
            func applyHistory(_ step: ChatHistoryStep) { steps.append(step) }
            func performHistory(_ effect: ChatHistoryMachine.Effect) {}
            func afterHistoryFrame(_ work: @escaping () -> Void) -> () -> Void {
                pending = work
                return { [weak self] in
                    self?.pending = nil
                    self?.cancelled += 1
                }
            }
        }
        try cardContext { context, peer, interaction in
            let messages = (1 ... 30 as ClosedRange<Int32>).map { id in
                let msg = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id, flags: [.Incoming], author: peer, text: "Line \(id)", peers: SimpleDictionary([peer.id: peer]))
                return MessageHistoryEntry(message: msg, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
            }
            let view = MessageHistoryView(tag: nil, namespaces: .all, entries: messages, holeEarlier: false, holeLater: false, isLoading: false)
            func makeLoader(_ host: DeferredHost) -> ChatHistoryLoader {
                let loader = ChatHistoryLoader(context: context, interaction: interaction, holder: Atomic(value: nil), queue: Queue(name: "test.opening.yield"), size: Atomic(value: CGSize(width: 460, height: 400)), plainLayout: false, openingView: nil, answers: { _ in .never() }, host: host)
                let input = ChatHistoryLocationInput(content: .Initial(count: 30, scrollPosition: nil), chatLocation: .peer(peer.id), tag: nil, id: 1)
                loader.send(.show(input.content, input.chatLocation, tag: nil))
                loader.send(.answered(ChatHistoryAnswer(input: input, serial: 1, change: .init(type: .Initial(fadeIn: false)), window: ChatHistoryWindow(view, readIndex: nil), view: view), .init()))
                var state = ChatControllerState()
                state.followsEverySource = true
                loader.show(state)
                return loader
            }
            func wait(_ done: () -> Bool) -> Bool {
                let limit = Date(timeIntervalSinceNow: 5)
                while !done(), Date() < limit { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005)) }
                return done()
            }
            let host = DeferredHost(), loader = makeLoader(host)
            XCTAssertTrue(wait { host.steps.count == 1 && host.pending != nil })
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            XCTAssertTrue(host.steps.count == 1 && host.steps[0].transition.inserted.count < 30)
            host.pending?()
            XCTAssertTrue(wait { host.steps.count == 2 })
            guard case .remainder? = host.steps[1].opening, host.steps[1].isLast else { return XCTFail() }
            let total = host.steps[1].view.filteredEntries.count
            XCTAssertTrue(total >= 30 && host.steps[0].transition.inserted.count < total)
            XCTAssertEqual(host.steps[0].transition.inserted.count + host.steps[1].transition.inserted.count, total)
            loader.close()

            let abortedHost = DeferredHost(), aborted = makeLoader(abortedHost)
            XCTAssertTrue(wait { abortedHost.steps.count == 1 && abortedHost.pending != nil })
            aborted.close()
            XCTAssertTrue(abortedHost.cancelled == 1 && abortedHost.pending == nil)
            _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            XCTAssertEqual(abortedHost.steps.count, 1)

            func makeView(_ range: ClosedRange<Int32>, tag: HistoryViewInputTag? = nil) -> MessageHistoryView {
                let entries = range.map { id in
                    let msg = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_800_000_000 + id, flags: [.Incoming], author: peer, text: "Item \(id)", peers: SimpleDictionary([peer.id: peer]))
                    return MessageHistoryEntry(message: msg, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
                }
                return MessageHistoryView(tag: tag, namespaces: .all, entries: entries, holeEarlier: false, holeLater: false, isLoading: false)
            }
            for switchToTag in [false, true] {
                let switchHost = DeferredHost(), switcher = makeLoader(switchHost)
                XCTAssertTrue(wait { switchHost.steps.count == 1 && switchHost.pending != nil })
                let shownIds = switchHost.steps[0].transition.inserted.map(\.1.stableId)
                let staleWork = switchHost.pending
                let thread = ChatReplyThreadMessage(peerId: peer.id, threadId: 99, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
                let nextView = makeView(101 ... 108, tag: switchToTag ? .tag(.photoOrVideo) : nil)
                switcher.send(.show(.Initial(count: 30, scrollPosition: nil), switchToTag ? .peer(peer.id) : .thread(thread), tag: switchToTag ? .tag(.photoOrVideo) : nil))
                XCTAssertEqual(switchHost.cancelled, 1)
                staleWork?()
                let nextInput = try XCTUnwrap(switcher.machine.request)
                switcher.send(.answered(ChatHistoryAnswer(input: nextInput, serial: 1, change: .init(type: .Initial(fadeIn: false)), window: ChatHistoryWindow(nextView, readIndex: nil), view: nextView), .init()))
                XCTAssertTrue(wait { switchHost.steps.count == 2 })
                var rows = shownIds
                let step = switchHost.steps[1]
                for index in step.transition.deleted.sorted(by: >) { rows.remove(at: index) }
                for (index, item) in step.transition.inserted { rows.insert(item.stableId, at: index) }
                for (index, item) in step.transition.updated { rows[index] = item.stableId }
                XCTAssertEqual(rows, step.view.filteredEntries.reversed().map(\.stableId))
                XCTAssertEqual(step.transition.deleted.count, Set(shownIds).subtracting(step.view.filteredEntries.map(\.stableId)).count)
                XCTAssertGreaterThan(step.transition.deleted.count, 0)
                switcher.close()
            }
        }
    }

    func testTheRowsOfAnOpenChatFollowTheTimeZone() throws {
        try cardContext { _, peer, interaction in
            let previous = NSTimeZone.default
            defer { NSTimeZone.default = previous }
            let entry = bubbleTestEntry(cardMessage(id: 1, chat: peer, media: []).withUpdatedText("Hello"))
            func view(_ zone: String) throws -> ChatHistoryView {
                NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
                return makeHistoryView([entry], interaction: interaction)
            }
            func rows(from: ChatHistoryView, to: ChatHistoryView) -> [String?] {
                collectTransitions(from: from, to: to, interaction: interaction, scrollPosition: nil, reason: .Generic(type: .Generic))
                    .flatMap(\.0.updated).map { ($0.1 as? ChatCompactTextItem)?.dateText?.string }
            }
            let dubai = try view("Asia/Dubai")
            XCTAssertEqual(rows(from: dubai, to: try view("Asia/Dubai")), [])
            let tokyo = try view("Asia/Tokyo"), date = Date(timeIntervalSince1970: TimeInterval(entry.index.timestamp))
            XCTAssertEqual(rows(from: dubai, to: tokyo), [DateSelectorUtil.shortFormatTime(date)])
        }
    }

    private func makeHistoryView(_ entries: [ChatHistoryEntry], interaction: ChatInteraction) -> ChatHistoryView {
        ChatHistoryView(originalView: nil, filteredEntries: entries.map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appAppearance), tag: nil, commentDiscussionGroupId: nil) }, theme: theme, locationInput: .init(content: .Initial(count: entries.count, scrollPosition: nil), chatLocation: interaction.chatLocation, tag: nil, id: 0))
    }

    private func collectTransitions(from fromView: ChatHistoryView?, to toView: ChatHistoryView, interaction: ChatInteraction, scrollPosition: ChatHistoryViewScrollPosition?, reason: ChatHistoryViewUpdateType, side: TableSavingSide? = nil, visibleRows: NSRange? = nil) -> [(ChatHistoryTransition, ChatHistoryOpeningPosition?)] {
        var emissions: [(ChatHistoryTransition, ChatHistoryOpeningPosition?)] = []
        ChatHistoryRowBuilder(from: fromView, to: toView, change: .init(type: reason, scroll: scrollPosition, side: side), opens: fromView == nil, visible: visibleRows, size: CGSize(width: 460, height: 500), interaction: interaction)
            .build { transition, opening, _ in emissions.append((transition, opening)) }
        return emissions
    }
}

import AppKit
import ChatHistoryModel
import HostedRows
import InputDataUI
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

private final class TranscriptionTestContext: MediaModeTestContext { override var isPremium: Bool { true } }

extension ChatHistoryMediaModeTests {
    func testVoiceAndRoundVideoTranscriptionMovesFollowingRowsAndPreservesOffscreenAnchor() throws {
        applyMacEnglishStrings()
        let account = try sharedCardAccount()
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
        let cases: [(ChatItemRenderType, Bool, Bool)] = [(.list, false, false), (.bubble, false, true), (.list, true, false), (.bubble, true, false)]
        for (render, round, forwarded) in cases {
            let context = TranscriptionTestContext(account: account.account, accountManager: account.accountManager)
            let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
            let page = ChatController.makePage(context: context, chatLocation: .peer(peer.id))
            let controller = try XCTUnwrap(ChatController<TranscriptionTestContext>.binding(page))
            defer { withExtendedLifetime(page) {} }
            controller.installMessageActionsActions()
            let interaction = controller.chatInteraction, size = CGSize(width: 460, height: 480)
            let window = Window(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; context.playbackWindow = window; defer { window.close() }
            let model = ChatLoomHistoryModel(frame: NSRect(origin: .zero, size: size))
            let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
            window.contentView?.addSubview(model.container); defer { withExtendedLifetime(host) {} }
            let list = host.list
            let file = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), resource: LocalFileReferenceMediaResource(localFilePath: "/unused/voice", randomId: 1), mimeType: round ? "video/mp4" : "audio/ogg", size: 4096, attributes: round ? [.Video(duration: 50, size: .init(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)] : [.Audio(isVoice: true, duration: 50, title: nil, performer: nil, waveform: Data(repeating: 37, count: 48))])
            let forward = forwarded ? MessageForwardInfo(author: peer, source: nil, sourceMessageId: nil, date: 1_799_000_000, authorSignature: nil, psaType: nil, flags: []) : nil
            let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [file], forwardInfo: forward)
            controller.updateState { var s = $0; s.transribe[message.id] = .collapsed(true); return s }
            let links = (2...38).map { id -> ChatHistoryEntry in
                let url = "https://example.org/\(id)"
                return bubbleTestEntry(plainTextMessage(chat: peer, id: Int32(id), text: url).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [.init(range: 0..<url.utf16.count, type: .Url)])])).withUpdatedRenderType(render)
            }
            let itemType: ChatItemType = forwarded ? .Short(rank: nil, rankType: .none, header: .short) : .Full(rank: nil, rankType: .none, header: .normal)
            var previous: ChatHistoryView?
            @discardableResult
            func present(_ text: String, version: UInt32, pending: Bool) throws -> HostedRowItem {
                let updated = message.withUpdatedAttributes([AudioTranscriptionMessageAttribute(id: 1, text: text, isPending: pending, didRate: false, error: nil)]).withUpdatedStableVersion(stableVersion: version)
                let data = MessageEntryAdditionalData(transribeState: controller.uiState.with { $0.transribe[message.id] }, automaticDownload: .init(.defaultSettings.withUpdatedAutomaticDownload(false)))
                let entry = ChatHistoryEntry.MessageEntry(updated, updated.index, true, render, itemType, forwarded ? .Inside : nil, .init(nil, data))
                let entries = ([entry] + links).map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appAppearance), tag: nil, commentDiscussionGroupId: .unknown) }
                let history = ChatHistoryView(originalView: nil, filteredEntries: entries, theme: theme, locationInput: .init(content: .Initial(count: entries.count, scrollPosition: nil), chatLocation: interaction.chatLocation, tag: nil, id: 0))
                let done = expectation(description: "apply")
                let d = prepareEntries(from: previous, to: history, timeDifference: 0, initialSize: size, interaction: interaction, scrollPosition: nil, reason: .Generic(type: .Generic), liveUpdate: false, side: nil, messagesViewQueue: .mainQueue()).start(next: { model.merge(with: $0.0) }, completed: { done.fulfill() })
                wait(for: [done], timeout: 5); d.dispose(); previous = history
                return try XCTUnwrap(model.item(stableId: entry.stableId))
            }
            let collapsed = try present("First words", version: 0, pending: true)
            model.scroll(to: .up(false))
            let key = list.key(for: collapsed), nextKey = list.key(for: try XCTUnwrap(model.item(stableId: links[0].stableId)))
            func frame(_ k: Int) throws -> CGRect { try XCTUnwrap(list.drawnRowRect(key: k)) }
            func toggle() { list.loomView?.onEmit?("chatAudio", [.int(key), .string("transcribe")]) }
            let initial = try frame(key), initialNext = try frame(nextKey)
            toggle()
            let partial = try XCTUnwrap(try present("First words", version: 0, pending: true) as? ChatCompactAttachmentItem)
            let partialText = try XCTUnwrap(partial.parameters.voice?.transcription?.size), partialFrame = try frame(key), partialNext = try frame(nextKey)
            if !round { XCTAssertGreaterThanOrEqual(partialFrame.height - initial.height, partialText.height) }
            XCTAssertEqual(partialNext.minY - initialNext.minY, partialFrame.height - initial.height, accuracy: 0.5)

            let transcript = String(repeating: "A longer message with several lines of transcribed speech. ", count: 5)
            let full = try XCTUnwrap(try present(transcript, version: 1, pending: true) as? ChatCompactAttachmentItem)
            let fullText = try XCTUnwrap(full.parameters.voice?.transcription?.size), growth = fullText.height - partialText.height
            let fullFrame = try frame(key), fullNext = try frame(nextKey)
            XCTAssertGreaterThan(growth, 40)
            XCTAssertEqual(fullFrame.height - partialFrame.height, growth, accuracy: 0.5)
            XCTAssertEqual(fullNext.minY - partialNext.minY, growth, accuracy: 0.5)
            XCTAssertLessThanOrEqual(full.chromeContent.minY + ChatLoomDrawnAudio.transcriptionTop + fullText.height, fullFrame.height)
            if render == .bubble { XCTAssertLessThanOrEqual(full.chromeContent.minY + ChatLoomDrawnAudio.transcriptionTop + fullText.height, full.chromeBubble.maxY) }

            toggle(); try present(transcript, version: 1, pending: true)
            XCTAssertTrue(try frame(key) == initial && frame(nextKey) == initialNext)

            toggle(); try present(transcript, version: 1, pending: true)
            model.setClipOrigin(CGPoint(x: 0, y: 125), cancel: false)
            wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in model.positionBridge.summary.tracking == nil }, object: nil)], timeout: 3)
            let anchor = list.key(for: try XCTUnwrap(model.visibleItems().first?.0)), before = try frame(anchor)
            XCTAssertTrue(list.view.bounds.intersects(before) && list.drawnRowRect(key: key) == nil)
            let final = try present(transcript + transcript, version: 2, pending: false)
            let after = try frame(anchor)
            XCTAssertTrue(final.height > full.height && after == before)
        }
    }
}

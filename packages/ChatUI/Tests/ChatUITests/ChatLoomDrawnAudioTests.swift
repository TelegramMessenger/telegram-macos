import AppKit
import XCTest
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramMedia
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnAudioTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String, extra: [NSAttributedString.Key: Any] = [:]) -> TextViewLayout {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]
        attributes.merge(extra) { _, added in added }
        let layout = TextViewLayout(NSAttributedString(string: string, attributes: attributes))
        layout.measure(width: 200)
        return layout
    }

    private func image(_ gray: CGFloat) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray: gray, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func message(voice: Bool = true) -> (Message, TelegramMediaFile) {
        let id = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7)), namespace: Namespaces.Message.Cloud, id: 41)
        let attributes: [TelegramMediaFileAttribute] = [.Audio(isVoice: voice, duration: 7, title: nil, performer: nil, waveform: nil)]
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 41), partialReference: nil, resource: LocalFileMediaResource(fileId: 41),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: nil,
                                     attributes: attributes, alternativeRepresentations: [])
        let message = Message(stableId: 41, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                              timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: nil, text: "", attributes: [], media: [file], peers: SimpleDictionary(),
                              associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                              associatedThreadInfo: nil, associatedStories: [:])
        return (message, file)
    }

    private func drawn(kind: ChatLoomDrawnAudio.Kind = .voice) -> ChatLoomDrawnAudio {
        let (message, file) = message()
        return ChatLoomDrawnAudio(kind: kind, item: nil, message: message, file: file, live: nil, messageId: message.id, stableId: message.stableId,
                                  backdrop: nil, fillMode: ChatLoomTextBubble.stretchFill, content: CGRect(x: 41, y: 9, width: 170, height: 40))
    }

    func testAudioFamiliesAreNamedAndOnByDefault() {
        for family in [ChatLoomBubbleFamilies.files, .music, .voice, .roundVideo] {
            XCTAssertTrue(ChatLoomBubbleFamilies.all.contains(family))
            XCTAssertTrue(ChatLoomBubbleFamilies.configured.contains(family) || ProcessInfo.processInfo.environment["TG_LOOM_CHAT_BUBBLE_FAMILIES"] != nil)
        }
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "files,music,voice,round"), [.files, .music, .voice, .roundVideo])
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "voice").list, "voice")
        XCTAssertTrue(ChatLoomBubbleFamilies.all.list.contains("files,music,voice,round"))
        XCTAssertEqual(ChatLoomBubbleFamilies.all.rawValue & ChatLoomBubbleFamilies([.files, .music, .voice, .roundVideo]).rawValue,
                       ChatLoomBubbleFamilies([.files, .music, .voice, .roundVideo]).rawValue)
        for kind in ChatLoomDrawnAudio.Kind.allCases {
            XCTAssertFalse(kind.family.isEmpty)
        }
    }

    func testAttachmentDragUsesTheReleaseThumbnailHitAndExactGroupSlot() throws {
        func slot(_ id: String, _ kind: String, y: Int, height: Int, top: Int = 0, hasThumb: Bool = false) -> LoomRecord {
            LoomRecord(["id": .string(id), "kind": .string(kind), "cx": .int(10), "cy": .int(y), "cw": .int(160),
                        "ch": .int(height), "top": .int(top), "thumb": .bool(hasThumb)])
        }
        let thumbnail = slot("5/0", "file", y: 20, height: 95, top: 25, hasThumb: true)
        let document = slot("5/1", "file", y: 120, height: 40)
        let voice = slot("5/2", "voice", y: 163, height: 40)
        let music = slot("5/3", "music", y: 206, height: 40)
        let group = LoomRecord(["slots": .list([.record(thumbnail), .record(document), .record(voice), .record(music)])])

        let first = try XCTUnwrap(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 77, y: 50)))
        XCTAssertEqual(first.id, "5/0")
        XCTAssertEqual(first.frame, CGRect(x: 10, y: 45, width: 70, height: 70))
        let second = try XCTUnwrap(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 77, y: 130)))
        XCTAssertEqual(second.id, "5/1")
        XCTAssertEqual(second.frame, CGRect(x: 10, y: 120, width: 40, height: 40))
        XCTAssertEqual(ChatLoomDrawnAudio.attachmentDragTarget(in: document, at: CGPoint(x: 20, y: 130))?.id, second.id)
        XCTAssertNil(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 90, y: 130)))
        XCTAssertNil(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 20, y: 32)))
        XCTAssertNil(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 20, y: 170)))
        XCTAssertNil(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 20, y: 210)))
    }

    func testWaveformRasterKeepsTheLegacyBottomAlignedBarsAndGaps() throws {
        var bytes = [UInt8](repeating: 0, count: 8)
        for index in 0 ..< 4 {
            let value = UInt16(index == 1 ? 31 : 4)
            bytes[index * 2] = UInt8(value & 0xff)
            bytes[index * 2 + 1] = UInt8(value >> 8)
        }
        let waveform = AudioWaveform(samples: Data(bytes), peak: 31)
        let size = CGSize(width: 16, height: 20)
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 20, bitsPerComponent: 8, bytesPerRow: 64,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        ChatLoomDrawnAudioImages.drawWaveform(waveform, size: size, color: .black, in: context)
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        func alpha(_ x: Int, _ yFromTop: Int) -> UInt8 { data[yFromTop * 64 + x * 4 + 3] }
        XCTAssertGreaterThan(alpha(0, 19), 0)
        XCTAssertEqual(alpha(2, 19), 0)
        XCTAssertGreaterThan(alpha(4, 12), 0)
        XCTAssertEqual(alpha(4, 2), 0)
        XCTAssertEqual(alpha(0, 12), 0)
    }

    func testMissingWaveformDrawsTheLegacyBaseline() throws {
        let size = CGSize(width: 20, height: 20)
        let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 80,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        ChatLoomDrawnAudioImages.drawWaveform(nil, size: size, color: .black, in: context)
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(data[19 * 80 + 10 * 4 + 3], 0)
        XCTAssertEqual(data[10 * 80 + 10 * 4 + 3], 0)
    }

    func testAdmissionPublishesTheAudioRecordWithSpansImagesAndPlacedChrome() throws {
        var audio = drawn()
        let duration = text("0:07")
        let time = text("14:30")
        audio.entries = [
            .init(suffix: "d", text: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: 150, y: 40)), placed: true),
            .init(suffix: "du", text: .init(duration, drawingSize: duration.layoutSize, origin: CGPoint(x: 91, y: 31)), placed: false)
        ]
        let sent = try image(0.2)
        let play = try image(0.6)
        audio.marks = [.init(image: sent, frame: CGRect(x: 180, y: 42, width: 9, height: 7))]
        audio.body = ["kind": .string("voice"), "du": .text("du"), "play": .image(play), "l": .record(["ic": .image(play), "w": .number(120)])]
        let registry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let images = ChatLoomBubbleImages(limit: 16)
        let admission = audio.admit(key: 3, prefix: "scope/3.1", palette: 9, registry: registry, images: images, shape: .masked,
                                    remainingEntries: 64, remainingCost: 1 << 20)
        guard case let .registered(row) = admission else { return XCTFail("not registered") }
        XCTAssertEqual(row.registrations.map(\.id), ["scope/3.1.d", "scope/3.1.du"])
        guard case let .record(record) = row.value, case let .record(body)? = record["audio"],
              case let .list(texts)? = record["texts"], case let .list(marks)? = record["marks"] else { return XCTFail("shape") }
        XCTAssertEqual(body["k"], .int(3))
        XCTAssertEqual(body["kind"], .string("voice"))
        XCTAssertEqual(texts.count, 1)
        XCTAssertEqual(marks.count, 1)
        XCTAssertNil(record["bubble"])
        guard case let .list(spans)? = body["du"], case let .record(span)? = spans.first else { return XCTFail("span") }
        XCTAssertEqual(span["host"], .string("scope/3.1.du"))
        guard case let .string(playName)? = body["play"], case let .record(live)? = body["l"], case let .string(liveName)? = live["ic"] else { return XCTFail("images") }
        XCTAssertEqual(playName, liveName)
        XCTAssertTrue(images.image(playName) === play)
        XCTAssertEqual(row.families, [])
    }

    func testAudioCommentsAreRegisteredForHitTesting() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let cases: [(ChatLoomDrawnAudio.Kind, ChatLoomTextBubble.Region)] = [(.round, .commentsOverlay), (.music, .comments)]

        for (key, testCase) in cases.enumerated() {
            let (kind, region) = testCase
            var audio = drawn(kind: kind)
            let comments = ChatCompactChrome.Comments(messageId: audio.messageId, titles: [], titleSize: CGSize(width: 80, height: 16),
                                                       peers: [], hasUnread: false, isLoading: false, width: 120, count: 6)
            var chrome = ChatLoomDrawnRowChrome()
            if kind == .round {
                let stamp = CGRect(x: 150, y: 100, width: 40, height: 18)
                XCTAssertTrue(ChatCompactChrome.addOverlay(comments, stamp: stamp, round: true, presentation: theme, into: &chrome))
            } else {
                XCTAssertTrue(chrome.addComments(comments.drawn, frame: CGRect(x: 40, y: 55, width: 170, height: 42)))
            }
            audio.chrome = chrome
            let frame = try XCTUnwrap(chrome.regions.first { $0.region == region }?.frame)
            let token = NSObject()
            scope.begin(token, key: key, revision: 1, palette: LoomTheme.light.identity, candidate: .audio(audio))
            defer { scope.end(token) }

            XCTAssertNotNil(scope.registration(for: key))
            XCTAssertEqual(scope.region(at: CGPoint(x: frame.midX, y: frame.midY), key: key), region)
            XCTAssertNil(scope.region(at: CGPoint(x: frame.maxX + 1, y: frame.midY), key: key))
        }
    }

    func testUnsupportedTextKeepsTheRowHosted() throws {
        var audio = drawn(kind: .music)
        let spoiler = text("hidden", extra: [TextInputAttributes.spoiler: 1])
        audio.entries = [.init(suffix: "mn", text: .init(spoiler, drawingSize: spoiler.layoutSize, origin: .zero), placed: false)]
        let registry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let admission = audio.admit(key: 3, prefix: "scope/3.1", palette: 9, registry: registry, images: ChatLoomBubbleImages(limit: 16),
                                    shape: .masked, remainingEntries: 64, remainingCost: 1 << 20)
        guard case .unsupported = admission else { return XCTFail("expected unsupported") }
        XCTAssertEqual(registry.count, 0)
    }

    func testEntryBudgetRejectsBeforeRegistering() throws {
        var audio = drawn(kind: .file)
        let a = text("a")
        audio.entries = [.init(suffix: "fd", text: .init(a, drawingSize: a.layoutSize, origin: .zero), placed: false),
                         .init(suffix: "ff", text: .init(a, drawingSize: a.layoutSize, origin: .zero), placed: false)]
        let registry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let admission = audio.admit(key: 3, prefix: "scope/3.1", palette: 9, registry: registry, images: ChatLoomBubbleImages(limit: 16),
                                    shape: .masked, remainingEntries: 1, remainingCost: 1 << 20)
        guard case .textRejected = admission else { return XCTFail("expected textRejected") }
        XCTAssertEqual(registry.count, 0)
    }

    func testMutedThumbMatchesTheLegacySize() {
        XCTAssertEqual(ChatLoomRoundVideo.mutedThumb.width, Int(30 * System.backingScale))
    }
}

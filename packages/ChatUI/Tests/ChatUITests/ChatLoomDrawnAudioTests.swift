import AppKit
import InlineStickerLayer
import XCTest
import LoomCore
import LoomUI
import TelegramMedia
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatLoomDrawnAudioTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String) -> TelegramTextLayout {
        TelegramTextLayout(NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]), width: 200)
    }

    private func drawn(kind: ChatLoomDrawnAudio.Kind = .voice) -> ChatLoomDrawnAudio {
        ChatLoomDrawnAudio(kind: kind, backdrop: nil, fillMode: ChatLoomTextBubble.stretchFill, content: CGRect(x: 41, y: 9, width: 170, height: 40))
    }

    func testAttachmentDragTargetAndWaveformLevels() throws {
        func slot(_ id: String, _ kind: String, y: Int, height: Int, top: Int = 0, hasThumb: Bool = false) -> LoomRecord {
            LoomRecord(["id": .string(id), "kind": .string(kind), "cx": .int(10), "cy": .int(y), "cw": .int(160), "ch": .int(height), "top": .int(top), "thumb": .bool(hasThumb)])
        }
        let thumbnail = slot("5/0", "file", y: 20, height: 95, top: 25, hasThumb: true)
        let document = slot("5/1", "file", y: 120, height: 40)
        let group = LoomRecord(["slots": .list([.record(thumbnail), .record(document), .record(slot("5/2", "voice", y: 163, height: 40)), .record(slot("5/3", "music", y: 206, height: 40))])])

        let first = try XCTUnwrap(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 77, y: 50)))
        XCTAssertTrue(first.id == "5/0" && first.frame == CGRect(x: 10, y: 45, width: 70, height: 70))
        let second = try XCTUnwrap(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: CGPoint(x: 77, y: 130)))
        XCTAssertTrue(second.id == "5/1" && second.frame == CGRect(x: 10, y: 120, width: 40, height: 40))
        XCTAssertEqual(ChatLoomDrawnAudio.attachmentDragTarget(in: document, at: CGPoint(x: 20, y: 130))?.id, second.id)
        for miss in [CGPoint(x: 90, y: 130), CGPoint(x: 20, y: 32), CGPoint(x: 20, y: 170), CGPoint(x: 20, y: 210)] {
            XCTAssertNil(ChatLoomDrawnAudio.attachmentDragTarget(in: group, at: miss))
        }

        let levels = ChatLoomDrawnAudioImages.waveformLevels(AudioWaveform(samples: Data([4, 0, 31, 0, 4, 1, 4, 0]), peak: 31))
        XCTAssertTrue(levels.samples == [4, 31, 260, 4] && levels.maximum == 260)
        XCTAssertEqual(ChatLoomDrawnAudioImages.waveformLevels(AudioWaveform(samples: Data(), peak: 0)).maximum, 0)
    }

    func testAdmissionSpansPlaybackRegionsAndRejectionGuards() throws {
        var audio = drawn()
        let duration = text("0:07"), time = text("14:30")
        audio.entries = [
            .init(suffix: "d", text: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: 150, y: 40)), placed: true),
            .init(suffix: "du", text: .init(duration, drawingSize: duration.layoutSize, origin: CGPoint(x: 91, y: 31)), placed: false)
        ]
        let sent = try makeChatTestImage(CGSize(width: 8, height: 8), gray: 0.2)
        let play = try makeChatTestImage(CGSize(width: 8, height: 8), gray: 0.6)
        audio.marks = [.init(image: sent, frame: CGRect(x: 180, y: 42, width: 9, height: 7))]
        audio.body = ["kind": .string("voice"), "du": .text("du"), "play": .image(play), "l": .record(["ic": .image(play), "w": .number(120)])]
        let registry = LoomHostText(limit: 64, costLimit: 1 << 20), images = ChatLoomBubbleImages(limit: 16)
        guard case let .registered(row) = audio.admit(key: 3, prefix: "scope/3.1", palette: 9, registry: registry, images: images, shape: .masked, remainingEntries: 64, remainingCost: 1 << 20),
              case let .record(record) = row.value, case let .record(body)? = record["audio"],
              case let .list(spans)? = body["du"], case let .record(span)? = spans.first,
              case let .string(playName)? = body["play"], case let .record(live)? = body["l"], case let .string(liveName)? = live["ic"] else {
            return XCTFail("Expected audio registration")
        }
        XCTAssertEqual(row.registrations.map(\.id), ["scope/3.1.d", "scope/3.1.du"])
        XCTAssertTrue(body["k"] == .int(3) && record["bubble"] == nil && span["host"] == .string("scope/3.1.du"))
        XCTAssertTrue(playName == liveName && images.image(playName) === play)

        let footer = CGRect(x: 31, y: 67, width: 200, height: 42), reactions = CGRect(x: 41, y: 45, width: 140, height: 22)
        var chrome = ChatLoomDrawnRowChrome()
        XCTAssertTrue(chrome.addComments((widths: [], titleSize: CGSize(width: 100, height: 16), peers: [], hasUnread: false, isLoading: false, drawBorder: true, bubbleMode: true, text: "15 Comments"), frame: footer))
        var music = drawn(kind: .music)
        music.chrome = chrome
        music.regions = [(.reactions, reactions)]
        for playback in ["playing", "paused"] {
            music.body = ["kind": .string("music"), "l": .record(["bars": .string(playback)])]
            guard case let .registered(musicRow) = music.admit(key: 3, prefix: "scope/3.1", palette: 9, registry: LoomHostText(limit: 64, costLimit: 1 << 20), images: ChatLoomBubbleImages(limit: 16), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20) else {
                return XCTFail("Music row was not registered")
            }
            XCTAssertEqual(musicRow.regions.filter { $0.region == .comments }.map(\.frame), [footer])
            XCTAssertEqual(musicRow.regions.filter { $0.region == .reactions }.map(\.frame), [reactions])
        }

        var empty = drawn(kind: .music)
        let blank = text("")
        empty.entries = [.init(suffix: "mn", text: .init(blank, drawingSize: blank.layoutSize, origin: .zero), placed: false)]
        let rejectRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        guard case .unsupported = empty.admit(key: 3, prefix: "scope/3.1", palette: 9, registry: rejectRegistry, images: ChatLoomBubbleImages(limit: 16), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20) else {
            return XCTFail("expected unsupported")
        }
        var overBudget = drawn(kind: .file)
        let a = text("a")
        overBudget.entries = [.init(suffix: "fd", text: .init(a, drawingSize: a.layoutSize, origin: .zero), placed: false), .init(suffix: "ff", text: .init(a, drawingSize: a.layoutSize, origin: .zero), placed: false)]
        guard case .textRejected = overBudget.admit(key: 3, prefix: "scope/3.1", palette: 9, registry: rejectRegistry, images: ChatLoomBubbleImages(limit: 16), shape: .masked, remainingEntries: 1, remainingCost: 1 << 20) else {
            return XCTFail("expected textRejected")
        }
        XCTAssertEqual(rejectRegistry.count, 0)
    }
}

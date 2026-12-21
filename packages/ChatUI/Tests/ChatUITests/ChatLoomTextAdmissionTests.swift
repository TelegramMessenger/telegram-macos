import AppKit
import InlineStickerLayer
import XCTest
import LoomUI
import TelegramMedia
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatLoomTextAdmissionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String) -> TelegramTextLayout {
        TelegramTextLayout(NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]), width: 200)
    }

    private func solidImage(_ gray: CGFloat) throws -> CGImage {
        try makeChatTestImage(CGSize(width: 8, height: 8), gray: gray)
    }

    func testAudioAdmissionRollsBackTextOnCostOrImageFailureAndResolvesNestedRecords() throws {
        var audio = ChatLoomDrawnAudio(kind: .voice, backdrop: nil, fillMode: ChatLoomTextBubble.stretchFill, content: CGRect(x: 41, y: 9, width: 170, height: 40))
        let time = text("14:30"), duration = text("0:09")
        audio.entries = [
            .init(suffix: "d", text: .init(time, drawingSize: time.layoutSize, origin: .zero), placed: true),
            .init(suffix: "du", text: .init(duration, drawingSize: duration.layoutSize, origin: .zero), placed: false)
        ]
        let first = try solidImage(0.2), second = try solidImage(0.8)
        audio.body = ["z": .image(second), "a": .record(["b": .image(first), "a": .list([.image(second), .number(4)])])]

        let costRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        guard case .textRejected = audio.admit(key: 10, prefix: "audio/10.1", palette: 5, registry: costRegistry, images: ChatLoomBubbleImages(limit: 16), shape: .masked, remainingEntries: 64, remainingCost: 0) else {
            return XCTFail("expected textRejected")
        }
        XCTAssertEqual(costRegistry.count, 0)

        let imageRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        guard case .imagesRejected = audio.admit(key: 10, prefix: "audio/10.2", palette: 5, registry: imageRegistry, images: ChatLoomBubbleImages(limit: 1), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20) else {
            return XCTFail("expected imagesRejected")
        }
        XCTAssertEqual(imageRegistry.count, 0)

        let okRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let okImages = ChatLoomBubbleImages(limit: 16)
        guard case let .registered(row) = audio.admit(key: 10, prefix: "audio/10.3", palette: 5, registry: okRegistry, images: okImages, shape: .masked, remainingEntries: 64, remainingCost: 1 << 20),
              case let .record(record) = row.value, case let .record(body)? = record["audio"],
              case let .string(zName)? = body["z"], case let .record(nested)? = body["a"],
              case let .string(bName)? = nested["b"], case let .list(items)? = nested["a"],
              case let .string(listImgName)? = items.first else {
            return XCTFail("expected nested audio image records")
        }
        XCTAssertEqual(okRegistry.count, 2)
        XCTAssertTrue(okImages.image(bName) === first && okImages.image(zName) === second && okImages.image(listImgName) === second)
    }

    func testChromeAndStickerAdmissionsRollBackOnEntryCostOrImageFailure() throws {
        var chrome = ChatLoomDrawnRowChrome()
        let name = text("Alice")
        chrome.parts = [.init(suffix: "ln", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 10, y: 4)))]
        chrome.marks = [.init(image: try solidImage(0.4), frame: CGRect(x: 0, y: 0, width: 8, height: 8))]

        let okRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let admitted = try XCTUnwrap(chrome.admit(key: 5, prefix: "chrome/5", palette: 2, registry: okRegistry, images: ChatLoomBubbleImages(limit: 16), remainingEntries: 8, remainingCost: 1 << 20))
        XCTAssertEqual(admitted.registrations.map(\.id), ["chrome/5.ln"])
        XCTAssertGreaterThan(admitted.cost, 0)
        XCTAssertEqual(okRegistry.count, 1)

        for (entries, cost, imageLimit) in [(0, 1 << 20, 16), (8, 0, 16), (8, 1 << 20, 0)] {
            let registry = LoomHostText(limit: 64, costLimit: 1 << 20)
            XCTAssertNil(chrome.admit(key: 5, prefix: "chrome/5", palette: 2, registry: registry, images: ChatLoomBubbleImages(limit: imageLimit), remainingEntries: entries, remainingCost: cost))
            XCTAssertEqual(registry.count, 0)
        }

        var sticker = ChatLoomDrawnSticker(kind: .sticker, content: CGRect(x: 0, y: 0, width: 60, height: 60))
        sticker.parts = [.init(suffix: "label", text: .init(name, drawingSize: name.layoutSize, origin: .zero), slot: .pill)]
        sticker.marks = [.init(image: try solidImage(0.5), frame: CGRect(x: 3, y: 3, width: 16, height: 16))]
        let registry = LoomHostText()
        let images = ChatLoomBubbleImages(limit: 0)
        var observed: [Int] = []
        guard case .textRejected = sticker.admit(key: 1, prefix: "row", palette: LoomTheme.light.identity, registry: registry, images: images, remainingEntries: 0, remainingCost: .max, observeAdmission: { observed.append($0) }) else {
            return XCTFail("expected textRejected")
        }
        XCTAssertTrue(observed.isEmpty && registry.count == 0)
        guard case .imagesRejected = sticker.admit(key: 1, prefix: "row", palette: LoomTheme.light.identity, registry: registry, images: images, remainingEntries: 1, remainingCost: .max, observeAdmission: { observed.append($0) }) else {
            return XCTFail("expected imagesRejected")
        }
        XCTAssertEqual(observed.count, 1)
        XCTAssertGreaterThan(observed[0], 0)
        XCTAssertEqual(registry.count, 0)
        XCTAssertEqual(registry.cost, 0)
    }

    func testAdmittedTextsSharedRecordShapesAndValidRectEdgeCases() throws {
        let registry = LoomHostText(limit: 16, costLimit: 1 << 20)
        var observed: [Int] = []
        guard case let .success(emptyAdmitted) = ChatLoomAdmittedTexts.admit([], in: registry, remainingEntries: 4, remainingCost: 1024, observeAdmission: { observed.append($0) }) else {
            return XCTFail("expected empty batch success")
        }
        XCTAssertEqual(observed, [0])
        XCTAssertEqual(emptyAdmitted.cost, 0)
        XCTAssertEqual(emptyAdmitted.makeSpans(), [])

        let layout = text("Sample line")
        let host = try XCTUnwrap(ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 1))
        guard case let .success(admitted) = ChatLoomAdmittedTexts.admit([("k.1", host)], in: registry, remainingEntries: 4, remainingCost: 1 << 20, observeAdmission: { observed.append($0) }) else {
            return XCTFail("expected single batch success")
        }
        XCTAssertEqual(admitted.cost, observed[1])
        XCTAssertEqual(admitted.registrations(appending: [.init(id: "extra", gen: 99)]).map(\.id), ["k.1", "extra"])
        XCTAssertEqual(admitted.makeSpans()?.count, 1)
        admitted.unregister(from: registry)
        XCTAssertEqual(registry.count, 0)

        let img = try solidImage(0.6)
        let backdrop = ChatLoomBubbleBackdrop(frame: CGRect(x: 5, y: 6, width: 70, height: 80), fill: img, mask: img, slice: "1 2 3 4", assetScale: 2)
        if case let .record(mark) = ChatLoomDrawnRecord.mark("m1", frame: CGRect(x: 1, y: 2, width: 3, height: 4)),
           case let .record(media) = ChatLoomDrawnRecord.media("src:1", frame: CGRect(x: 5, y: 6, width: 7, height: 8)),
           case let .record(part) = ChatLoomDrawnRecord.part(.int(42), origin: CGPoint(x: 9, y: 10)),
           case let .record(box) = ChatLoomDrawnRecord.box(frame: CGRect(x: 10, y: 20, width: 100, height: 30), color: .white, radius: 6, bar: nil),
           case let .record(rect) = ChatLoomDrawnRecord.rect(CGRect(x: 1, y: 2, width: 3, height: 4)),
           case let .record(colored) = ChatLoomDrawnRecord.coloredRect(CGRect(x: 2, y: 3, width: 4, height: 5), color: .red),
           case let .record(bd) = ChatLoomDrawnRecord.backdrop(backdrop, fill: "f0", mask: "m0", direct: true, fillMode: "stretch") {
            XCTAssertTrue(mark.shape === ChatLoomDrawnRecord.markShape)
            XCTAssertTrue(media.shape === ChatLoomDrawnRecord.mediaShape)
            XCTAssertTrue(part.shape === ChatLoomDrawnRecord.partShape)
            XCTAssertTrue(box.shape === ChatLoomDrawnRecord.boxShape)
            XCTAssertTrue(rect.shape === ChatLoomDrawnRecord.rectShape)
            XCTAssertTrue(colored.shape === ChatLoomDrawnRecord.coloredRectShape)
            XCTAssertTrue(bd.shape === ChatLoomDrawnRecord.backdropShape)
        } else {
            XCTFail("Expected interned drawn record shapes")
        }

        let rectCases: [(CGRect, Bool, Bool)] = [
            (CGRect(x: 1, y: 2, width: 10, height: 20), true, true),
            (CGRect(x: 1, y: 2, width: 0, height: 20), false, true),
            (CGRect(x: 1, y: 2, width: 10, height: 0), false, true),
            (CGRect(x: 1, y: 2, width: -5, height: 20), true, true),
            (.null, false, false),
            (CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10), false, false),
            (CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 10), false, false)
        ]
        for (rect, bubbleValid, hostValid) in rectCases {
            XCTAssertEqual(ChatLoomTextBubble.valid(rect), bubbleValid)
            XCTAssertEqual(ChatLoomDrawnHostText.valid(rect), hostValid)
        }
        XCTAssertEqual(ChatLoomDrawnRecord.measured(layout), layout.layoutSize)
        XCTAssertNil(ChatLoomDrawnRecord.measured(text("")))
    }
}

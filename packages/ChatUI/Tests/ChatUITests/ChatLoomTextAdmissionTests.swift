import AppKit
import XCTest
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramMedia
import TGUIKit
@testable import ChatUI

final class ChatLoomTextAdmissionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String) -> TextViewLayout {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.black
        ]
        let layout = TextViewLayout(NSAttributedString(string: string, attributes: attributes))
        layout.measure(width: 200)
        return layout
    }

    private func solidImage(_ gray: CGFloat) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.setFillColor(CGColor(gray: gray, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func makeBubble(withTime: Bool = true, withEdit: Bool = false) throws -> ChatLoomTextBubble {
        let fill = try solidImage(0.9)
        let mask = try solidImage(0.5)
        let backdrop = ChatLoomBubbleBackdrop(
            frame: CGRect(x: 0, y: 0, width: 180, height: 48),
            fill: fill,
            mask: mask,
            slice: "12 12 12 12",
            assetScale: 2
        )
        let bodyLayout = text("Hello drawn world")
        let timeLayout = text("14:30")
        let editLayout = text("edited")
        return ChatLoomTextBubble(
            backdrop: backdrop,
            body: .init(bodyLayout, drawingSize: bodyLayout.layoutSize, origin: CGPoint(x: 12, y: 8)),
            time: withTime ? .init(timeLayout, drawingSize: timeLayout.layoutSize, origin: CGPoint(x: 120, y: 28)) : nil,
            edit: withEdit ? .init(editLayout, drawingSize: editLayout.layoutSize, origin: CGPoint(x: 80, y: 28)) : nil,
            state: nil,
            read: nil
        )
    }

    private func makeAudio() throws -> ChatLoomDrawnAudio {
        let id = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7)), namespace: Namespaces.Message.Cloud, id: 77)
        let attributes: [TelegramMediaFileAttribute] = [.Audio(isVoice: true, duration: 9, title: nil, performer: nil, waveform: nil)]
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 77),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: 77),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "audio/ogg",
            size: nil,
            attributes: attributes,
            alternativeRepresentations: []
        )
        let message = Message(
            stableId: 77,
            stableVersion: 0,
            id: id,
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: 1_700_000_000,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
            attributes: [],
            media: [file],
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
        return ChatLoomDrawnAudio(
            kind: .voice,
            item: nil,
            message: message,
            file: file,
            live: nil,
            messageId: message.id,
            stableId: message.stableId,
            backdrop: nil,
            fillMode: ChatLoomTextBubble.stretchFill,
            content: CGRect(x: 41, y: 9, width: 170, height: 40)
        )
    }

    func testTextBubbleAdmissionRegistersSpansAndRollsBackOnBudgetFailures() throws {
        let bubble = try makeBubble(withTime: true, withEdit: true)
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 64, costLimit: 1 << 20, imageLimit: 16, measures: true))
        let token = NSObject()
        scope.begin(token, key: 1, revision: 1, palette: 3, candidate: .bubble(bubble))

        XCTAssertEqual(scope.admissions, 1)
        XCTAssertEqual(scope.registry.count, 3)
        XCTAssertGreaterThan(scope.peakCost, 0)
        let registered = try XCTUnwrap(scope.registration(for: 1))
        XCTAssertEqual(registered.registrations.count, 3)
        guard case let .record(value) = registered.value,
              case let .list(bodySpans)? = value["text"],
              case let .record(span)? = bodySpans.first else {
            return XCTFail("expected text span record")
        }
        XCTAssertEqual(span.shape.keys, ["gen", "host", "text"])
        XCTAssertEqual(span["text"], .string("Hello drawn world"))
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)

        let tightEntries = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 4, costLimit: 1 << 20, imageLimit: 16, measures: true))
        let tokenEntries = NSObject()
        tightEntries.begin(tokenEntries, key: 2, revision: 1, palette: 3, candidate: .bubble(bubble))
        XCTAssertEqual(tightEntries.admissions, 0)
        XCTAssertEqual(tightEntries.textRejects, 1)
        XCTAssertEqual(tightEntries.registry.count, 0)
        tightEntries.end(tokenEntries)

        let tightCost = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 64, costLimit: 8, imageLimit: 16, measures: true))
        let tokenCost = NSObject()
        tightCost.begin(tokenCost, key: 3, revision: 1, palette: 3, candidate: .bubble(bubble))
        XCTAssertEqual(tightCost.admissions, 0)
        XCTAssertEqual(tightCost.textRejects, 1)
        XCTAssertEqual(tightCost.registry.count, 0)
        tightCost.end(tokenCost)

        let tightImages = ChatLoomDrawnRows(textOffset: 0, options: .init(entryLimit: 64, costLimit: 1 << 20, imageLimit: 1, measures: true))
        let tokenImages = NSObject()
        tightImages.begin(tokenImages, key: 4, revision: 1, palette: 3, candidate: .bubble(bubble))
        XCTAssertEqual(tightImages.admissions, 0)
        XCTAssertEqual(tightImages.imageRejects, 1)
        XCTAssertEqual(tightImages.registry.count, 0)
        tightImages.end(tokenImages)
    }

    func testAudioAdmissionRollsBackTextOnCostOrImageFailureAndResolvesNestedRecords() throws {
        var audio = try makeAudio()
        let time = text("14:30")
        let duration = text("0:09")
        audio.entries = [
            .init(suffix: "d", text: .init(time, drawingSize: time.layoutSize, origin: .zero), placed: true),
            .init(suffix: "du", text: .init(duration, drawingSize: duration.layoutSize, origin: .zero), placed: false)
        ]
        let first = try solidImage(0.2)
        let second = try solidImage(0.8)
        audio.body = [
            "z": .image(second),
            "a": .record(["b": .image(first), "a": .list([.image(second), .number(4)])])
        ]

        let costRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let costRejected = audio.admit(
            key: 10,
            prefix: "audio/10.1",
            palette: 5,
            registry: costRegistry,
            images: ChatLoomBubbleImages(limit: 16),
            shape: .masked,
            remainingEntries: 64,
            remainingCost: 0
        )
        guard case .textRejected = costRejected else { return XCTFail("expected textRejected") }
        XCTAssertEqual(costRegistry.count, 0)

        let imageRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let imageRejected = audio.admit(
            key: 10,
            prefix: "audio/10.2",
            palette: 5,
            registry: imageRegistry,
            images: ChatLoomBubbleImages(limit: 1),
            shape: .masked,
            remainingEntries: 64,
            remainingCost: 1 << 20
        )
        guard case .imagesRejected = imageRejected else { return XCTFail("expected imagesRejected") }
        XCTAssertEqual(imageRegistry.count, 0)

        let okRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let okImages = ChatLoomBubbleImages(limit: 16)
        let ok = audio.admit(
            key: 10,
            prefix: "audio/10.3",
            palette: 5,
            registry: okRegistry,
            images: okImages,
            shape: .masked,
            remainingEntries: 64,
            remainingCost: 1 << 20
        )
        guard case let .registered(row) = ok,
              case let .record(record) = row.value,
              case let .record(body)? = record["audio"],
              case let .string(zName)? = body["z"],
              case let .record(nested)? = body["a"],
              case let .string(bName)? = nested["b"],
              case let .list(items)? = nested["a"],
              case let .string(listImgName)? = items.first else {
            return XCTFail("expected nested audio image records")
        }
        XCTAssertEqual(okRegistry.count, 2)
        XCTAssertTrue(okImages.image(bName) === first)
        XCTAssertTrue(okImages.image(zName) === second)
        XCTAssertTrue(okImages.image(listImgName) === second)
    }

    func testChromeAdmissionRegistersAndRollsBackOnEntryCostOrImageFailure() throws {
        var chrome = ChatLoomDrawnRowChrome()
        let name = text("Alice")
        let pic = try solidImage(0.4)
        chrome.parts = [.init(suffix: "ln", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 10, y: 4)))]
        chrome.marks = [.init(image: pic, frame: CGRect(x: 0, y: 0, width: 8, height: 8))]

        let okRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        let okImages = ChatLoomBubbleImages(limit: 16)
        let admitted = try XCTUnwrap(chrome.admit(
            key: 5,
            prefix: "chrome/5",
            palette: 2,
            registry: okRegistry,
            images: okImages,
            remainingEntries: 8,
            remainingCost: 1 << 20
        ))
        XCTAssertEqual(admitted.registrations.map(\.id), ["chrome/5.ln"])
        XCTAssertGreaterThan(admitted.cost, 0)
        XCTAssertEqual(okRegistry.count, 1)

        let entryRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        XCTAssertNil(chrome.admit(
            key: 5,
            prefix: "chrome/5",
            palette: 2,
            registry: entryRegistry,
            images: ChatLoomBubbleImages(limit: 16),
            remainingEntries: 0,
            remainingCost: 1 << 20
        ))
        XCTAssertEqual(entryRegistry.count, 0)

        let costRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        XCTAssertNil(chrome.admit(
            key: 5,
            prefix: "chrome/5",
            palette: 2,
            registry: costRegistry,
            images: ChatLoomBubbleImages(limit: 16),
            remainingEntries: 8,
            remainingCost: 0
        ))
        XCTAssertEqual(costRegistry.count, 0)

        let imageRegistry = LoomHostText(limit: 64, costLimit: 1 << 20)
        XCTAssertNil(chrome.admit(
            key: 5,
            prefix: "chrome/5",
            palette: 2,
            registry: imageRegistry,
            images: ChatLoomBubbleImages(limit: 0),
            remainingEntries: 8,
            remainingCost: 1 << 20
        ))
        XCTAssertEqual(imageRegistry.count, 0)
    }

    func testAdmittedTextsHelperHandlesEmptyBatchAndObserveCallback() throws {
        let registry = LoomHostText(limit: 16, costLimit: 1 << 20)
        var observed: [Int] = []
        let emptyResult = ChatLoomAdmittedTexts.admit(
            [],
            in: registry,
            remainingEntries: 4,
            remainingCost: 1024,
            observeAdmission: { observed.append($0) }
        )
        guard case let .success(emptyAdmitted) = emptyResult else { return XCTFail("expected empty batch success") }
        XCTAssertEqual(observed, [0])
        XCTAssertEqual(emptyAdmitted.cost, 0)
        XCTAssertEqual(emptyAdmitted.registrations.count, 0)
        XCTAssertEqual(emptyAdmitted.makeSpans(), [])

        let layout = text("Sample line")
        let host = try XCTUnwrap(ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 1))
        let admittedResult = ChatLoomAdmittedTexts.admit(
            [("k.1", host)],
            in: registry,
            remainingEntries: 4,
            remainingCost: 1 << 20,
            observeAdmission: { observed.append($0) }
        )
        guard case let .success(admitted) = admittedResult else { return XCTFail("expected single batch success") }
        XCTAssertEqual(observed.count, 2)
        XCTAssertGreaterThan(observed[1], 0)
        XCTAssertEqual(admitted.cost, observed[1])
        XCTAssertEqual(admitted.registrations(appending: [.init(id: "extra", gen: 99)]).map(\.id), ["k.1", "extra"])
        let spans = try XCTUnwrap(admitted.makeSpans())
        XCTAssertEqual(spans.count, 1)
        admitted.unregister(from: registry)
        XCTAssertEqual(registry.count, 0)
    }
}

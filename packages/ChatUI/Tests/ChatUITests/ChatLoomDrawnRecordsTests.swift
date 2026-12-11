import AppKit
import XCTest
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnRecordsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func makeText(_ string: String) -> TextViewLayout {
        let layout = TextViewLayout(NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.white
        ]))
        layout.measure(width: 200)
        return layout
    }

    private func makeImage(gray: CGFloat = 0.5) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        return try XCTUnwrap(context.makeImage())
    }

    func testStickerRowPublishesExactRecordShapesAndValues() throws {
        let content = CGRect(x: 300, y: 4, width: 180, height: 180)
        let stamp = CGRect(x: 406, y: 162, width: 52, height: 18)
        var candidate = ChatLoomDrawnSticker(kind: .sticker, content: content)
        candidate.pill = .init(frame: stamp.offsetBy(dx: -content.minX, dy: -content.minY), color: .black.withAlphaComponent(0.2), blur: true)
        candidate.background = .systemBlue
        candidate.shift = -16
        candidate.insertAnchor = 12
        candidate.animatesInsert = true
        let dateText = makeText("14:30")
        let headerText = makeText("Reply")
        let rowText = makeText("Label")
        candidate.parts = [
            .init(suffix: "d", text: .init(dateText, drawingSize: dateText.layoutSize, origin: CGPoint(x: 412, y: 164)), slot: .pill),
            .init(suffix: "rh", text: .init(headerText, drawingSize: headerText.layoutSize, origin: CGPoint(x: 10, y: 6)), slot: .box(0)),
            .init(suffix: "r0", text: .init(rowText, drawingSize: rowText.layoutSize, origin: CGPoint(x: 14, y: 20)), slot: .row)
        ]
        candidate.marks = [
            .init(check: .init(image: try makeImage(gray: 0.3), frame: CGRect(x: 448, y: 167, width: 9, height: 7)), slot: .pill),
            .init(check: .init(image: try makeImage(gray: 0.4), frame: CGRect(x: 110, y: 2, width: 8, height: 8)), slot: .box(0)),
            .init(check: .init(image: try makeImage(gray: 0.5), frame: CGRect(x: 22, y: 30, width: 10, height: 10)), slot: .row)
        ]
        var box = ChatLoomDrawnSticker.Box(frame: CGRect(x: 174, y: 10, width: 120, height: 40), color: .white, tint: .red, radius: 8)
        box.bar = .init(image: try makeImage(gray: 0.2), frame: CGRect(x: 0, y: 0, width: 3, height: 40))
        box.inner = .init(frame: CGRect(x: 5, y: 2, width: 60, height: 24), color: .green)
        box.media = [.init(suffix: "", frame: CGRect(x: 0, y: 0, width: 120, height: 40))]
        box.under = [.init(suffix: "", frame: CGRect(x: 1, y: 2, width: 118, height: 36))]
        box.shimmer = .init(frame: CGRect(x: 4, y: 4, width: 20, height: 20), mask: try makeImage(gray: 0.8))
        candidate.boxes = [box]
        candidate.families = .stickers

        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        let token = NSObject()
        scope.begin(token, key: 11, revision: 1, palette: LoomTheme.light.identity, candidate: .sticker(candidate))
        let registered = try XCTUnwrap(scope.registration(for: 11))

        guard case let .record(row) = registered.value else { return XCTFail("Expected sticker row record") }
        XCTAssertEqual(row.shape.keys, ["ax", "bg", "body", "boxes", "bx", "by", "chrome", "emoji", "ia", "marks", "media", "parts", "pill", "sticker", "still", "sx", "under"])
        XCTAssertEqual(row["ax"], .double(12))
        XCTAssertEqual(row["bg"], .string(ChatLoomTextBubble.color(.systemBlue)))
        XCTAssertEqual(row["ia"], .bool(true))
        XCTAssertEqual(row["sticker"], .bool(true))
        XCTAssertEqual(row["sx"], .double(-16))

        guard case let .record(pill) = row["pill"] else { return XCTFail("Expected pill record") }
        XCTAssertEqual(pill.shape.keys, ["blur", "c", "h", "id", "marks", "nat", "ox", "oy", "parts", "r", "w", "wh", "ww", "x", "y"])
        XCTAssertEqual(pill["ox"], .double(300))
        XCTAssertEqual(pill["oy"], .double(4))
        XCTAssertEqual(pill["r"], .double(9))

        guard case let .record(rowPart) = row["parts"]?.asList?.first else { return XCTFail("Expected row part") }
        XCTAssertEqual(rowPart.shape.keys, ["s", "x", "y"])
        XCTAssertEqual(rowPart["x"], .double(14))
        XCTAssertEqual(rowPart["y"], .double(20))

        guard case let .record(rowMark) = row["marks"]?.asList?.first else { return XCTFail("Expected row mark") }
        XCTAssertEqual(rowMark.shape.keys, ["h", "n", "w", "x", "y"])
        XCTAssertEqual(rowMark["w"], .double(10))
        XCTAssertEqual(rowMark["h"], .double(10))

        guard case let .record(rowMedia) = row["media"]?.asList?.first else { return XCTFail("Expected row media") }
        XCTAssertEqual(rowMedia.shape.keys, ["h", "s", "w", "x", "y"])
        XCTAssertEqual(rowMedia["s"], .string("\(ChatLoomDrawnSticker.mediaSourcePrefix)11"))

        guard case let .record(boxRecord) = row["boxes"]?.asList?.first else { return XCTFail("Expected box record") }
        XCTAssertEqual(boxRecord.shape.keys, ["bh", "bi", "bw", "bx", "by", "c", "h", "ic", "ih", "ir", "iw", "ix", "iy", "marks", "media", "o", "parts", "r", "sh", "thumbs", "under", "vt", "w", "x", "y"])
        XCTAssertEqual(boxRecord["o"], .string(ChatLoomTextBubble.color(.red)))
        XCTAssertEqual(boxRecord["ic"], .string(ChatLoomTextBubble.color(.green)))

        guard case let .record(shimmerRecord) = boxRecord["sh"]?.asList?.first else { return XCTFail("Expected shimmer record") }
        XCTAssertEqual(shimmerRecord.shape.keys, ["a", "b", "h", "n", "w", "x", "y"])
        XCTAssertEqual(shimmerRecord["x"], .double(4))
        XCTAssertEqual(shimmerRecord["w"], .double(20))

        scope.end(token)
    }

    func testBubbleChromeAndRichElementShapesMatchExpectedFields() throws {
        let mask = try makeImage(gray: 0.7)
        let body = makeText("Hello")
        let time = makeText("10:00")
        var bubble = ChatLoomTextBubble(
            backdrop: ChatLoomBubbleBackdrop(frame: CGRect(x: 20, y: 4, width: 120, height: 44), fill: mask, mask: mask, slice: "slice 10 10 10 10", assetScale: 2),
            body: .init(body, drawingSize: body.layoutSize, origin: CGPoint(x: 28, y: 8)),
            time: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: 94, y: 26)),
            edit: nil,
            state: nil,
            read: nil
        )
        bubble.extras.marks = [.init(image: try makeImage(gray: 0.3), frame: CGRect(x: 120, y: 28, width: 12, height: 10))]
        bubble.extras.boxes = [.init(frame: CGRect(x: 28, y: 6, width: 90, height: 22), color: .systemBlue, radius: 4, bar: .init(image: try makeImage(gray: 0.4), frame: CGRect(x: 0, y: 0, width: 3, height: 22)))]
        bubble.extras.media = [(source: "chatmedia:1", frame: CGRect(x: 30, y: 8, width: 16, height: 16))]

        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        let token = NSObject()
        scope.begin(token, key: 3, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(bubble))
        let registered = try XCTUnwrap(scope.registration(for: 3))
        guard case let .record(record) = registered.value else { return XCTFail("Expected bubble record") }
        guard case let .record(mark) = record["marks"]?.asList?.first else { return XCTFail("Expected bubble mark") }
        XCTAssertEqual(mark.shape.keys, ["h", "n", "w", "x", "y"])
        XCTAssertEqual(mark["x"], .double(120))
        guard case let .record(box) = record["boxes"]?.asList?.first else { return XCTFail("Expected bubble box") }
        XCTAssertEqual(box.shape.keys, ["bh", "bi", "bw", "bx", "by", "c", "h", "r", "w", "x", "y"])
        XCTAssertEqual(box["bw"], .double(3))
        guard case let .record(media) = record["media"]?.asList?.first else { return XCTFail("Expected bubble media") }
        XCTAssertEqual(media.shape.keys, ["h", "s", "w", "x", "y"])
        XCTAssertEqual(media["s"], .string("chatmedia:1"))
        scope.end(token)

        let radial = ChatLoomDrawnRichMediaStatus.radial(
            "r1",
            .init(state: "fetching", progress: 0.4, icon: nil, iconOffset: 2),
            frame: CGRect(x: 5, y: 6, width: 40, height: 40),
            background: .black,
            foreground: .white,
            cutout: true
        )
        guard case let .record(radialValue) = radial.value(imageName: nil, key: 9) else { return XCTFail("Expected radial value") }
        XCTAssertEqual(radialValue["p"], .double(0.4))
        XCTAssertEqual(radialValue["io"], .double(2))
        XCTAssertEqual(radialValue["cut"], .bool(true))
        XCTAssertEqual(radialValue["bg"], .string(ChatLoomTextBubble.color(.black)))
        XCTAssertEqual(radialValue["fg"], .string(ChatLoomTextBubble.color(.white)))
        XCTAssertEqual(radialValue["x"], .double(5))
        XCTAssertEqual(radialValue["w"], .double(40))
    }

    func testSharedDrawnRecordBuildersProducePreInternedSortedShapes() throws {
        XCTAssertEqual(ChatLoomDrawnRecord.number(12.5), .double(12.5))
        XCTAssertEqual(ChatLoomDrawnRecord.color(NSColor.systemBlue), .string(ChatLoomTextBubble.color(.systemBlue)))
        XCTAssertEqual(ChatLoomDrawnRecord.color(nil as NSColor?), .null)

        guard case let .record(mark) = ChatLoomDrawnRecord.mark("m1", frame: CGRect(x: 1, y: 2, width: 3, height: 4)) else {
            return XCTFail("Expected mark record")
        }
        XCTAssertTrue(mark.shape === ChatLoomDrawnRecord.markShape)
        XCTAssertEqual(mark.shape.keys, ["h", "n", "w", "x", "y"])
        XCTAssertEqual(mark["n"], .string("m1"))
        XCTAssertEqual(mark["x"], .double(1))
        XCTAssertEqual(mark["y"], .double(2))
        XCTAssertEqual(mark["w"], .double(3))
        XCTAssertEqual(mark["h"], .double(4))

        guard case let .record(media) = ChatLoomDrawnRecord.media("src:1", frame: CGRect(x: 5, y: 6, width: 7, height: 8)) else {
            return XCTFail("Expected media record")
        }
        XCTAssertTrue(media.shape === ChatLoomDrawnRecord.mediaShape)
        XCTAssertEqual(media.shape.keys, ["h", "s", "w", "x", "y"])
        XCTAssertEqual(media["s"], .string("src:1"))
        XCTAssertEqual(media["w"], .double(7))

        guard case let .record(part) = ChatLoomDrawnRecord.part(.int(42), origin: CGPoint(x: 9, y: 10)) else {
            return XCTFail("Expected part record")
        }
        XCTAssertTrue(part.shape === ChatLoomDrawnRecord.partShape)
        XCTAssertEqual(part.shape.keys, ["s", "x", "y"])
        XCTAssertEqual(part["s"], .int(42))
        XCTAssertEqual(part["x"], .double(9))
        XCTAssertEqual(part["y"], .double(10))

        guard case let .record(box) = ChatLoomDrawnRecord.box(
            frame: CGRect(x: 10, y: 20, width: 100, height: 30),
            color: .white,
            radius: 6,
            barName: .string("bar"),
            barFrame: CGRect(x: 0, y: 1, width: 3, height: 28)
        ) else {
            return XCTFail("Expected box record")
        }
        XCTAssertTrue(box.shape === ChatLoomDrawnRecord.boxShape)
        XCTAssertEqual(box.shape.keys, ["bh", "bi", "bw", "bx", "by", "c", "h", "r", "w", "x", "y"])
        XCTAssertEqual(box["bi"], .string("bar"))
        XCTAssertEqual(box["bw"], .double(3))
        XCTAssertEqual(box["r"], .double(6))
        XCTAssertEqual(box["c"], .string(ChatLoomTextBubble.color(.white)))

        guard case let .record(rectRec) = ChatLoomDrawnRecord.rect(CGRect(x: 1, y: 2, width: 3, height: 4)) else {
            return XCTFail("Expected rect record")
        }
        XCTAssertTrue(rectRec.shape === ChatLoomDrawnRecord.rectShape)
        XCTAssertEqual(rectRec.shape.keys, ["h", "w", "x", "y"])
        XCTAssertEqual(rectRec["x"], .double(1))
        XCTAssertEqual(rectRec["h"], .double(4))

        guard case let .record(coloredRec) = ChatLoomDrawnRecord.coloredRect(CGRect(x: 2, y: 3, width: 4, height: 5), color: .red) else {
            return XCTFail("Expected colored rect record")
        }
        XCTAssertTrue(coloredRec.shape === ChatLoomDrawnRecord.coloredRectShape)
        XCTAssertEqual(coloredRec.shape.keys, ["c", "h", "w", "x", "y"])
        XCTAssertEqual(coloredRec["c"], .string(ChatLoomTextBubble.color(.red)))

        let img = try makeImage(gray: 0.6)
        let bd = ChatLoomBubbleBackdrop(frame: CGRect(x: 5, y: 6, width: 70, height: 80), fill: img, mask: img, slice: "1 2 3 4", assetScale: 2)
        guard case let .record(bdRec) = ChatLoomDrawnRecord.backdrop(bd, fill: "f0", mask: "m0", direct: true, fillMode: "stretch") else {
            return XCTFail("Expected backdrop record")
        }
        XCTAssertTrue(bdRec.shape === ChatLoomDrawnRecord.backdropShape)
        XCTAssertEqual(bdRec.shape.keys, ["assetScale", "direct", "fill", "fm", "h", "mask", "slice", "w", "x", "y"])
        XCTAssertEqual(bdRec["direct"], .bool(true))
        XCTAssertEqual(bdRec["fill"], .string("f0"))
        XCTAssertEqual(bdRec["w"], .double(70))
    }

    func testValidRectAndMeasuredLayoutEdgeCases() {
        let positive = CGRect(x: 1, y: 2, width: 10, height: 20)
        let zeroWidth = CGRect(x: 1, y: 2, width: 0, height: 20)
        let zeroHeight = CGRect(x: 1, y: 2, width: 10, height: 0)
        let negative = CGRect(x: 1, y: 2, width: -5, height: 20)
        let nullRect = CGRect.null
        let nanRect = CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)
        let infRect = CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 10)

        XCTAssertTrue(ChatLoomTextBubble.valid(positive))
        XCTAssertFalse(ChatLoomTextBubble.valid(zeroWidth))
        XCTAssertFalse(ChatLoomTextBubble.valid(zeroHeight))
        XCTAssertTrue(ChatLoomTextBubble.valid(negative))
        XCTAssertFalse(ChatLoomTextBubble.valid(nullRect))
        XCTAssertFalse(ChatLoomTextBubble.valid(nanRect))
        XCTAssertFalse(ChatLoomTextBubble.valid(infRect))

        XCTAssertTrue(ChatLoomDrawnHostText.valid(positive))
        XCTAssertTrue(ChatLoomDrawnHostText.valid(zeroWidth))
        XCTAssertTrue(ChatLoomDrawnHostText.valid(zeroHeight))
        XCTAssertTrue(ChatLoomDrawnHostText.valid(negative))
        XCTAssertFalse(ChatLoomDrawnHostText.valid(nullRect))
        XCTAssertFalse(ChatLoomDrawnHostText.valid(nanRect))
        XCTAssertFalse(ChatLoomDrawnHostText.valid(infRect))

        let measured = makeText("Service label")
        XCTAssertEqual(ChatLoomDrawnService.measured(measured), measured.layoutSize)
        XCTAssertEqual(ChatLoomDrawnCard.measured(measured), measured.layoutSize)

        let empty = TextViewLayout(NSAttributedString(string: ""))
        empty.measure(width: 200)
        XCTAssertNil(ChatLoomDrawnService.measured(empty))
        XCTAssertNil(ChatLoomDrawnCard.measured(empty))
    }

    func testVisualAudioServiceChromeAndBubbleAuxiliaryRecordShapes() throws {
        let mask = try makeImage(gray: 0.7)
        let icon = try makeImage(gray: 0.4)
        let backdrop = ChatLoomBubbleBackdrop(
            frame: CGRect(x: 10, y: 6, width: 220, height: 140),
            fill: mask,
            mask: mask,
            slice: "12 12 12 12",
            assetScale: 2
        )
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 101)
        let file = TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 55),
            partialReference: nil,
            resource: LocalFileMediaResource(fileId: 55),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "audio/ogg",
            size: nil,
            attributes: [.Audio(isVoice: true, duration: 12, title: nil, performer: nil, waveform: nil)],
            alternativeRepresentations: []
        )
        let message = Message(
            stableId: 101,
            stableVersion: 0,
            id: messageId,
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: 1000,
            flags: [],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "Caption",
            attributes: [],
            media: [file],
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )

        let caption = makeText("Caption")
        let badgeText = makeText("1.2 MB")
        let countdown = ChatLoomVisualBubble.Countdown(
            frame: CGRect(x: 4, y: 5, width: 24, height: 24),
            background: .black,
            foreground: .white,
            border: 2,
            fraction: 0.75,
            duration: 15
        )
        let transform = TransformImageArguments(corners: ImageCorners(), imageSize: CGSize(width: 100, height: 100), boundingSize: CGSize(width: 100, height: 100), intrinsicInsets: NSEdgeInsets())
        let stillImage = ChatLoomVisualBubble.Image(name: "chatvisual:still", media: file, arguments: transform, positionFlags: nil, signal: { _ in .complete() }, rowScoped: true)
        let richImage = ChatLoomVisualBubble.Image(name: "chatvisual:rich", media: file, arguments: transform, positionFlags: nil, signal: { _ in .complete() }, rowScoped: false)

        var richCell = ChatLoomVisualBubble.Cell(
            frame: CGRect(x: 12, y: 14, width: 100, height: 80),
            image: richImage,
            imageFrame: CGRect(x: 0, y: 0, width: 100, height: 80),
            clip: [4, 4, 8, 8],
            protected: true,
            spoiler: false,
            pin: .init(image: icon, frame: CGRect(x: 2, y: 2, width: 12, height: 12)),
            progress: .init(state: "fetching", value: 0.5),
            diameter: 40,
            message: messageId
        )
        richCell.player = .init(source: "chatvideo:1", frame: CGRect(x: 0, y: 0, width: 100, height: 80))
        richCell.accessory = .init(
            frame: CGRect(x: 8, y: 8, width: 70, height: 22),
            radius: 11,
            blur: true,
            color: .black,
            text: badgeText,
            textOrigin: CGPoint(x: 24, y: 4),
            download: .init(image: icon, frame: CGRect(x: 4, y: 4, width: 14, height: 14)),
            downloadFrame: CGRect(x: 4, y: 4, width: 14, height: 14),
            ring: CGRect(x: 4, y: 4, width: 14, height: 14),
            ringValue: 0.3,
            buffering: CGRect(x: 6, y: 6, width: 10, height: 10)
        )
        richCell.sensitive = .init(
            frame: CGRect(x: 16, y: 24, width: 68, height: 30),
            icon: .init(image: icon, frame: CGRect(x: 6, y: 7, width: 16, height: 16)),
            text: badgeText,
            textOrigin: CGPoint(x: 26, y: 8)
        )
        richCell.live = .init(source: "chatlive:1", frame: CGRect(x: 0, y: 0, width: 100, height: 80))
        richCell.countdown = countdown
        richCell.countdownOuter = 3
        richCell.progressIcon = icon

        let stillCell = ChatLoomVisualBubble.Cell(
            frame: CGRect(x: 118, y: 14, width: 80, height: 80),
            image: stillImage,
            imageFrame: CGRect(x: 0, y: 0, width: 80, height: 80),
            clip: [0, 0, 0, 0],
            protected: false,
            spoiler: false,
            pin: nil,
            progress: nil,
            diameter: 40,
            message: messageId
        )

        var visual = ChatLoomVisualBubble(kind: .album, backdrop: backdrop, bubbleFrame: backdrop.frame)
        visual.cells = [stillCell, richCell]
        visual.pill = .init(frame: CGRect(x: 150, y: 110, width: 52, height: 18), blur: true, color: .black)
        visual.plates = [.init(frame: CGRect(x: 16, y: 98, width: 120, height: 24), radius: 8, ultra: true, color: .white)]
        visual.timers = [(countdown: countdown, outer: 4)]
        visual.extras.parts = [.init(suffix: "cap", text: .init(caption, drawingSize: caption.layoutSize, origin: CGPoint(x: 14, y: 100)))]
        visual.extras.marks = [.init(image: icon, frame: CGRect(x: 180, y: 112, width: 10, height: 10))]
        visual.extras.boxes = [.init(frame: CGRect(x: 14, y: 96, width: 100, height: 20), color: .systemBlue, radius: 4, bar: nil)]

        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        let visualToken = NSObject()
        scope.begin(visualToken, key: 21, revision: 1, palette: LoomTheme.light.identity, candidate: .visual(visual))
        let visualRegistered = try XCTUnwrap(scope.registration(for: 21))
        guard case let .record(visualRow) = visualRegistered.value else { return XCTFail("Expected visual row record") }
        XCTAssertEqual(visualRow.shape.keys, ["bd", "boxes", "cells", "chrome", "kind", "marks", "mk", "mkt", "parts", "pill", "plates", "timers", "vm", "widget"])
        XCTAssertEqual(visualRow["vm"], .bool(true))
        XCTAssertEqual(visualRow["kind"], .string("album"))

        guard case let .record(bd) = visualRow["bd"] else { return XCTFail("Expected visual backdrop") }
        XCTAssertEqual(bd.shape.keys, ["assetScale", "direct", "fill", "fm", "h", "mask", "slice", "w", "x", "y"])
        XCTAssertEqual(bd["w"], .double(220))

        guard case let .record(pill) = visualRow["pill"] else { return XCTFail("Expected visual pill") }
        XCTAssertEqual(pill.shape.keys, ["blur", "c", "h", "r", "w", "x", "y"])
        XCTAssertEqual(pill["r"], .double(9))

        guard case let .record(plate) = visualRow["plates"]?.asList?.first else { return XCTFail("Expected visual plate") }
        XCTAssertEqual(plate.shape.keys, ["c", "h", "r", "ultra", "w", "x", "y"])
        XCTAssertEqual(plate["ultra"], .bool(true))

        guard case let .record(timer) = visualRow["timers"]?.asList?.first else { return XCTFail("Expected visual timer") }
        XCTAssertEqual(timer.shape.keys, ["bg", "bw", "d", "f", "fg", "lw", "po", "pw", "w", "x", "y"])
        XCTAssertEqual(timer["d"], .double(15))

        guard case let .record(vPart) = visualRow["parts"]?.asList?.first else { return XCTFail("Expected visual part") }
        XCTAssertEqual(vPart.shape.keys, ["f", "immediate", "k", "s", "x", "y"])
        XCTAssertEqual(vPart["f"], .null)
        XCTAssertEqual(vPart["k"], .string("cap"))

        let visualCells = try XCTUnwrap(visualRow["cells"]?.asList)
        XCTAssertEqual(visualCells.count, 2)
        guard case let .record(stillRec) = visualCells[0] else { return XCTFail("Expected still cell") }
        XCTAssertEqual(stillRec.shape.keys, ["h", "img", "k", "still", "w", "x", "y"])
        XCTAssertEqual(stillRec["still"], .bool(true))

        guard case let .record(richRec) = visualCells[1] else { return XCTFail("Expected rich cell") }
        XCTAssertEqual(richRec.shape.keys, ["acc", "bl", "br", "h", "ih", "img", "iw", "ix", "iy", "k", "live", "pb", "pc", "pd", "pi", "pin", "player", "pp", "protectedImage", "ps", "px", "py", "sens", "sp", "tl", "tm", "tr", "w", "x", "y"])
        guard case let .record(accRec) = richRec["acc"] else { return XCTFail("Expected accessory record") }
        XCTAssertEqual(accRec.shape.keys, ["bf", "blur", "bx", "by", "c", "dh", "di", "digits", "dw", "dx", "dy", "h", "r", "ring", "rp", "rx", "ry", "w", "x", "y"])
        guard case let .record(sensRec) = richRec["sens"] else { return XCTFail("Expected sensitive record") }
        XCTAssertEqual(sensRec.shape.keys, ["h", "ih", "iw", "ix", "iy", "n", "w", "x", "y"])
        scope.end(visualToken)

        var audio = ChatLoomDrawnAudio(
            kind: .voice,
            item: nil,
            message: message,
            file: file,
            live: nil,
            messageId: messageId,
            stableId: 101,
            backdrop: backdrop,
            fillMode: ChatLoomTextBubble.stretchFill,
            content: CGRect(x: 14, y: 12, width: 180, height: 36)
        )
        audio.families = .voice
        audio.entries = [.init(suffix: "dur", text: .init(badgeText, drawingSize: badgeText.layoutSize, origin: CGPoint(x: 60, y: 24)), placed: true, shimmer: true)]
        audio.marks = [.init(image: icon, frame: CGRect(x: 160, y: 26, width: 10, height: 10))]
        audio.boxes = [.init(frame: CGRect(x: 20, y: 10, width: 140, height: 22), color: .white, radius: 6, bar: nil)]
        audio.blurredBoxes = [0]
        audio.body = ["kind": .string("voice")]

        let audioToken = NSObject()
        scope.begin(audioToken, key: 22, revision: 1, palette: LoomTheme.light.identity, candidate: .audio(audio))
        let audioRegistered = try XCTUnwrap(scope.registration(for: 22))
        guard case let .record(audioRow) = audioRegistered.value else { return XCTFail("Expected audio row record") }
        XCTAssertEqual(audioRow.shape.keys, ["audio", "boxes", "bubble", "marks", "texts"])
        guard case let .record(audioBubble) = audioRow["bubble"] else { return XCTFail("Expected audio bubble") }
        XCTAssertEqual(audioBubble.shape.keys, ["assetScale", "direct", "fill", "fm", "h", "mask", "slice", "w", "x", "y"])
        guard case let .record(audioText) = audioRow["texts"]?.asList?.first else { return XCTFail("Expected audio text") }
        XCTAssertEqual(audioText.shape.keys, ["f", "k", "s", "sh", "x", "y"])
        XCTAssertEqual(audioText["f"], .null)
        XCTAssertEqual(audioText["sh"], .bool(true))
        guard case let .record(audioBox) = audioRow["boxes"]?.asList?.first else { return XCTFail("Expected audio box") }
        XCTAssertEqual(audioBox.shape.keys, ["bh", "bi", "bl", "bw", "bx", "by", "c", "h", "r", "w", "x", "y"])
        XCTAssertEqual(audioBox["bl"], .bool(true))
        scope.end(audioToken)

        var service = ChatLoomDrawnService(kind: .date)
        service.layers = [
            .fill(CGRect(x: 40, y: 4, width: 80, height: 22), .black, radius: 11),
            .text("t", caption, CGPoint(x: 52, y: 8))
        ]
        let serviceToken = NSObject()
        scope.begin(serviceToken, key: 23, revision: 1, palette: LoomTheme.light.identity, candidate: .service(service))
        let serviceRegistered = try XCTUnwrap(scope.registration(for: 23))
        guard case let .record(serviceRow) = serviceRegistered.value else { return XCTFail("Expected service row record") }
        XCTAssertEqual(serviceRow.shape.keys, ["kind", "layers", "svc"])
        XCTAssertEqual(serviceRow["svc"], .bool(true))
        guard case let .record(serviceLayer) = serviceRow["layers"]?.asList?.first else { return XCTFail("Expected service layer") }
        XCTAssertEqual(serviceLayer.shape.keys, ["an", "ap", "c", "h", "k", "ls", "m", "mat", "mh", "mw", "o", "ps", "r", "s", "t", "w", "x", "y"])
        XCTAssertEqual(serviceLayer["t"], .string("fill"))
        scope.end(serviceToken)

        var chrome = ChatLoomDrawnRowChrome()
        let user = TelegramUser(
            id: peerId,
            accessHash: nil,
            firstName: "Alice",
            lastName: nil,
            username: nil,
            phone: nil,
            photo: [],
            botInfo: nil,
            restrictionInfo: nil,
            flags: [],
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: nil
        )
        chrome.avatars = [.init(peer: user, message: nil, name: "peer:42", frame: CGRect(x: 8, y: 8, width: 36, height: 36), border: 1, borderColor: .white)]
        chrome.counter = .init(text: "5", origin: CGPoint(x: 20, y: 30), color: .white, size: 11)
        chrome.parts = [
            .init(suffix: "fct", text: .init(caption, drawingSize: caption.layoutSize, origin: CGPoint(x: 16, y: 12))),
            .init(suffix: "fcx", text: .init(caption, drawingSize: caption.layoutSize, origin: CGPoint(x: 16, y: 28))),
            .init(suffix: "sa0", text: .init(badgeText, drawingSize: badgeText.layoutSize, origin: CGPoint(x: 210, y: 20)))
        ]
        chrome.factCheck = .init(
            frame: CGRect(x: 10, y: 10, width: 180, height: 60),
            color: .systemYellow,
            bar: icon,
            barSize: CGSize(width: 3, height: 60),
            what: CGRect(x: 100, y: 2, width: 60, height: 14),
            whatColor: .systemGray,
            textOrigin: CGPoint(x: 6, y: 18),
            textSize: CGSize(width: 160, height: 24),
            mask: icon,
            separator: CGRect(x: 6, y: 44, width: 168, height: 1),
            separatorColor: .gray,
            arrow: .init(image: icon, frame: CGRect(x: 164, y: 46, width: 10, height: 10)),
            revealed: false
        )
        chrome.sideAction = .init(
            frame: CGRect(x: 200, y: 10, width: 44, height: 60),
            segments: [.init(icon: icon, iconFrame: CGRect(x: 14, y: 8, width: 16, height: 16), spinner: CGRect(x: 12, y: 6, width: 20, height: 20), color: .systemBlue)],
            dividers: [CGRect(x: 4, y: 30, width: 36, height: 1)],
            dividerColor: .white
        )
        let spans: [Value] = [.int(1), .int(2), .int(3)]
        let imageNames = chrome.pictures.indices.map { "img\($0)" }
        guard case let .record(chromeVal) = chrome.value(key: 7, spans: spans, names: imageNames[...]) else {
            return XCTFail("Expected chrome record")
        }
        guard case let .record(avatarRec) = chromeVal["av"]?.asList?.first else { return XCTFail("Expected avatar record") }
        XCTAssertEqual(avatarRec.shape.keys, ["bc", "bw", "h", "n", "p", "w", "x", "y"])
        XCTAssertEqual(avatarRec["p"], .string("\(peerId.toInt64())"))

        guard case let .record(counterRec) = chromeVal["cm"] else { return XCTFail("Expected counter record") }
        XCTAssertEqual(counterRec.shape.keys, ["c", "s", "t", "x", "y"])
        XCTAssertEqual(counterRec["t"], .string("5"))

        guard case let .record(factRec) = chromeVal["fc"] else { return XCTFail("Expected fact check record") }
        XCTAssertEqual(factRec.shape.keys, ["ar", "bh", "bi", "bw", "c", "cl", "h", "q", "r", "sep", "t", "tx", "w", "wb", "x", "y"])
        guard case let .record(factTx) = factRec["tx"] else { return XCTFail("Expected fact check text record") }
        XCTAssertEqual(factTx.shape.keys, ["ch", "cw", "m", "mh", "mw", "s", "x", "y"])
        guard case let .record(factWb) = factRec["wb"] else { return XCTFail("Expected fact check wb record") }
        XCTAssertEqual(factWb.shape.keys, ["c", "h", "w", "x", "y"])
        guard case let .record(factSep) = factRec["sep"] else { return XCTFail("Expected fact check sep record") }
        XCTAssertEqual(factSep.shape.keys, ["c", "h", "w", "x", "y"])
        guard case let .record(factAr) = factRec["ar"] else { return XCTFail("Expected fact check arrow record") }
        XCTAssertEqual(factAr.shape.keys, ["h", "n", "w", "x", "y"])

        guard case let .record(sideRec) = chromeVal["side"] else { return XCTFail("Expected side action record") }
        XCTAssertEqual(sideRec.shape.keys, ["divs", "h", "segs", "w", "x", "y"])
        guard case let .record(segRec) = sideRec["segs"]?.asList?.first else { return XCTFail("Expected side segment record") }
        XCTAssertEqual(segRec.shape.keys, ["c", "i", "ih", "iw", "ix", "iy", "s", "sp", "tx", "ty"])
        guard case let .record(spRec) = segRec["sp"] else { return XCTFail("Expected spinner rect record") }
        XCTAssertEqual(spRec.shape.keys, ["h", "w", "x", "y"])
        guard case let .record(divRec) = sideRec["divs"]?.asList?.first else { return XCTFail("Expected divider record") }
        XCTAssertEqual(divRec.shape.keys, ["c", "h", "w", "x", "y"])

        guard case let .record(dots) = ChatLoomDrawnTypingDots.value(frame: CGRect(x: 3, y: 4, width: 18, height: 18), color: .white, start: 1.25) else {
            return XCTFail("Expected typing dots record")
        }
        XCTAssertEqual(dots.shape.keys, ["color", "h", "start", "w", "x", "y"])
        XCTAssertEqual(dots["start"], .double(1.25))

        var morphBubble = ChatLoomTextBubble(
            backdrop: backdrop,
            body: .init(caption, drawingSize: caption.layoutSize, origin: CGPoint(x: 12, y: 8)),
            time: .init(badgeText, drawingSize: badgeText.layoutSize, origin: CGPoint(x: 90, y: 24)),
            edit: nil,
            state: nil,
            read: nil
        )
        morphBubble.extras.parts = [.init(suffix: "ptv", text: .init(badgeText, drawingSize: badgeText.layoutSize, origin: CGPoint(x: 12, y: 24)), morph: true)]
        morphBubble.extras.shimmer = .init(image: icon, frame: CGRect(x: 12, y: 8, width: 80, height: 16))
        let bubbleToken = NSObject()
        scope.begin(bubbleToken, key: 24, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(morphBubble))
        let bubbleRegistered = try XCTUnwrap(scope.registration(for: 24))
        guard case let .record(bubbleRow) = bubbleRegistered.value else { return XCTFail("Expected morph bubble record") }
        guard case let .record(morphPart) = bubbleRow["parts"]?.asList?.first,
              case let .record(morphFlags) = morphPart["f"] else { return XCTFail("Expected morph part flags") }
        XCTAssertEqual(morphFlags.shape.keys, ["mf"])
        XCTAssertEqual(morphFlags["mf"], .string("ptv"))
        guard case let .record(shimmerRec) = bubbleRow["shimmer"] else { return XCTFail("Expected shimmer record") }
        XCTAssertEqual(shimmerRec.shape.keys, ["c", "h", "i", "n", "sh", "w", "x", "y"])
        XCTAssertEqual(shimmerRec["i"], .string("textShimmer"))
        scope.end(bubbleToken)
    }
}

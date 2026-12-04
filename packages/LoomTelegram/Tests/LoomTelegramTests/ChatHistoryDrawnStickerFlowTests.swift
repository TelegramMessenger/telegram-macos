import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryDrawnStickerFlowTests: XCTestCase {
    private func drawnDocument() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn")
        let source = try String(contentsOf: file.appendingPathExtension("loom"), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                                modules: LoomModules.fileResolver(root: file.deletingLastPathComponent()))
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: file.appendingPathExtension("loomb"), profile: .telegram))
        return document
    }

    private func span(_ part: String) -> Value {
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(19), "text": .string(part)])])
    }

    private func part(_ name: String, x: Double, y: Double) -> Value {
        .record(["s": span(name), "x": .double(x), "y": .double(y)])
    }

    private func mark(_ name: String, x: Double, y: Double) -> Value {
        .record(["h": .double(7), "n": .string(name), "w": .double(9), "x": .double(x), "y": .double(y)])
    }

    private func media(_ source: String, x: Double, y: Double, w: Double, h: Double) -> Value {
        .record(["h": .double(h), "s": .string(source), "w": .double(w), "x": .double(x), "y": .double(y)])
    }

    private func pill(blur: Bool) -> Value {
        .record([
            "blur": .bool(blur), "c": .string("#00000033"), "h": .double(18), "id": .string("sp3"),
            "marks": .list([mark("sent", x: 140, y: 162)]), "ox": .double(300), "oy": .double(4),
            "parts": .list([part("d", x: 112, y: 160)]), "r": .double(9), "w": .double(52),
            "wh": .double(180), "ww": .double(180), "x": .double(106), "y": .double(158)
        ])
    }

    private func box(inner: Bool) -> Value {
        .record([
            "bh": .double(40), "bi": .string("bar"), "bw": .double(3), "bx": .double(0), "by": .double(0),
            "c": .string("#ffffffff"), "h": .double(40), "ic": inner ? .string("#ffffffff") : .null,
            "ih": .double(24), "ir": .double(5), "iw": .double(60), "ix": .double(5), "iy": .double(0),
            "marks": .list([mark("quote", x: 106, y: 2)]),
            "media": .list([media("chatreplypattern:3", x: 0, y: 0, w: 120, h: 40), media("chatemoji:3:g", x: 89, y: 5, w: 20, h: 20)]),
            "o": .string("#3390ec1a"), "parts": .list([part("rh", x: 10, y: 4), part("rm", x: 10, y: 20)]),
            "r": .double(5), "sh": .list([.record(["a": .string("#74839133"), "b": .string("#74839159"), "h": .double(16), "n": .string("shimmer"), "w": .double(60), "x": .double(5), "y": .double(19)])]),
            "thumbs": .list([.record(["h": .double(30), "n": .string("thumb"), "r": .double(0), "w": .double(30), "x": .double(8), "y": .double(4)])]),
            "under": .list([media("chatreplystars:3", x: 0, y: 0, w: 120, h: 40)]),
            "vt": .list(inner ? [part("n", x: 10, y: 5)] : []),
            "w": .double(120), "x": .double(174), "y": .double(10)
        ])
    }

    private func sticker(blur: Bool = true, reactions: Bool = false, replyAuthor: Bool = false, shift: Double = 0, listMode: Bool = false) -> Value {
        var list = [media("chatsticker:3", x: 300, y: 4, w: 180, h: 180)]
        if reactions { list.append(media("chatreactions:3", x: 300, y: 188, w: 90, h: 28)) }
        return .record([
            "ax": .double(0.9), "bg": listMode ? .string("#ffffffff") : .null,
            "body": .null, "boxes": .list([box(inner: replyAuthor)]), "bx": .double(0), "by": .double(0), "chrome": .null,
            "emoji": .list([]), "ia": .bool(true), "marks": .list([]), "media": .list(list), "parts": .list([]),
            "pill": listMode ? .null : pill(blur: blur), "sticker": .bool(true), "sx": .double(shift), "under": .list([])
        ])
    }

    private func bigEmoji() -> Value {
        .record([
            "ax": .double(0.1), "bg": .null,
            "body": span("t"), "boxes": .list([]), "bx": .double(320), "by": .double(6), "chrome": .null, "ia": .bool(true), "under": .list([]),
            "emoji": .list([media("chatemoji:3:b0", x: 322, y: 8, w: 44, h: 44), media("chatemoji:3:b2", x: 410, y: 8, w: 44, h: 44)]),
            "marks": .list([]), "media": .list([]), "parts": .list([]),
            "pill": pill(blur: false), "sticker": .bool(true), "sx": .double(0)
        ])
    }

    private func row(_ key: Int, _ height: Double, revision: Int = 1) -> Value {
        .record(["h": .double(height), "k": .int(key), "r": .int(revision)])
    }

    private func runtime(_ payloads: [Int: Value]) throws -> LoomRuntime {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, arguments[0] == .int(3), let revision = arguments[1].asInt else { return .null }
            return payloads[revision] ?? .null
        }
        return LoomRuntime(document: try drawnDocument(), libraries: libraries, trust: .app)
    }

    private func tagged(_ runtime: LoomRuntime, _ rows: [Value]) throws -> [Element] {
        runtime.set("rows", .list(rows))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        return try (0 ..< list.rowCount).map { index in
            let row = try XCTUnwrap(runtime.realize(list, row: index))
            var found: [Element] = []
            row.forEachDescendant { if $0.style.id.hasPrefix("m") { found.append($0) } }
            XCTAssertEqual(found.count, 1)
            return try XCTUnwrap(found.first)
        }
    }

    private func descendants(_ row: Element, _ kind: NodeKind) -> [Element] {
        var result: [Element] = []
        row.forEachDescendant { if $0.kind == kind { result.append($0) } }
        return result
    }

    private func wrapper(_ row: Element) throws -> Element {
        var found: Element?
        row.forEachDescendant { if $0.style.id == "sp3" { found = $0 } }
        return try XCTUnwrap(found)
    }

    func testStickerRowHostsTheStickerAndReactionsAsMediaAndDrawsThePillInItsOwnLayer() throws {
        let runtime = try runtime([1: sticker(reactions: true)])
        let rows = try tagged(runtime, [row(1, 36), row(3, 200)])
        let hosted = try XCTUnwrap(rows.first { $0.style.id == "m1" })
        XCTAssertEqual(hosted.kind, .media)
        let drawn = try XCTUnwrap(rows.first { $0.style.id == "m3" })
        XCTAssertNotEqual(drawn.kind, .media)
        XCTAssertEqual(drawn.style.height, 200)
        let media = descendants(drawn, .media).filter { $0.style.image.hasPrefix("chatsticker") || $0.style.image.hasPrefix("chatreactions") }
        XCTAssertEqual(media.map(\.style.image), ["chatsticker:3", "chatreactions:3"])
        XCTAssertEqual(media.map(\.style.width), [180, 90])
        XCTAssertEqual(media.map(\.style.offsetX), [300, 300])
        XCTAssertEqual(media.map(\.style.offsetY), [4, 188])
        XCTAssertEqual(descendants(drawn, .image).filter { $0.style.image == "thumb" }.map(\.style.width), [30])

        let pill = try wrapper(drawn)
        XCTAssertEqual(pill.style.zIndex, 1)
        XCTAssertEqual(pill.style.width, 180)
        XCTAssertEqual(pill.style.height, 180)
        XCTAssertEqual(pill.style.offsetX, 300)
        XCTAssertEqual(pill.style.offsetY, 4)
        XCTAssertEqual(descendants(pill, .text).map(\.style.spans), [span("d")])
        XCTAssertEqual(descendants(pill, .text).map(\.style.offsetX), [112])
        XCTAssertEqual(descendants(pill, .image).map(\.style.image), ["sent"])
        var backdrops: [Element] = []
        pill.forEachDescendant { if $0.style.backdrop != .null { backdrops.append($0) } }
        XCTAssertEqual(backdrops.count, 1)
        XCTAssertEqual(backdrops.first?.style.corners, .record(["all": .double(9), "curve": .string("continuous")]))
        XCTAssertEqual(backdrops.first?.style.offsetX, 106)

        let texts = descendants(drawn, .text).filter { text in descendants(pill, .text).allSatisfy { $0 !== text } }
        XCTAssertEqual(texts.map(\.style.spans), [span("rh"), span("rm")])
        XCTAssertEqual(texts.map(\.style.offsetX), [10, 10])
        let orderedMedia = descendants(drawn, .media).map(\.style.image)
        XCTAssertEqual(orderedMedia, ["chatsticker:3", "chatreactions:3", "chatreplystars:3", "chatreplypattern:3", "chatemoji:3:g"])
    }

    func testSolidPillAndReplyAuthorBoxSwitchOnTheSameKey() throws {
        let runtime = try runtime([1: sticker(), 2: sticker(blur: false, replyAuthor: true)])
        let blurred = try XCTUnwrap(tagged(runtime, [row(3, 200)]).first)
        var blurCount = 0
        try wrapper(blurred).forEachDescendant { if $0.style.backdrop != .null { blurCount += 1 } }
        XCTAssertEqual(blurCount, 1)
        let solid = try XCTUnwrap(tagged(runtime, [row(3, 200, revision: 2)]).first)
        var solidBackdrops = 0
        try wrapper(solid).forEachDescendant { if $0.style.backdrop != .null { solidBackdrops += 1 } }
        XCTAssertEqual(solidBackdrops, 0)
        var clipped: [Element] = []
        solid.forEachDescendant { if $0.style.clip && $0.style.offsetX == 174 { clipped.append($0) } }
        let reply = try XCTUnwrap(clipped.first)
        XCTAssertEqual(reply.style.corners, .record(["all": .double(5), "curve": .string("continuous")]))
        XCTAssertEqual(descendants(reply, .image).map(\.style.image), ["bar", "thumb", "quote"])
        var rects: [Element] = []
        reply.forEachDescendant { if $0 !== reply, $0.kind != .image, $0.style.background != nil { rects.append($0) } }
        XCTAssertEqual(rects.count, 2)
        XCTAssertEqual(rects.last?.style.offsetX, 5)
        XCTAssertEqual(descendants(reply, .text).map(\.style.spans), [span("rh"), span("rm"), span("n")])
        var masked: [Element] = []
        reply.forEachDescendant { if $0.style.offsetX == 5, $0.style.offsetY == 19 { masked.append($0) } }
        XCTAssertEqual(masked.count, 1)
    }

    func testSelectionShiftAndListModeKeepTheStickerAndDropThePill() throws {
        let runtime = try runtime([1: sticker(shift: -32), 2: sticker(listMode: true)])
        let shifted = try XCTUnwrap(tagged(runtime, [row(3, 200)]).first)
        var shifts: [CGFloat] = []
        shifted.forEachDescendant { if $0.style.offsetX == -32 { shifts.append($0.style.offsetX) } }
        XCTAssertEqual(shifts.count, 1)
        let list = try XCTUnwrap(tagged(runtime, [row(3, 200, revision: 2)]).first)
        var wrappers = 0
        list.forEachDescendant { if $0.style.id == "sp3" { wrappers += 1 } }
        XCTAssertEqual(wrappers, 0)
        XCTAssertTrue(descendants(list, .media).contains { $0.style.image == "chatsticker:3" })
        var backgrounds = 0
        list.forEachDescendant { if $0.kind == .rect, $0.style.background != nil, $0.style.offsetX == 0, $0.style.offsetY == 0 { backgrounds += 1 } }
        XCTAssertGreaterThanOrEqual(backgrounds, 1)
    }

    func testBigEmojiRowDrawsItsBodyAsHostTextWithCustomEmojiPlayers() throws {
        let runtime = try runtime([1: bigEmoji()])
        let drawn = try XCTUnwrap(tagged(runtime, [row(3, 90)]).first)
        XCTAssertEqual(descendants(drawn, .media).map(\.style.image), ["chatemoji:3:b0", "chatemoji:3:b2"])
        XCTAssertEqual(descendants(drawn, .media).map(\.style.offsetX), [322, 410])
        let texts = descendants(drawn, .text)
        XCTAssertEqual(texts.first?.style.spans, span("t"))
        XCTAssertEqual(texts.first?.style.offsetX, 320)
        XCTAssertEqual(texts.first?.style.offsetY, 6)
        XCTAssertEqual(descendants(try wrapper(drawn), .text).map(\.style.spans), [span("d")])
    }
}

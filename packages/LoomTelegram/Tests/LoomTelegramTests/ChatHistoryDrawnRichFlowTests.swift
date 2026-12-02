import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryDrawnRichFlowTests: XCTestCase {
    private func document() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn")
        let directory = file.deletingLastPathComponent()
        let source = try String(contentsOf: file.appendingPathExtension("loom"), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: LoomModules.fileResolver(root: directory))
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: file.appendingPathExtension("loomb"), profile: .telegram))
        return document
    }

    private func span(_ part: String) -> Value {
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(19), "text": .string(part)])])
    }

    private func element(_ kind: String, _ id: String, x: Double, y: Double, w: Double, h: Double, color: String = "#ff000080",
                         radius: Double = 5, corners: (Double, Double, Double, Double)? = nil, name: String = "",
                         mode: String = "stretch", tint: Value = .null, border: (String, Double) = ("#00000000", 0)) -> Value {
        let c = corners ?? (radius, radius, radius, radius)
        let uneven = !(c.0 == c.1 && c.0 == c.2 && c.0 == c.3)
        return .record(LoomRecord([
            "a": .double(1), "bc": .string(border.0), "bl": .double(c.2), "br": .double(c.3), "bw": .double(border.1),
            "c": .string(color), "cl": .bool(tint != .null), "cv": .bool(!uneven), "h": .double(h), "i": .string(id),
            "k": .string(kind), "m": .string(mode), "n": .string(name), "r": .double(uneven ? 0 : c.0), "t": tint,
            "tl": .double(c.0), "tr": .double(c.1), "u": .bool(uneven), "v": .double(0),
            "w": .double(w), "x": .double(x), "y": .double(y)
        ]))
    }

    private func bubble(_ rich: [Value], flags: Value = .null, parts: [Value] = []) -> Value {
        .record([
            "fill": .string("fill"), "mask": .string("mask"), "fm": .string("stretch"),
            "direct": .bool(false), "slice": .string("slice 16 21 15 16"), "assetScale": .double(2),
            "x": .int(31), "y": .int(3), "w": .int(200), "h": .int(90),
            "text": span("t"), "tx": .int(42), "ty": .int(9),
            "time": span("d"), "dx": .int(184), "dy": .int(76),
            "edit": .null, "ex": .int(0), "ey": .int(0),
            "state": .null, "sx": .int(0), "sy": .int(0), "sw": .int(0), "sh": .int(0),
            "read": .null, "rx": .int(0), "ry": .int(0), "rw": .int(0), "rh": .int(0),
            "boxes": .list([]), "parts": .list(parts), "marks": .list([]), "media": .list([]),
            "x5": .list(rich), "tf": flags
        ])
    }

    private func drawnRow(_ payload: Value) throws -> Element {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, arguments[0] == .int(3) else { return .null }
            return payload
        }
        let runtime = LoomRuntime(document: try document(), libraries: libraries, trust: .app)
        runtime.set("rows", .list([.record(["h": .double(140), "k": .int(3), "r": .int(1)])]))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        return try XCTUnwrap(runtime.realize(list, row: 0))
    }

    private func find(_ row: Element, _ id: String) -> Element? {
        var found: Element?
        row.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    func testRowStateUpdatesTheAuctionCountdownAndStatusRingWithoutRebuildingTheRow() throws {
        let label: Value = .record([
            "k": "wpAuctionTime", "i": "wpAuctionTime", "x": 46, "y": 14, "w": 32, "h": 18, "r": 9,
            "c": "#00000080", "title": "1:00", "fs": 11,
        ])
        let ring: Value = .record([
            "k": "rsRadial", "i": "wpStatus", "x": 100, "y": 40, "w": 40, "h": 40,
            "st": "remote", "p": 0, "ic": .null, "io": 0, "cut": false, "bg": "#00000080", "fg": "#ffffffff",
        ])
        let payload = bubble([label, ring])
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        var presentations = 0
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, arguments[0] == .int(3) else { return .null }
            presentations += 1
            return payload
        }
        let runtime = LoomRuntime(document: try document(), libraries: libraries, trust: .app)
        runtime.set("rows", .list([.record(["h": .double(140), "k": .int(3), "r": .int(1)])]))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let row = try XCTUnwrap(runtime.realize(list, row: 0))
        func countdown() throws -> String {
            let pill = try XCTUnwrap(find(row, "wpAuctionTime"))
            var text: Element?
            pill.forEachDescendant { if $0.kind == .text { text = $0 } }
            return try XCTUnwrap(text).style.text
        }
        func status() throws -> Element {
            try XCTUnwrap(find(row, "wpStatus"))
        }
        XCTAssertEqual(try countdown(), "1:00")
        XCTAssertEqual(try status().kind, .radialProgress)
        XCTAssertEqual(try status().style.progress ?? 0, 0)
        let built = presentations

        runtime.set("ticks", .record(["3": .record(["wpAuctionTime": .string("0:59"),
                                                    "wpStatus": .record(["st": .string("fetching"), "p": .double(0.3)])])]))
        _ = runtime.flush()
        XCTAssertEqual(try countdown(), "0:59")
        XCTAssertEqual(try status().style.progress, 0.3)

        runtime.set("ticks", .record(["4": .record(["wpAuctionTime": .string("0:30")])]))
        _ = runtime.flush()
        XCTAssertEqual(try countdown(), "1:00")
        XCTAssertEqual(try status().style.progress ?? 0, 0)
        XCTAssertEqual(presentations, built)
    }

    func testRichElementsKeepKindsFramesAndOrder() throws {
        let row = try drawnRow(bubble([
            element("r", "mk0_0", x: 31, y: 97, w: 98, h: 34, color: "#00000040"),
            element("r", "mk0_1", x: 131, y: 97, w: 100, h: 34, color: "#00000040", corners: (5, 5, 5, 12)),
            element("c", "dot", x: 50, y: 20, w: 16, h: 16, color: "#00000000", border: ("#3390ecff", 1)),
            element("i", "contactAvatar", x: 41, y: 19, w: 40, h: 40, name: "chatrichavatar:token"),
            element("m", "wpVideo", x: 41, y: 60, w: 120, h: 30, name: "chatrich:3:wp:video")
        ]))
        let button = try XCTUnwrap(find(row, "mk0_0"))
        XCTAssertEqual(button.kind, .rect)
        XCTAssertEqual(button.style.offsetX, 31)
        XCTAssertEqual(button.style.offsetY, 97)
        XCTAssertEqual(button.style.width, 98)
        XCTAssertEqual(button.style.height, 34)
        XCTAssertEqual(button.style.corners, .record(["all": .double(5), "curve": .string("continuous")]))

        let outer = try XCTUnwrap(find(row, "mk0_1"))
        XCTAssertEqual(outer.kind, .rect)
        XCTAssertEqual(outer.style.corners, .record(["topLeading": .double(5), "topTrailing": .double(5), "bottomLeading": .double(5), "bottomTrailing": .double(12)]))

        let dot = try XCTUnwrap(find(row, "dot"))
        XCTAssertEqual(dot.kind, .circle)
        XCTAssertEqual(dot.style.borderWidth, 1)

        let avatar = try XCTUnwrap(find(row, "contactAvatar"))
        XCTAssertEqual(avatar.kind, .image)
        XCTAssertEqual(avatar.style.image, "chatrichavatar:token")
        XCTAssertEqual(avatar.style.width, 40)

        let video = try XCTUnwrap(find(row, "wpVideo"))
        XCTAssertEqual(video.kind, .media)
        XCTAssertEqual(video.style.image, "chatrich:3:wp:video")
        XCTAssertEqual(video.style.offsetY, 60)
    }

    func testWebpageLivePhotoUsesThePlayerSlotAndSeparateBadge() throws {
        let row = try drawnRow(bubble([
            element("i", "wpPhoto", x: 40, y: 10, w: 180, h: 100, name: "chatwp:photo"),
            element("m", "wpLive", x: 55, y: 10, w: 150, h: 100, name: "chatrich:3:wp:live.token"),
            element("i", "wpLiveBadge", x: 48, y: 18, w: 30, h: 16, name: "chatwp:badge"),
        ]))
        let photo = try XCTUnwrap(find(row, "wpPhoto"))
        let player = try XCTUnwrap(find(row, "wpLive"))
        let badge = try XCTUnwrap(find(row, "wpLiveBadge"))
        XCTAssertEqual(photo.kind, .image)
        XCTAssertEqual(player.kind, .media)
        XCTAssertEqual(player.style.image, "chatrich:3:wp:live.token")
        XCTAssertEqual(player.style.offsetX, 55)
        XCTAssertEqual(player.style.width, 150)
        XCTAssertEqual(badge.kind, .image)
        XCTAssertEqual(badge.style.offsetX, 48)
    }

    func testPaidInvoiceDustClipsToPreviewAndCutsOutTheUnlockButton() throws {
        let invoice: Value = .record([
            "k": "invoiceDust", "i": "invoiceDust", "x": 31, "y": 9, "w": 200, "h": 100,
            "tl": 8, "tr": 8, "bl": 4, "br": 8, "c": "#0000004d",
            "buttonX": 53, "buttonY": 34, "buttonWidth": 94, "buttonHeight": 32,
        ])
        let row = try drawnRow(bubble([invoice]))
        let dust = try XCTUnwrap(find(row, "invoiceDust"))
        let button = try XCTUnwrap(find(row, "invoiceButton"))
        XCTAssertTrue(dust.style.clip)
        XCTAssertEqual(dust.style.width, 200)
        XCTAssertEqual(dust.style.height, 100)
        XCTAssertEqual(button.style.offsetX, 53)
        XCTAssertEqual(button.style.offsetY, 34)
        XCTAssertEqual(button.style.width, 94)
        XCTAssertEqual(button.style.height, 32)
        guard case let .record(particles)? = button.layoutParent?.style.particles else {
            return XCTFail("The unlock button must be a child of the dust emitter")
        }
        XCTAssertEqual(particles["style"], "spoiler")
    }

    func testSmoothFlagDrawsHostTextsWithFontSmoothing() throws {
        let smooth = Value.record(["sm": .bool(true)])
        let row = try drawnRow(bubble([], flags: smooth, parts: [
            .record(["s": span("p"), "x": .int(60), "y": .int(30), "f": smooth]),
            .record(["s": span("q"), "x": .int(60), "y": .int(50), "f": .null])
        ]))
        var smoothed: [CGFloat: Bool] = [:]
        row.forEachDescendant { element in
            guard element.kind == .text else { return }
            smoothed[element.style.offsetY] = element.style.smoothFonts
        }
        XCTAssertEqual(smoothed[9], true)
        XCTAssertEqual(smoothed[30], true)
        XCTAssertEqual(smoothed[50], false)
        XCTAssertEqual(smoothed[76], false)
    }

    func testMaterialButtonsUseTheWindowBackdrop() throws {
        let row = try drawnRow(bubble([
            element("r", "mk0_0", x: 31, y: 97, w: 200, h: 34, color: "#00000000", corners: (5, 5, 12, 12), tint: .string("#00000040"))
        ]))
        let button = try XCTUnwrap(find(row, "mk0_0"))
        XCTAssertEqual(button.kind, .rect)
        XCTAssertNotEqual(button.style.backdrop, .null)
    }

    func testRowsWithoutRichElementsDrawNoExtraNodes() throws {
        var record = bubble([])
        if case var .record(fields) = record {
            fields["x5"] = nil
            record = .record(fields)
        }
        let row = try drawnRow(record)
        var media = 0
        row.forEachDescendant { if $0.kind == .media || $0.kind == .rect || $0.kind == .circle { media += 1 } }
        XCTAssertEqual(media, 0)
    }
}

extension ChatHistoryDrawnRichFlowTests {
    private func thinkKeys(repeats: Bool) -> Value {
        .record([
            "ax": .double(0.5), "ay": .double(0.5), "b": .list([]), "bd": .double(0.2), "c": .string("linear"), "d": .double(0.4), "delay": .double(0),
            "m": .list([]), "md": .double(0.2), "ms": .double(0), "mt": .list([]), "o": .list([.double(0), .double(1)]), "ob": .double(1),
            "oc": .string("easeInOut"), "od": .double(0.18), "ot": .list([.double(0), .double(1)]), "rep": .bool(repeats), "s": .list([]),
            "since": .double(0), "t": .list([]), "x": .list([]), "y": .list([])
        ])
    }

    private func thinkGlyph(_ id: String, _ index: Int, x: Double, y: Double, w: Double, h: Double, keys: Value) -> Value {
        .record(["i": .string(id), "pi": .int(index), "x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h), "kf": keys])
    }

    private func thinkAvatar(_ id: String, x: Double, border: Double, keys: Value) -> Value {
        .record(["k": .string("thkAvatar"), "i": .string(id), "n": .string("avatar:\(id)"), "x": .double(x), "y": .double(22),
                 "w": .double(16), "h": .double(16), "bw": .double(border), "bc": .string("#ffffffff"), "kf": keys])
    }

    private func origin(_ element: Element, in container: Element) -> CGPoint {
        var point = CGPoint.zero
        var current: Element? = element
        while let node = current, node !== container {
            if !node.kind.isTransparent {
                point.x += node.style.offsetX
                point.y += node.style.offsetY
            }
            current = node.parent
        }
        return point
    }

    private func leaf(_ element: Element, _ kind: NodeKind) -> Element? {
        if element.kind == kind { return element }
        var found: Element?
        element.forEachDescendant { if found == nil, $0.kind == kind { found = $0 } }
        return found
    }

    func testThinkingGlyphsAndAvatarsKeepTheirFramesOffsetsAndIdsOnRenderedElements() throws {
        let glyphs: [(id: String, x: Double, y: Double, w: Double, h: Double, keys: Value)] = [
            ("thk.g0", 0, 0, 8, 16, thinkKeys(repeats: false)),
            ("thk.s0.0", 12, 1, 9, 15, thinkKeys(repeats: true)),
            ("thk.t", 30, 2, 40, 14, .null)
        ]
        let avatars: [(id: String, x: Double, border: Double, keys: Value)] = [
            ("thinking.avatar.1", 140, 0, .null),
            ("thinking.avatar.2", 150, 1.5, .null),
            ("thinking.avatar.3", 160, 1.5, thinkKeys(repeats: false)),
            ("thinking.avatar.4", 170, 0, thinkKeys(repeats: false))
        ]
        let text: Value = .record([
            "k": .string("thkText"), "i": .string("thinking.text"), "x": .double(40), "y": .double(20), "w": .double(120), "h": .double(16), "a": .double(1),
            "ch": .list(glyphs.enumerated().map { index, g in thinkGlyph(g.id, index, x: g.x, y: g.y, w: g.w, h: g.h, keys: g.keys) })
        ])
        var record = bubble([text] + avatars.map { thinkAvatar($0.id, x: $0.x, border: $0.border, keys: $0.keys) })
        if case var .record(fields) = record {
            fields["x5t"] = .list(glyphs.map { span($0.id) })
            record = .record(fields)
        }
        let row = try drawnRow(record)
        row.forEachDescendant { element in
            guard element.kind.isTransparent else { return }
            XCTAssertEqual(element.style.offsetX, 0)
            XCTAssertEqual(element.style.offsetY, 0)
            XCTAssertNil(element.style.width)
            XCTAssertEqual(element.style.id, "")
        }
        let line = try XCTUnwrap(find(row, "thinking.text"))
        let container = try XCTUnwrap(line.layoutParent)
        for g in glyphs {
            let placed = try XCTUnwrap(find(row, g.id), g.id)
            XCTAssertFalse(placed.kind.isTransparent, g.id)
            XCTAssertEqual(placed.style.offsetX, CGFloat(g.x), g.id)
            XCTAssertEqual(placed.style.offsetY, CGFloat(g.y), g.id)
            if g.keys != .null {
                XCTAssertEqual(placed.style.width, CGFloat(g.w), g.id)
                XCTAssertEqual(placed.style.height, CGFloat(g.h), g.id)
            }
            let glyph = try XCTUnwrap(leaf(placed, .text), g.id)
            XCTAssertEqual(glyph.style.spans, span(g.id))
            XCTAssertEqual(origin(glyph, in: container), CGPoint(x: 40 + g.x, y: 20 + g.y), g.id)
        }
        for a in avatars {
            let placed = try XCTUnwrap(find(row, a.id), a.id)
            XCTAssertFalse(placed.kind.isTransparent, a.id)
            XCTAssertEqual(placed.style.offsetX, CGFloat(a.x), a.id)
            XCTAssertEqual(placed.style.offsetY, 22, a.id)
            XCTAssertEqual(placed.style.width, 16, a.id)
            let image = try XCTUnwrap(leaf(placed, .image), a.id)
            XCTAssertEqual(image.style.image, "avatar:\(a.id)")
            XCTAssertEqual(image.style.borderWidth, CGFloat(a.border), a.id)
            XCTAssertEqual(origin(image, in: container), CGPoint(x: a.x, y: 22), a.id)
        }
    }
}

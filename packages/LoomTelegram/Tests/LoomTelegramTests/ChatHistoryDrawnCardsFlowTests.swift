import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryDrawnCardsFlowTests: XCTestCase {
    private func drawnDocument() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let directory = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let file = directory.appendingPathComponent("chat.history.list.drawn.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                                modules: LoomModules.fileResolver(root: directory), sourceID: file.path)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: directory.appendingPathComponent("chat.history.list.drawn.loomb"), profile: .telegram))
        return document
    }

    private func span(_ part: String) -> Value {
        .list([.record(["host": .string("scope/5.1.\(part)"), "gen": .int(3), "text": .string(part)])])
    }

    private func layer(_ type: String, x: Double, y: Double, w: Double = 0, h: Double = 0, c: Value = .null, r: Double = 0, o: Double = 1,
                       s: Value = .null, items: Value = .null, cw: Double = 0, k: Value = .null, v: Double = 0, kf: Value = .null) -> Value {
        .record([
            "t": .string(type), "x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h), "c": c, "r": .double(r), "o": .double(o),
            "s": s, "m": .null, "mw": .double(0), "mh": .double(0), "fm": .null, "slice": .null, "assetScale": .double(1), "direct": .bool(false),
            "items": items, "cw": .double(cw), "k": k, "v": .double(v), "kf": kf
        ])
    }

    private func group(_ id: String, x: Double, y: Double, w: Double, h: Double, r: Double = 0, clip: Bool = false, appears: Bool = false,
                       kf: Value = .null, layers: [Value]) -> Value {
        .record(["id": .string(id), "x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h), "r": .double(r),
                 "clip": .bool(clip), "a": .bool(appears), "o": .double(1), "kf": kf, "layers": .list(layers)])
    }

    private func card(_ groups: [Value], kind: String) -> Value {
        .record(["card": .bool(true), "kind": .string(kind), "groups": .list(groups)])
    }

    private func row(_ key: Int, _ height: Double, revision: Int = 1) -> Value {
        .record(["h": .double(height), "k": .int(key), "r": .int(revision)])
    }

    private func realize(_ payloads: [Int: Value], rows: [Value]) throws -> [Element] {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, let key = arguments[0].asInt, let revision = arguments[1].asInt else { return .null }
            return payloads[key * 100 + revision] ?? .null
        }
        let runtime = LoomRuntime(document: try drawnDocument(), libraries: libraries, trust: .app)
        runtime.set("rows", .list(rows))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        return try (0 ..< list.rowCount).map { index in
            let row = try XCTUnwrap(runtime.realize(list, row: index))
            var tagged: [Element] = []
            row.forEachDescendant { if $0.style.id.hasPrefix("m") { tagged.append($0) } }
            XCTAssertEqual(tagged.count, 1)
            return try XCTUnwrap(tagged.first)
        }
    }

    private func leaves(_ row: Element) -> [Element] {
        var result: [Element] = []
        row.forEachDescendant { if [.image, .text, .media, .rect].contains($0.kind) { result.append($0) } }
        return result
    }

    func testCommunityCardDrawsServiceTextThenClippedCardWithAvatarMediaAndButton() throws {
        let payload = card([
            group("row", x: 0, y: 0, w: 400, h: 260, layers: [layer("text", x: 120, y: 6, s: span("0"))]),
            group("community", x: 100, y: 25, w: 200, h: 220, r: 20, clip: true, appears: true, layers: [
                layer("fill", x: 0, y: 0, w: 200, h: 220, c: .string("#00000033"), r: 20),
                layer("media", x: 60, y: 10, w: 80, h: 80, s: .string("chatcard:5:avatar.community")),
                layer("text", x: 30, y: 100, s: span("1")),
                layer("fill", x: 70, y: 150, w: 60, h: 30, c: .string("#00000033"), r: 15),
                layer("text", x: 80, y: 157, s: span("2"))
            ])
        ], kind: "community")
        let drawn = try XCTUnwrap(realize([501: payload], rows: [row(5, 260)]).first)
        XCTAssertEqual(drawn.style.id, "m5")
        XCTAssertEqual(drawn.style.height, 260)
        let parts = leaves(drawn)
        XCTAssertEqual(parts.map(\.kind), [.rect, .media, .rect, .text, .text, .text])
        XCTAssertEqual(parts[1].style.image, "chatcard:5:avatar.community")
        XCTAssertEqual(parts[1].style.offsetX, 60)
        XCTAssertEqual(parts[1].style.width, 80)
        XCTAssertEqual(parts.filter { $0.kind == .text }.map(\.style.spans), [span("0"), span("1"), span("2")])
        var clipped = 0
        drawn.forEachDescendant { if $0.style.clip, $0.style.corners == .record(["all": .double(20), "curve": .string("continuous")]) { clipped += 1 } }
        XCTAssertGreaterThanOrEqual(clipped, 1)
    }

    func testBubbleRowsDrawTheMaskedBackdropShimmerAndRadialLayers() throws {
        let payload = card([
            group("row", x: 0, y: 0, w: 400, h: 330, layers: [
                layer("bubble", x: 10, y: 2, w: 200, h: 326, r: 0, s: .string("fill")),
                layer("shimmer", x: 20, y: 8, w: 180, h: 320, c: .string("#80808080"), r: 8),
                layer("radial", x: 30, y: 30, w: 40, h: 40, c: .string("#00000080"), k: .string("#ffffffff"), v: 0.4)
            ])
        ], kind: "loadingStory")
        let drawn = try XCTUnwrap(realize([701: payload], rows: [row(7, 330)]).first)
        let parts = leaves(drawn)
        XCTAssertTrue(parts.contains { $0.kind == .image && $0.style.image == "fill" })
        XCTAssertTrue(parts.contains { $0.kind == .rect && $0.style.width == 180 && $0.style.height == 320 })
    }

    func testChannelStripScrollsHorizontallyWithLeafLayers() throws {
        let tile = [
            layer("media", x: 20, y: 0, w: 60, h: 60, s: .string("chatcard:9:channel.avatar.0")),
            layer("text", x: 24, y: 64, s: span("n0")),
            layer("media", x: 32, y: 47, w: 36, h: 22, s: .string("chatcard:9:channel.pill.0"))
        ]
        let payload = card([
            group("row", x: 0, y: 0, w: 400, h: 160, layers: []),
            group("channels", x: 40, y: 6, w: 320, h: 140, r: 10, clip: true, layers: [
                layer("fill", x: 0, y: 0, w: 320, h: 140, c: .string("#ffffffff"), r: 10),
                layer("strip", x: 0, y: 40, w: 320, h: 100, items: .list(tile), cw: 420)
            ])
        ], kind: "channels")
        let drawn = try XCTUnwrap(realize([901: payload], rows: [row(9, 160)]).first)
        var media: [String] = []
        drawn.forEachDescendant { if $0.kind == .media { media.append($0.style.image) } }
        XCTAssertEqual(media, ["chatcard:9:channel.avatar.0", "chatcard:9:channel.pill.0"])
    }

    func testRowsWithoutTheCardFlagStayHosted() throws {
        let rows = try realize([:], rows: [row(3, 30)])
        XCTAssertEqual(rows.first?.kind, .media)
        XCTAssertEqual(rows.first?.style.image, "chathistory:3")
    }

    private func keyframes(repeats: Bool) -> Value {
        .record([
            "ax": .double(0.5), "ay": .double(0.5), "b": .list([]), "bd": .double(0.2), "c": .string("linear"), "d": .double(0.4), "delay": .double(0),
            "m": .list([]), "md": .double(0.2), "ms": .double(0), "mt": .list([]), "o": .list([.double(0), .double(1)]), "ob": .double(1),
            "oc": .string("easeInOut"), "od": .double(0.18), "ot": .list([.double(0), .double(1)]), "rep": .bool(repeats), "s": .list([]),
            "since": .double(0), "t": .list([]), "x": .list([]), "y": .list([])
        ])
    }

    func testAnimatedLayersAndKeyframedGroupsKeepTheirLeaves() throws {
        let payload = card([
            group("row", x: 0, y: 0, w: 400, h: 40, layers: []),
            group("flow", x: 10, y: 5, w: 300, h: 30, layers: [
                layer("anim", x: 30, y: 4, w: 8, h: 15, items: .list([layer("text", x: 0, y: 0, s: span("w"))]), kf: keyframes(repeats: true))
            ]),
            group("sub.1", x: 60, y: 5, w: 8, h: 15, kf: keyframes(repeats: false), layers: [layer("text", x: 0, y: 0, s: span("9"))])
        ], kind: "activity")
        let drawn = try XCTUnwrap(realize([1101: payload], rows: [row(11, 40)]).first)
        let texts = leaves(drawn).filter { $0.kind == .text }.map(\.style.spans)
        XCTAssertEqual(texts.count, 2)
        XCTAssertEqual(Set(texts.map { "\($0)" }), Set([span("w"), span("9")].map { "\($0)" }))
        var placed: [String: CGPoint] = [:]
        drawn.forEachDescendant { element in
            if element.kind.isTransparent {
                XCTAssertEqual(element.style.offsetX, 0)
                XCTAssertEqual(element.style.offsetY, 0)
            }
            if element.kind == .text, case let .list(parts) = element.style.spans, case let .record(part)? = parts.first,
               case let .string(text)? = part["text"] {
                placed[text] = placedOrigin(element)
            }
        }
        XCTAssertEqual(placed["w"], CGPoint(x: 40, y: 9))
        XCTAssertEqual(placed["9"], CGPoint(x: 60, y: 5))
    }
}

extension ChatHistoryDrawnCardsFlowTests {
    private func placedOrigin(_ element: Element) -> CGPoint {
        var point = CGPoint.zero
        var current: Element? = element
        while let node = current {
            if !node.kind.isTransparent {
                point.x += node.style.offsetX
                point.y += node.style.offsetY
            }
            current = node.parent
        }
        return point
    }

    func testCardGroupsKeepTheirOffsetOnARenderedElement() throws {
        let payload = card([
            group("row", x: 0, y: 0, w: 400, h: 420, layers: []),
            group("suggestPost", x: 80, y: 6, w: 240, h: 120, r: 20, clip: true, layers: [
                layer("fill", x: 0, y: 0, w: 240, h: 120, c: .string("#00000033"), r: 20)
            ]),
            group("birthday", x: 90, y: 132, w: 220, h: 130, r: 20, clip: true, appears: true, layers: [
                layer("fill", x: 0, y: 0, w: 220, h: 130, c: .string("#00000033"), r: 20)
            ]),
            group("copyProtection", x: 70, y: 268, w: 260, h: 140, layers: [
                layer("fill", x: 0, y: 0, w: 260, h: 140, c: .string("#00000033"))
            ])
        ], kind: "suggestPost")
        let drawn = try XCTUnwrap(realize([501: payload], rows: [row(5, 420)]).first)
        var fills: [CGFloat: CGPoint] = [:]
        drawn.forEachDescendant { element in
            if element.kind.isTransparent {
                XCTAssertEqual(element.style.offsetX, 0)
                XCTAssertEqual(element.style.offsetY, 0)
            }
            if element.kind == .rect, let width = element.style.width { fills[width] = placedOrigin(element) }
        }
        XCTAssertEqual(fills[240], CGPoint(x: 80, y: 6))
        XCTAssertEqual(fills[220], CGPoint(x: 90, y: 132))
        XCTAssertEqual(fills[260], CGPoint(x: 70, y: 268))
    }
}

import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryDrawnServiceFlowTests: XCTestCase {
    private final class Events: LoomRuntimeDelegate {
        var rowActions: [[Value]] = []

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            if name == "drawnRow" { rowActions.append(args) }
        }

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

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
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(7), "text": .string(part)])])
    }

    private func layer(_ type: String, x: Double, y: Double, w: Double = 0, h: Double = 0, c: Value = .null, r: Double = 0,
                       s: Value = .null, m: Value = .null, mw: Double = 0, mh: Double = 0, mat: Value = .null) -> Value {
        .record([
            "t": .string(type), "x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h), "c": c, "r": .double(r),
            "s": s, "m": m, "mw": .double(mw), "mh": .double(mh), "mat": mat, "o": .double(1), "ps": .double(0), "ap": .bool(false),
            "k": .string("\(type).\(x).\(y)")
        ])
    }

    private func service(_ layers: [Value], kind: String = "service") -> Value {
        .record(["svc": .bool(true), "kind": .string(kind), "layers": .list(layers)])
    }

    private func row(_ key: Int, _ height: Double, revision: Int = 1) -> Value {
        .record(["h": .double(height), "k": .int(key), "r": .int(revision)])
    }

    private func runtime(_ payloads: [Int: Value]) throws -> LoomRuntime {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, let key = arguments[0].asInt, let revision = arguments[1].asInt else { return .null }
            return payloads[key * 100 + revision] ?? .null
        }
        return LoomRuntime(document: try drawnDocument(), libraries: libraries, trust: .app)
    }

    private func realize(_ payloads: [Int: Value], rows: [Value]) throws -> [Element] {
        try realize(runtime: runtime(payloads), rows: rows)
    }

    private func realize(runtime: LoomRuntime, rows: [Value]) throws -> [Element] {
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

    func testDatePillDrawsTheFillThenTheHostTextAtLegacyOffsets() throws {
        let pill = service([
            layer("fill", x: 151, y: 3, w: 98, h: 24, c: .string("#00000033"), r: 12),
            layer("text", x: 159, y: 6, s: span("d"))
        ], kind: "date")
        let rows = try realize([301: pill], rows: [row(3, 30)])
        let drawn = try XCTUnwrap(rows.first)
        XCTAssertEqual(drawn.style.id, "m3")
        XCTAssertEqual(drawn.style.height, 30)
        let parts = leaves(drawn)
        XCTAssertEqual(parts.map(\.kind), [.rect, .text])
        XCTAssertEqual(parts[0].style.width, 98)
        XCTAssertEqual(parts[0].style.height, 24)
        XCTAssertEqual(parts[0].style.offsetX, 151)
        XCTAssertEqual(parts[0].style.offsetY, 3)
        XCTAssertEqual(parts[1].style.spans, span("d"))
        XCTAssertEqual(parts[1].style.offsetX, 159)
        XCTAssertEqual(parts[1].style.offsetY, 6)
        var media = 0
        drawn.forEachDescendant { if $0.kind == .media { media += 1 } }
        XCTAssertEqual(media, 0)
    }

    func testServiceLayersKeepLegacyOrderFlipBlockImagesAndHostEmbeddedMedia() throws {
        let payload = service([
            layer("flip", x: 100, y: 6, w: 200, h: 25, s: .string("block")),
            layer("text", x: 100, y: 6, s: span("s")),
            layer("media", x: 109, y: 10, w: 18, h: 18, s: .string("chatservice:3:emoji.0")),
            layer("media", x: 150, y: 37, w: 100, h: 100, s: .string("chatservice:3:photo")),
            layer("media", x: 160, y: 140, w: 80, h: 30, s: .string("chatreactions:3"))
        ])
        let drawn = try XCTUnwrap(realize([301: payload], rows: [row(3, 170)]).first)
        let parts = leaves(drawn)
        XCTAssertEqual(parts.map(\.kind), [.image, .text, .media, .media, .media])
        XCTAssertEqual(parts[0].style.image, "block")
        XCTAssertEqual(parts[0].style.scaleY, -1)
        XCTAssertEqual(parts[0].style.scaleX, 1)
        XCTAssertEqual(parts[0].style.offsetX, 100)
        XCTAssertEqual(parts.dropFirst(2).map(\.style.image), ["chatservice:3:emoji.0", "chatservice:3:photo", "chatreactions:3"])
        XCTAssertEqual(parts.dropFirst(2).map(\.style.width), [18, 100, 80])
    }

    func testBlurLayersUseTheNamedMaterialAndMaskedBlocks() throws {
        let payload = service([
            layer("blur", x: 10, y: 3, w: 120, h: 24, c: .string("#00000040"), r: 12, mat: .string("titlebar")),
            layer("blurMask", x: 100, y: 6, w: 200, h: 25, c: .string("#00000040"), m: .string("block"), mw: 200, mh: 25, mat: .string("window"))
        ])
        let drawn = try XCTUnwrap(realize([301: payload], rows: [row(3, 40)]).first)
        var materials: [String] = []
        var maskImages: [Element] = []
        drawn.forEachDescendant { element in
            if case let .record(backdrop) = element.style.backdrop, let name = backdrop["material"]?.asString { materials.append(name) }
            if element.kind == .image, element.style.image == "block" { maskImages.append(element) }
        }
        XCTAssertEqual(materials, ["titlebar", "window"])
        XCTAssertEqual(maskImages.count, 1)
        XCTAssertEqual(maskImages.first?.style.scaleY, -1)
    }

    func testHiddenStickRowKeepsItsHeightWithoutParts() throws {
        let rows = try realize([301: service([], kind: "date")], rows: [row(3, 30)])
        let drawn = try XCTUnwrap(rows.first)
        XCTAssertEqual(drawn.style.id, "m3")
        XCTAssertEqual(drawn.style.height, 30)
        XCTAssertTrue(leaves(drawn).isEmpty)
    }

    func testPackedWarningKeepsItsKeyThroughEditAndDispatchesUpdateAction() throws {
        let warning = Value.record([
            "kind": .string("unsupported"), "s": .string("unsupported-warning"), "svc": .bool(true),
            "x": .double(58), "y": .double(4), "w": .double(348), "h": .double(48)
        ])
        let interaction = Value.record(["3": .record([
            "al": .string("Unsupported message"), "av": .string("Update Telegram to view this message"),
            "aa": .list([.string("Update")])
        ])])
        let runtime = try runtime([300: warning])
        let events = Events()
        runtime.delegate = events
        let neighbor = Value.int((50 << 32) + 4)
        let initialRows: [Value] = [.int((56 << 32) + 3), neighbor]
        func assertReachable(_ tagged: Element) {
            var cursor = runtime.lazyForEaches.first?.lazyRows?.first ?? nil
            for _ in 0 ..< 5 where cursor?.style.id != "m3" {
                cursor = cursor?.children.first
            }
            XCTAssertTrue(cursor === tagged)
        }
        let resting = try XCTUnwrap(realize(runtime: runtime, rows: initialRows).first)
        XCTAssertEqual(resting.style.id, "m3")
        assertReachable(resting)
        XCTAssertEqual(leaves(resting).map(\.kind), [.image])
        runtime.set("ix", interaction)
        let rows = try realize(runtime: runtime, rows: initialRows)
        let drawn = try XCTUnwrap(rows.first)
        XCTAssertEqual(drawn.style.id, "m3")
        assertReachable(drawn)
        XCTAssertEqual(drawn.style.height, 56)
        XCTAssertEqual(drawn.style.accessibilityLabel, "Unsupported message")
        XCTAssertEqual(drawn.style.accessibilityValue, "Update Telegram to view this message")
        XCTAssertEqual(drawn.style.accessibilityActions, ["Update"])
        runtime.perform(action: try XCTUnwrap(drawn.style.onAccessibilityAction), on: drawn, arguments: [.int(0)])
        XCTAssertEqual(events.rowActions, [[.int(3), .string("action"), .int(0)]])
        let parts = leaves(drawn)
        XCTAssertEqual(parts.map(\.kind), [.image])
        XCTAssertEqual(parts[0].style.image, "unsupported-warning")
        XCTAssertEqual(parts[0].style.width, 348)
        XCTAssertEqual(rows[1].style.image, "chathistory:4")
        let edited = try realize(runtime: runtime, rows: [row(3, 56, revision: 2), neighbor])
        XCTAssertEqual(edited.first?.style.id, drawn.style.id)
        XCTAssertEqual(edited.first?.kind, .media)
        XCTAssertEqual(edited.first?.style.image, "chathistory:3")
    }

    func testCompactSpacerKeepsItsHeightWithoutHostingMedia() throws {
        let spacer = Value.record(["h": .double(20), "k": .int(3), "spacer": .bool(true)])
        let rows = try realize([:], rows: [spacer, row(4, 40)])
        XCTAssertEqual(rows.map(\.kind), [.spacer, .media])
        XCTAssertEqual(rows.map(\.style.id), ["m3", "m4"])
        XCTAssertEqual(rows[0].style.height, 20)
        XCTAssertTrue(leaves(rows[0]).isEmpty)
    }

    func testTextBubbleRecordsWithoutTheServiceFlagStayOnTheirBranch() throws {
        let rows = try realize([:], rows: [row(3, 30)])
        XCTAssertEqual(rows.first?.kind, .media)
        XCTAssertEqual(rows.first?.style.image, "chathistory:3")
    }

    func testGiftCardClipsNestTwoLevelsAndKeepLeafOrder() throws {
        let tile: Value = .record([
            "t": .string("clip"), "x": .double(70), "y": .double(10), "w": .double(80), "h": .double(80), "r": .double(20),
            "k": .string("clip.tile"), "ps": .double(0.97), "ap": .bool(false),
            "ls": .list([
                layer("img", x: 0, y: 0, w: 80, h: 80, s: .string("uniqueGiftBackdrop:x")),
                layer("media", x: 15, y: 15, w: 50, h: 50, s: .string("chatservice:3:offerSticker")),
                layer("glassMask", x: 40, y: 0, w: 40, h: 40, m: .string("ribbonShape"))
            ])
        ])
        let card: Value = .record([
            "t": .string("clip"), "x": .double(90), "y": .double(30), "w": .double(220), "h": .double(260), "r": .double(24),
            "k": .string("clip.offer"), "ps": .double(1.03), "ap": .bool(true),
            "ls": .list([
                layer("fill", x: 0, y: 0, w: 220, h: 260, c: .string("#00000033")),
                tile,
                layer("slice", x: 26, y: 200, w: 120, h: 30, s: .string("bubble"), mat: .string("slice 12 13 12 12")),
                layer("text", x: 40, y: 110, s: span("gt"))
            ])
        ])
        let drawn = try XCTUnwrap(realize([301: service([layer("text", x: 100, y: 6, s: span("s")), card])], rows: [row(3, 300)]).first)
        let parts = leaves(drawn).filter { $0.style.image != "ribbonShape" }
        XCTAssertEqual(parts.map(\.kind), [.text, .rect, .image, .media, .image, .text])
        XCTAssertEqual(parts[2].style.image, "uniqueGiftBackdrop:x")
        XCTAssertEqual(parts[3].style.image, "chatservice:3:offerSticker")
        XCTAssertEqual(parts[4].style.contentMode, "slice 12 13 12 12")
        var clips: [CGFloat?] = []
        drawn.forEachDescendant { if $0.style.clip, $0.kind == .zstack { clips.append($0.style.width) } }
        XCTAssertTrue(clips.contains(220))
        XCTAssertTrue(clips.contains(80))
        var scales: [CGFloat] = []
        drawn.forEachDescendant { if $0.style.pressScale != 1 { scales.append($0.style.pressScale) } }
        XCTAssertEqual(Set(scales), [1.03, 0.97])
        func placed(_ element: Element) -> CGPoint {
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
        drawn.forEachDescendant { element in
            guard element.kind.isTransparent else { return }
            XCTAssertEqual(element.style.offsetX, 0)
            XCTAssertEqual(element.style.offsetY, 0)
        }
        XCTAssertEqual(parts[1].style.width, 220)
        XCTAssertEqual(placed(parts[1]), CGPoint(x: 90, y: 30))
        XCTAssertEqual(placed(parts[3]), CGPoint(x: 175, y: 55))
        XCTAssertEqual(placed(parts[5]), CGPoint(x: 130, y: 140))
    }
}

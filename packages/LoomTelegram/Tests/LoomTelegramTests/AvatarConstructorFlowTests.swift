import CoreGraphics
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-311, AvatarConstructorController.swift before the move):
// 1. modal 540x540 without a header bar (bar height 0), analytics media_editor.avatar_constructor (:993-995, AnalyticsCoverage)
// 2. initial state: Sticker item selected, colour index 1 of the seven peer gradients, zoom 1, offset 0 (:1052-1082, :133-137)
// 3. items Emoji / Sticker / Monogram select one at a time (:1157-1171)
// 4. each item keeps its own option: Emoji|Background, Sticker|Background, Text|Background; the segment changes only the selected item's option (:1172-1189)
// 5. content: option Background shows the gradients and the pattern grid, otherwise Emoji shows the emoji picker, Sticker the sticker picker, Monogram the 2-symbol input (:838-850, Avatar_MonogramView limit 2)
// 6. colour select by identity, gradients and patterns share one selection (:1190-1199)
// 6a. pattern tile (Avatar_BgListView Avatar_PatternListView.Container): 100 pt circle of the pattern wallpaper (chatWallpaper thumbnail in the tile's palette, AvatarPatternLoomImages), three per row with 10 pt gaps, scaleOnClick, click selects it, the selected one gets a 2 pt listBackground ring inset 2 pt that fades in and out over 0.2 s, VoiceOver Wallpaper / Selected
// 7. a pick in a picker sets the selected item's foreground and resets zoom to 1 and the offset to 0 (:1200-1215)
// 8. zoom slider sets zoom and clamps the offset to +-(2 + (1 - zoom)) (:1254-1263)
// 9. drags set the clamped offset; a double click resets it to 0 (:1282-1291, :180-182)
// 10. Set: the selected item's foreground file, else its text, else UnknownError alert without closing (:1216-1241)
// 11. Set: background (gradient colours or pattern + palette), foreground source by file kind, zoom mapped 0.5...0.8, offset, then videoSignal and close (:1222-1245, :1110-1113; Swift: AvatarConstructorLoomLibrary.set)
// 12. Return runs Set (:1325-1328), once: the modal closes after the first; Escape closes the premium preview first, otherwise the modal (:1330-1336)
// 13. a premium sticker in a picker shows the premium preview; its button opens Premium boarding (premiumStickers) and closes the preview; its close button closes it (:898-929, :1296-1298)
// 14. the close button dismisses without calling videoSignal (:1155-1156, :750-753)
// 15. data: emoji default is the robot or the first animated emoji, monogram text is the peer's letters (avatar: own peer, peer(id): that peer), sticker default is saved, recent or first installed sticker; pattern wallpapers with colours in day and night palettes (:1086-1153; Swift: AvatarConstructorLoomLibrary.observe)
// 16. first responder: the monogram field while it is shown, otherwise the picker view (:861-867, :1341-1343); Loom focuses the field (polish: picker focus)
// Legacy bugs not copied: every re-emission of the data signal appended the pattern wallpapers again and overwrote the picked
// foregrounds and the edited monogram; a non-nil confirm hit fatalError (no caller passes it, the parameter is gone).

final class AvatarConstructorFlowTests: XCTestCase {
    private final class Flow {
        let document: Document
        let runtime: LoomRuntime
        private(set) var calls: [String] = []
        private var update: ((Value) -> Void)?

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("AvatarEditorUI/Sources/AvatarEditorUI/Loom/avatar.constructor.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
            libraries.implementSource("avatarConstructor.state") { [weak self] args, _, update in
                XCTAssertEqual(args, ["🤖"])
                self?.update = update
                self?.calls.append("state")
                return { [weak self] in self?.calls.append("cancel") }
            }
            libraries.implementAction("avatarConstructor.retainForegrounds") { _, _ in }
            libraries.implementAction("avatarConstructor.set") { [weak self] args, _ in
                let numbers = args[3...].map { value -> String in
                    let number = value.asDouble ?? .nan
                    return number == number.rounded() ? String(Int(number)) : String(number)
                }
                self?.calls.append("set:\(args[0].text)|\(args[1].text)|\(args[2].text)|\(numbers.joined(separator: "|"))")
            }
            libraries.implementAction("avatarConstructor.premiumBoarding") { [weak self] _, _ in self?.calls.append("boarding") }
            libraries.implementAction("ui.done") { [weak self] _, _ in self?.calls.append("done") }
            libraries.implementAction("ui.info") { [weak self] args, _ in self?.calls.append("info:\(args[0].text)") }
            libraries.implementAction("ui.pass") { [weak self] _, _ in self?.calls.append("pass") }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func premiumEvent(_ file: String) -> Value {
            let preview: Value = .record([
                "sticker": "premiumSticker:1", "effect": "premiumEffect:1", "width": .double(540), "dark": false,
                "stickerDimensions": ["width": .double(512), "height": .double(256)],
                "effectDimensions": ["width": .double(100), "height": .double(300)],
            ])
            return .record(["event": .string("premium"), "file": .string(file), "preview": preview])
        }

        static let swatches = [[0xff845e, 0xd45246], [0xfebb5b, 0xf68136], [0xb694f9, 0x6c61df], [0x9ad164, 0x46ba43], [0x5bcbe3, 0x359ad4], [0x5edbf2, 0x3d72ed], [0xff8aac, 0xd95574]]

        func publish(letters: String = "AB", emoji: String? = "e:robot", sticker: String? = "s:saved", ready: Bool = true) {
            let gradients: [Value] = Flow.swatches.enumerated().map { .record(["id": .string("g\($0.offset)"), "colors": .list($0.element.map(Value.int))]) }
            update?(.record([
                "ready": .bool(ready), "publication": 1,
                "names": .list(letters.map { .string(String($0)) }),
                "emojis": .record(emoji.map { ["matching": .string($0), "first": .string($0)] } ?? [:]),
                "stickers": .record(sticker.map { ["saved": .string($0)] } ?? [:]),
                "gradients": .list(gradients),
                "patterns": .list([.record(["key": "p1", "colorCount": 1])]),
            ]))
            _ = runtime.flush()
        }

        func find(_ match: (Element) -> Bool) -> Element? {
            func visit(_ element: Element) -> Element? {
                if match(element) { return element }
                for child in element.children {
                    if let result = visit(child) { return result }
                }
                return nil
            }
            return visit(runtime.root)
        }

        func element(_ id: String) -> Element? {
            find { $0.style.id == id }
        }

        func absoluteFrame(_ id: String) -> CGRect? {
            func visit(_ element: Element, _ origin: CGPoint) -> CGRect? {
                let frame = element.frame.offsetBy(dx: origin.x, dy: origin.y)
                if element.style.id == id { return frame }
                for child in element.children {
                    if let result = visit(child, frame.origin) { return result }
                }
                return nil
            }
            return visit(runtime.root, .zero)
        }

        func descendant(of element: Element, _ match: (Element) -> Bool) -> Element? {
            for child in element.children {
                if match(child) { return child }
                if let found = descendant(of: child, match) { return found }
            }
            return nil
        }

        func patternRing(_ id: String) throws -> Bool {
            let tile = try XCTUnwrap(element("pattern." + id))
            return descendant(of: tile) { $0.style.id == "ring" } != nil
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func change(_ id: String, _ value: Value) throws {
            let element = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(element.style.onChange), on: element, arguments: [value])
            _ = runtime.flush()
        }

        func handle(_ name: String, _ arguments: [Value] = []) {
            runtime.handle(name, arguments)
            _ = runtime.flush()
        }

        struct MissingRecord: Error {}

        func preview() throws -> LoomRecord {
            guard case let .record(data) = try XCTUnwrap(element("preview")).style.steps else { throw MissingRecord() }
            return data
        }

        func number(_ name: String) -> Double? {
            runtime.value(of: name)?.asDouble
        }
    }

    func testMetaAndInitialState() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.document.meta["presentation"], .string("modal"))
        XCTAssertEqual(flow.document.meta["header"], .bool(false))
        XCTAssertEqual(flow.document.meta["width"], .int(540))
        XCTAssertEqual(flow.document.meta["height"], .int(540))
        XCTAssertEqual(flow.document.meta["analytics"], .string("media_editor.avatar_constructor"))
        flow.publish()
        XCTAssertEqual(flow.runtime.value(of: "item"), .string("s"))
        XCTAssertEqual(flow.runtime.value(of: "color"), .string("g1"))
        XCTAssertEqual(flow.number("zoom"), 1)
        XCTAssertNotNil(flow.element("stickers"))
        XCTAssertNil(flow.element("emojis"))
        let preview = try flow.preview()
        XCTAssertEqual(preview["bg"], .string("g1"))
        XCTAssertEqual(preview["file"], .string("s:saved"))
        XCTAssertEqual(preview["text"], .null)
        XCTAssertEqual(flow.calls, ["state"])
    }

    func testItemsAndPerItemOptionsSwitchTheContent() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("item.e")
        XCTAssertEqual(flow.runtime.value(of: "item"), .string("e"))
        XCTAssertNotNil(flow.element("emojis"))
        XCTAssertNil(flow.element("stickers"))

        flow.handle("select", [.string("options"), .int(1)])
        XCTAssertEqual(flow.runtime.value(of: "optionE"), .string("b"))
        XCTAssertNil(flow.element("emojis"))
        XCTAssertNotNil(flow.element("color.g0"))
        XCTAssertNotNil(flow.element("pattern.p1-d"))
        XCTAssertNotNil(flow.element("pattern.p1-n"))

        try flow.tap("item.s")
        XCTAssertEqual(flow.runtime.value(of: "optionS"), .string("s"))
        XCTAssertNotNil(flow.element("stickers"))

        try flow.tap("item.e")
        XCTAssertNotNil(flow.element("color.g0"))
        flow.handle("select", [.string("options"), .int(0)])
        XCTAssertEqual(flow.runtime.value(of: "optionE"), .string("e"))
        XCTAssertNotNil(flow.element("emojis"))

        try flow.tap("item.m")
        XCTAssertEqual(flow.runtime.value(of: "optionM"), .string("t"))
        let input = try XCTUnwrap(flow.element("monogram"))
        XCTAssertEqual(input.style.limit, 2)
        XCTAssertEqual(try flow.preview()["text"], .string("AB"))
        XCTAssertEqual(try flow.preview()["file"], .null)
        flow.handle("select", [.string("options"), .int(1)])
        XCTAssertEqual(flow.runtime.value(of: "optionM"), .string("b"))
        XCTAssertNil(flow.element("monogram"))
        XCTAssertNotNil(flow.element("color.g0"))
    }

    func testBackgroundTabDrawsOneGradientSwatchPerColour() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("item.e")
        flow.handle("select", [.string("options"), .int(1)])
        for (index, colors) in Flow.swatches.enumerated() {
            let swatch = try XCTUnwrap(flow.element("color.g\(index)"))
            let fills = swatch.children.filter { $0.style.gradient != .null }
            XCTAssertEqual(fills.count, 1)
            guard case let .record(gradient)? = fills.first?.style.gradient, case let .list(stops)? = gradient["colors"] else {
                return XCTFail("swatch g\(index) has no gradient")
            }
            XCTAssertEqual(stops.map { $0.text.uppercased() }, colors.map { String(format: "#%06X", $0) })
            guard case let .list(start)? = gradient["start"], case let .list(end)? = gradient["end"] else {
                return XCTFail("swatch g\(index) has no gradient direction")
            }
            XCTAssertEqual(start.compactMap(\.asDouble), [0.5, 1], "legacy draws the first (lighter) colour at the bottom")
            XCTAssertEqual(end.compactMap(\.asDouble), [0.5, 0], "legacy draws the second (darker) colour at the top")
        }
        XCTAssertNil(flow.element("color.g7"))
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 540, height: 540))
        XCTAssertEqual(flow.absoluteFrame("color.g0")?.size, CGSize(width: 35, height: 35))
        XCTAssertEqual(flow.absoluteFrame("color.g0")?.minX, 200)
        XCTAssertEqual(flow.absoluteFrame("color.g0")?.minY, 106)
        XCTAssertEqual(flow.absoluteFrame("color.g1")?.minX, 245)
        func rings(_ id: String) throws -> [Element] {
            var found: [Element] = []
            func visit(_ element: Element) {
                if element.style.gradient == .null, element.frame.size == CGSize(width: 31, height: 31) { found.append(element) }
                element.children.forEach(visit)
            }
            visit(try XCTUnwrap(flow.element(id)))
            return found
        }
        XCTAssertEqual(try rings("color.g1").count, 1)
        XCTAssertEqual(try rings("color.g0").count, 0)
    }

    func testColoursShareOneSelection() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("item.s")
        flow.handle("select", [.string("options"), .int(1)])
        try flow.tap("color.g3")
        XCTAssertEqual(flow.runtime.value(of: "color"), .string("g3"))
        XCTAssertEqual(try flow.preview()["bg"], .string("g3"))
        XCTAssertEqual(try flow.patternRing("p1-n"), false)
        try flow.tap("pattern.p1-n")
        XCTAssertEqual(flow.runtime.value(of: "color"), .string("p1-n"))
        XCTAssertEqual(try flow.patternRing("p1-n"), true)
        XCTAssertEqual(try flow.patternRing("p1-d"), false)
        XCTAssertEqual(try flow.preview()["bg"], .string("p1-n"))
        try flow.tap("item.s")
        flow.handle("select", [.string("options"), .int(0)])
        flow.handle("primary")
        XCTAssertEqual(flow.calls.last(where: { $0.hasPrefix("set:") }), "set:s:saved|p1-n||1|0|0")
    }

    func testPatternTilesDrawTheLibraryImageAsALoomCircle() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("item.e")
        flow.handle("select", [.string("options"), .int(1)])
        let tile = try XCTUnwrap(flow.element("pattern.p1-d"))
        XCTAssertNil(flow.find { $0.kind == .media && $0.style.image.hasPrefix("avatarConstructor:pattern") })
        let image = try XCTUnwrap(flow.descendant(of: tile) { $0.kind == .image })
        XCTAssertEqual(image.style.image, "avatarPattern:p1-d")
        XCTAssertEqual(image.style.cornerRadius, 50)
        XCTAssertTrue(image.style.clip)
        XCTAssertEqual(tile.style.pressScale, 1.03)
        XCTAssertNotNil(tile.style.onTap)
        XCTAssertFalse(try flow.patternRing("p1-d"))
        try flow.tap("pattern.p1-d")
        XCTAssertTrue(try flow.patternRing("p1-d"))
        let ring = try XCTUnwrap(flow.descendant(of: try XCTUnwrap(flow.element("pattern.p1-d"))) { $0.style.id == "ring" })
        XCTAssertEqual(ring.style.cornerRadius, 48)
        XCTAssertEqual(ring.style.borderWidth, 2)
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 540, height: 540))
        let frame = try XCTUnwrap(flow.absoluteFrame("pattern.p1-d"))
        XCTAssertEqual(frame.size, CGSize(width: 100, height: 100))
        let next = try XCTUnwrap(flow.absoluteFrame("pattern.p1-n"))
        XCTAssertEqual(next.minX - frame.maxX, 10)
        XCTAssertEqual(next.minY, frame.minY)
    }

    func testPickSetsTheSelectedForegroundAndResetsZoomAndOffset() throws {
        let flow = try Flow()
        flow.publish()
        try flow.change("zoom", .double(0.5))
        try flow.change("preview", .record(["x": .double(1), "y": .double(-1)]))
        XCTAssertEqual(flow.number("ox"), 1)
        try flow.change("stickers", .record(["event": .string("pick"), "file": .string("s:new")]))
        XCTAssertEqual(flow.runtime.value(of: "stickerFile"), .string("s:new"))
        XCTAssertEqual(flow.number("zoom"), 1)
        XCTAssertEqual(flow.number("ox"), 0)
        XCTAssertEqual(flow.number("oy"), 0)
        XCTAssertEqual(try flow.preview()["file"], .string("s:new"))

        try flow.tap("item.e")
        XCTAssertEqual(try flow.preview()["file"], .string("e:robot"))
        try flow.change("emojis", .record(["event": .string("pick"), "file": .string("e:smile")]))
        XCTAssertEqual(try flow.preview()["file"], .string("e:smile"))
        try flow.tap("item.s")
        XCTAssertEqual(try flow.preview()["file"], .string("s:new"))
    }

    func testZoomAndDragClampTheOffset() throws {
        let flow = try Flow()
        flow.publish()
        try flow.change("preview", .record(["x": .double(5), "y": .double(-5)]))
        XCTAssertEqual(flow.number("ox"), 2)
        XCTAssertEqual(flow.number("oy"), -2)
        try flow.change("zoom", .double(0))
        try flow.change("preview", .record(["x": .double(5), "y": .double(-5)]))
        XCTAssertEqual(flow.number("ox"), 3)
        XCTAssertEqual(flow.number("oy"), -3)
        try flow.change("zoom", .double(1))
        XCTAssertEqual(flow.number("zoom"), 1)
        XCTAssertEqual(flow.number("ox"), 2)
        XCTAssertEqual(flow.number("oy"), -2)
        let preview = try flow.preview()
        XCTAssertEqual(preview["x"]?.asDouble, 2)
        XCTAssertEqual(preview["zoom"]?.asDouble, 1)
        try flow.change("preview", .record(["x": .double(0), "y": .double(0)]))
        XCTAssertEqual(flow.number("ox"), 0)
        XCTAssertEqual(flow.number("oy"), 0)
    }

    func testSetHandsTheForegroundOrTextToTheLibraryAndCloses() throws {
        let sticker = try Flow()
        sticker.publish()
        try sticker.change("zoom", .double(0.5))
        try sticker.change("preview", .record(["x": .double(0.5), "y": .double(0.25)]))
        try sticker.tap("set")
        XCTAssertEqual(sticker.calls, ["state", "set:s:saved|g1||0.5|0.5|0.25", "done"])

        let monogram = try Flow()
        monogram.publish()
        try monogram.tap("item.m")
        monogram.handle("select", [.string("options"), .int(1)])
        try monogram.tap("color.g4")
        monogram.handle("primary")
        XCTAssertEqual(monogram.calls, ["state", "set:|g4|AB|1|0|0", "done"])

        let edited = try Flow()
        edited.publish()
        try edited.tap("item.m")
        edited.runtime.set("monogram", .string(""))
        _ = edited.runtime.flush()
        edited.handle("primary")
        XCTAssertEqual(edited.calls, ["state", "set:|g1||1|0|0", "done"])
    }

    func testSetWithoutForegroundOrTextShowsUnknownError() throws {
        let flow = try Flow()
        flow.publish(sticker: nil, ready: false)
        try flow.tap("set")
        try flow.tap("item.m")
        try flow.tap("set")
        XCTAssertEqual(flow.calls, ["state", "info:UnknownError", "info:UnknownError"])
    }

    func testKeysRunSetAndClosePremiumFirst() throws {
        let flow = try Flow()
        flow.publish()
        try flow.change("stickers", Flow.premiumEvent("s:premium"))
        XCTAssertEqual(flow.runtime.value(of: "premium"), .string("s:premium"))
        XCTAssertNotNil(flow.element("premium"))
        XCTAssertNil(flow.runtime.value(of: "stickerFile").flatMap { $0 == .null ? nil : $0 })
        flow.handle("key", [.string("escape")])
        XCTAssertEqual(flow.runtime.value(of: "premium"), .null)
        XCTAssertNil(flow.element("premium"))
        flow.handle("key", [.string("escape")])
        flow.handle("key", [.string("return")])
        XCTAssertEqual(flow.calls, ["state", "pass", "set:s:saved|g1||1|0|0", "done"])
    }

    func testReturnInTheFieldAndTheWindowSetsOnce() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("item.m")
        flow.handle("submit", [.string("monogram")])
        flow.handle("key", [.string("return")])
        try flow.tap("set")
        XCTAssertEqual(flow.calls, ["state", "set:|g1|AB|1|0|0", "done"])

        let failed = try Flow()
        failed.publish(sticker: nil, ready: false)
        failed.handle("key", [.string("return")])
        failed.publish()
        failed.handle("key", [.string("return")])
        XCTAssertEqual(failed.calls, ["state", "info:UnknownError", "set:s:saved|g1||1|0|0", "done"])
    }

    func testPremiumPreviewOpensBoardingOrCloses() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("item.e")
        try flow.change("emojis", Flow.premiumEvent("e:premium"))
        try flow.tap("dismissPremium")
        XCTAssertEqual(flow.runtime.value(of: "premium"), .null)
        try flow.change("emojis", Flow.premiumEvent("e:premium"))
        try flow.tap("unlockPremium")
        XCTAssertEqual(flow.runtime.value(of: "premium"), .null)
        XCTAssertEqual(flow.calls, ["state", "boarding"])
    }

    func testPremiumPreviewMaterialSwallowsClicksAndScroll() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("item.e")
        try flow.change("emojis", Flow.premiumEvent("e:premium"))
        let premium = try XCTUnwrap(flow.element("premium"))
        XCTAssertTrue(premium.style.swallowsScroll)
        let material = try XCTUnwrap(flow.element("premiumMaterial"))
        XCTAssertFalse(material.style.swallowsScroll)
        XCTAssertNotNil(material.style.onTap)
        XCTAssertTrue(flow.runtime.hasSwallowsScroll)
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 540, height: 540))
        XCTAssertEqual(flow.absoluteFrame("premiumSticker")?.size, CGSize(width: 200, height: 100))
        XCTAssertEqual(flow.absoluteFrame("premiumEffect")?.size, CGSize(width: 50, height: 150))
    }

    func testCloseButtonDismissesWithoutSetting() throws {
        let flow = try Flow()
        flow.publish()
        try flow.tap("close")
        XCTAssertEqual(flow.calls, ["state", "done"])
    }

    func testReloadKeepsPicksAndTheEditedMonogram() throws {
        let flow = try Flow()
        flow.publish(letters: "AB")
        XCTAssertEqual(flow.runtime.value(of: "monogram"), .string("AB"))
        try flow.change("stickers", .record(["event": .string("pick"), "file": .string("s:picked")]))
        flow.runtime.set("monogram", .string("Z"))
        flow.publish(letters: "CD", sticker: "s:other")
        XCTAssertEqual(flow.runtime.value(of: "monogram"), .string("Z"))
        XCTAssertEqual(try flow.preview()["file"], .string("s:picked"))
        flow.handle("select", ["options", 1])
        XCTAssertNotNil(flow.element("pattern.p1-d"))
        XCTAssertNotNil(flow.element("pattern.p1-n"))
    }

    func testLegacyFrames() throws {
        let flow = try Flow()
        flow.publish()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 540, height: 540))
        XCTAssertEqual(flow.absoluteFrame("set"), CGRect(x: 0, y: 490, width: 540, height: 50))
        XCTAssertEqual(flow.absoluteFrame("item.e"), CGRect(x: 10, y: 10, width: 160, height: 30))
        XCTAssertEqual(flow.absoluteFrame("item.s"), CGRect(x: 10, y: 40, width: 160, height: 30))
        XCTAssertEqual(flow.absoluteFrame("close"), CGRect(x: 494, y: 7, width: 36, height: 36))
        let title = try XCTUnwrap(flow.absoluteFrame("previewTitle"))
        XCTAssertEqual(title.minY, 270)
        XCTAssertEqual(title.midX, 90)
        let preview = try XCTUnwrap(flow.absoluteFrame("preview"))
        XCTAssertEqual(preview, CGRect(x: 15, y: title.maxY + 10, width: 150, height: 150))
        let zoom = try XCTUnwrap(flow.absoluteFrame("zoom"))
        XCTAssertEqual(zoom, CGRect(x: 15, y: preview.maxY + 10, width: 150, height: 14))
        XCTAssertEqual(flow.absoluteFrame("stickers"), CGRect(x: 180, y: 50, width: 360, height: 440))
    }
}

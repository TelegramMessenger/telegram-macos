import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputKeyboardFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ReplyMarkupNode.measureSize: every button but the last is floor((width - 2 * (n - 1)) / n) on backing pixels, the last fills the rest; rows are 34 pt, 2 pt apart",
        "ReplyMarkupNode.layout (input): only the block's outer corners round to the outer radius (continuous and clipping, as the legacy button layers), inner corners are square",
        "Click on a button runs ReplyMarkupInteractions.proccess with that row's button and keyboard revision",
        "Action icons (url, web app, share, profile, payment, copy) sit 5 pt from the top-trailing corner; buttons without an action have none",
        "Titles are one line, truncated in the middle, semibold 12 pt, centred inside their box (TextViewLayout alignment .center) and in the button with TextView.center() rounding; styled buttons use their own fill and text colour",
        "Buttons press-scale to 0.97 (scaleDownOnClick) and read as buttons in VoiceOver",
        "A new markup replaces the rows; an empty markup draws nothing",
        "A button with a custom emoji icon (style.iconFileId) inlines it before the title as ReplyMarkupButtonLayout does: clown_space in the default 13 pt regular font with the emoji on the clown, in the same one-line centred text and box",
        "ChatInputView.updateLayout -> ReplyMarkupNode.layout(transition:): a width change moves and resizes the buttons and their action icons with the input's transition (TGUIKit spring: mass 3, stiffness 1000, damping 500 over 0.5 s played in the transition's duration; timed curves as given) instead of snapping; a new markup or an immediate layout does not animate",
    ]

    private func document(libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.keyboard.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return try Document(data: document.encoded())
    }

    private func runtime(onPress: @escaping ([Value]) -> Void = { _ in }) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("chatKeyboard.press") { args, _ in onPress(args) }
        return LoomRuntime(document: try document(libraries: libraries), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func all(in root: Element, _ matches: (Element) -> Bool) -> [Element] {
        (matches(root) ? [root] : []) + root.children.flatMap { all(in: $0, matches) }
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func button(_ title: String, action: String = "", style: Int? = nil, emoji: Int? = nil) -> Value {
        .record([
            "title": .string(title),
            "action": .string(action),
            "style": style.map(Value.int) ?? .null,
            "emojiFileId": emoji.map(Value.int) ?? .null,
        ])
    }

    private func content(_ rows: [[Value]]) -> Value {
        let sizes = Dictionary(uniqueKeysWithValues: ["url", "payment", "share", "profile", "webapp", "copy"].map {
            ($0, Value.record(["width": 10, "height": 10]))
        })
        return .record([
            "rows": .list(rows.map(Value.list)),
            "track": "track",
            "text": "text",
            "styles": .record([
                "0": .record(["fill": "#e25822ff", "lightness": .double(0.5)]),
                "1": .record(["fill": "red", "lightness": .double(0.4)]),
                "2": .record(["fill": "green", "lightness": .double(0.5)]),
            ]),
            "icons": .record(LoomRecord(sizes)),
            "iconPrefix": "chatKeyboard:1:",
        ])
    }

    private func update(_ runtime: LoomRuntime, width: Double, scale: Double = 2, rows: [[Value]]) {
        XCTAssertTrue(runtime.handle("update", [.double(width), .double(scale), .double(16), content(rows), "keyboard"]))
        layout(runtime, width: width, scale: scale, rowCount: rows.count)
    }

    private func layout(_ runtime: LoomRuntime, width: Double, scale: Double, rowCount: Int) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = CGFloat(scale)
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: width, height: rowCount == 0 ? 0 : Double(rowCount) * 36 - 2))
    }

    private func assertTreesEqual(_ seeded: Element, _ updated: Element, at path: String) {
        XCTAssertEqual(seeded.node, updated.node, path)
        XCTAssertEqual(seeded.kind, updated.kind, path)
        XCTAssertEqual(seeded.key, updated.key, path)
        XCTAssertEqual(seeded.style.snapshot, updated.style.snapshot, path)
        XCTAssertEqual(seeded.frame, updated.frame, path)
        XCTAssertEqual(seeded.children.count, updated.children.count, path)
        for (index, pair) in zip(seeded.children, updated.children).enumerated() {
            assertTreesEqual(pair.0, pair.1, at: "\(path)/\(index)")
        }
    }

    func testSeededKeyboardMatchesUpdate() throws {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatKeyboard])
        let document = try document(libraries: libraries)
        let cases: [(name: String, width: Double, scale: Double, rows: [[Value]])] = [
            ("single row", 300, 2, [[button("Start")]]),
            ("mixed buttons", 401, 2, [
                [button("Help"), button("Website", action: "url"), button("Pizza", emoji: Int.max)],
                [button("Open App", action: "openWebApp"), button("Share", action: "switchInline")],
                [button("Profile", action: "openUserProfile"), button("Pay", action: "payment"), button("Copy", action: "copyText")],
            ]),
            ("chattheme", 391, 1, [
                [button("1"), button("Website", action: "url")],
                [button("Approve", style: 2), button("Decline", style: 1), button("Continue", style: 0)],
            ]),
        ]
        for test in cases {
            let kb = Value.record([
                "width": .double(test.width),
                "scale": .double(test.scale),
                "radius": .double(16),
                "content": content(test.rows),
                "revision": "keyboard",
            ])
            let seeded = LoomRuntime(document: document, initialState: ["kb": kb], libraries: libraries, trust: .app)
            let updated = LoomRuntime(document: document, libraries: libraries, trust: .app)
            layout(seeded, width: test.width, scale: test.scale, rowCount: test.rows.count)
            update(updated, width: test.width, scale: test.scale, rows: test.rows)
            assertTreesEqual(seeded.root, updated.root, at: test.name)
        }
    }

    func testButtonGeometryMatchesReplyMarkupNode() throws {
        let runtime = try runtime()
        for (width, scale) in [(401.0, 2.0), (401.0, 1.0), (300.0, 2.0)] {
            update(runtime, width: width, scale: scale, rows: [[button("a"), button("b"), button("c")], [button("d")], [button("e"), button("f")]])
            for (r, count) in [3, 1, 2].enumerated() {
                let single = count > 0 ? (((width - 2 * Double(count - 1)) / Double(count)) * scale).rounded(.down) / scale : 0
                var x = 0.0
                for j in 0..<count {
                    let frame = frameInRoot(try XCTUnwrap(element("b\(r)_\(j)", in: runtime.root)))
                    let w = j == count - 1 ? width - x : single
                    XCTAssertEqual(frame.minX, x, accuracy: 0.0001, legacyBehaviors[0])
                    XCTAssertEqual(frame.width, w, accuracy: 0.0001, legacyBehaviors[0])
                    XCTAssertEqual(frame.minY, Double(r) * 36, accuracy: 0.0001, legacyBehaviors[0])
                    XCTAssertEqual(frame.height, 34, legacyBehaviors[0])
                    x += w + 2
                }
            }
        }
    }

    func testOnlyOuterCornersAreRounded() throws {
        let runtime = try runtime()
        update(runtime, width: 300, rows: [[button("a"), button("b")], [button("c"), button("d"), button("e")]])
        func corners(_ id: String) throws -> [String: Double] {
            guard case let .record(fields) = try XCTUnwrap(element(id, in: runtime.root)).style.corners else { return [:] }
            return fields.dictionary.compactMapValues { $0.asDouble }
        }
        XCTAssertEqual(try corners("b0_0"), ["topLeading": 16, "topTrailing": 0, "bottomLeading": 0, "bottomTrailing": 0], legacyBehaviors[1])
        XCTAssertEqual(try corners("b0_1"), ["topLeading": 0, "topTrailing": 16, "bottomLeading": 0, "bottomTrailing": 0], legacyBehaviors[1])
        XCTAssertEqual(try corners("b1_0"), ["topLeading": 0, "topTrailing": 0, "bottomLeading": 16, "bottomTrailing": 0], legacyBehaviors[1])
        XCTAssertEqual(try corners("b1_1"), ["topLeading": 0, "topTrailing": 0, "bottomLeading": 0, "bottomTrailing": 0], legacyBehaviors[1])
        XCTAssertEqual(try corners("b1_2"), ["topLeading": 0, "topTrailing": 0, "bottomLeading": 0, "bottomTrailing": 16], legacyBehaviors[1])
        guard case let .record(fields) = try XCTUnwrap(element("b0_0", in: runtime.root)).style.corners else { return XCTFail("corners") }
        XCTAssertEqual(fields["curve"]?.asString, "continuous", legacyBehaviors[1])
        XCTAssertTrue(try XCTUnwrap(element("b0_0", in: runtime.root)).style.clip, legacyBehaviors[1])
        update(runtime, width: 300, rows: [[button("only")]])
        XCTAssertEqual(try corners("b0_0"), ["topLeading": 16, "topTrailing": 16, "bottomLeading": 16, "bottomTrailing": 16], legacyBehaviors[1])
    }

    func testTapPressesThatButton() throws {
        var calls: [[Value]] = []
        let runtime = try runtime { calls.append($0) }
        update(runtime, width: 300, rows: [[button("a"), button("b")], [button("c"), button("d"), button("e")]])
        for (r, j) in [(0, 1), (1, 2), (1, 0), (0, 0)] {
            let target = try XCTUnwrap(element("b\(r)_\(j)", in: runtime.root))
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
        }
        XCTAssertEqual(calls, [[0, 1, "keyboard"], [1, 2, "keyboard"], [1, 0, "keyboard"], [0, 0, "keyboard"]], legacyBehaviors[2])
    }

    func testIconsTitlesAndPressFeedback() throws {
        let runtime = try runtime()
        update(runtime, width: 300, rows: [[button("Open", action: "url"), button("Plain", style: 2)]])
        let images = all(in: runtime.root) { $0.kind == .image }
        XCTAssertEqual(images.map { $0.style.image }, ["chatKeyboard:1:url"], legacyBehaviors[3])
        let iconFrame = frameInRoot(try XCTUnwrap(images.first))
        let first = frameInRoot(try XCTUnwrap(element("b0_0", in: runtime.root)))
        XCTAssertEqual(iconFrame.maxX, first.maxX - 5, accuracy: 0.0001, legacyBehaviors[3])
        XCTAssertEqual(iconFrame.minY, first.minY + 5, accuracy: 0.0001, legacyBehaviors[3])
        let texts = all(in: runtime.root) { $0.kind == .text }
        XCTAssertEqual(texts.map { $0.style.text }, ["Open", "Plain"], legacyBehaviors[4])
        for text in texts {
            XCTAssertEqual(text.style.lineLimit, 1, legacyBehaviors[4])
            XCTAssertEqual(text.style.font.size, 12, legacyBehaviors[4])
            XCTAssertEqual(text.style.font.weight, "semibold", legacyBehaviors[4])
            XCTAssertEqual(text.style.textAlign, .center, legacyBehaviors[4])
        }
        let styled = try XCTUnwrap(element("b0_1", in: runtime.root))
        XCTAssertEqual(styled.style.pressScale, 0.97, legacyBehaviors[5])
        XCTAssertEqual(styled.style.accessibilityLabel, "Plain", legacyBehaviors[5])
    }

    func testNewMarkupReplacesRowsAndEmptyDrawsNothing() throws {
        let runtime = try runtime()
        update(runtime, width: 300, rows: [[button("a"), button("b")], [button("c")]])
        XCTAssertNotNil(element("b1_0", in: runtime.root), legacyBehaviors[6])
        update(runtime, width: 300, rows: [[button("x")]])
        XCTAssertNil(element("b1_0", in: runtime.root), legacyBehaviors[6])
        XCTAssertNil(element("b0_1", in: runtime.root), legacyBehaviors[6])
        update(runtime, width: 300, rows: [])
        XCTAssertTrue(all(in: runtime.root) { $0.style.id.hasPrefix("b") }.isEmpty, legacyBehaviors[6])
    }

    func testCustomEmojiIconIsInlinedBeforeTheTitle() throws {
        let runtime = try runtime()
        update(runtime, width: 300, rows: [[button("Pizza", emoji: Int.max), button("Plain")]])
        let texts = all(in: runtime.root) { $0.kind == .text }
        XCTAssertEqual(texts.count, 2, legacyBehaviors[7])
        guard case let .list(spans) = texts[0].style.spans else { return XCTFail("spans") }
        XCTAssertEqual(spans.count, 3, legacyBehaviors[7])
        guard case let .record(first) = spans[0], case let .record(third) = spans[2] else { return XCTFail("span records") }
        XCTAssertEqual(first["emoji"]?.asString, String(Int.max), legacyBehaviors[7])
        XCTAssertEqual(third["text"]?.asString, "Pizza", legacyBehaviors[7])
        XCTAssertEqual(texts[1].style.text, "Plain", legacyBehaviors[7])
        for text in texts {
            XCTAssertEqual(text.style.lineLimit, 1, legacyBehaviors[7])
            XCTAssertEqual(text.style.font.size, 12, legacyBehaviors[7])
            XCTAssertEqual(text.style.textAlign, .center, legacyBehaviors[7])
        }
    }

    func testWidthChangeAnimatesWithTheInputTransition() throws {
        let runtime = try runtime()
        let rows = [[button("a", action: "url"), button("b")], [button("c")]]
        update(runtime, width: 300, rows: rows)
        XCTAssertEqual(try XCTUnwrap(element("b0_0", in: runtime.root)).style.animation, 0, legacyBehaviors[8])
        let spring = Value.record(LoomRecord(["mass": .double(3), "stiffness": .double(1000), "damping": .double(500), "springDuration": .double(0.5), "duration": .double(0.2)]))
        XCTAssertTrue(runtime.handle("resize", [.double(401), .double(2), spring]))
        layout(runtime, width: 401, scale: 2, rowCount: rows.count)
        let resized: Element = runtime.root
        let reference = try self.runtime()
        update(reference, width: 401, rows: rows)
        for id in ["b0_0", "b0_1", "b1_0"] {
            let moved = try XCTUnwrap(element(id, in: resized))
            XCTAssertEqual(frameInRoot(moved), frameInRoot(try XCTUnwrap(element(id, in: reference.root))), legacyBehaviors[8])
            XCTAssertEqual(moved.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[8])
            XCTAssertEqual(moved.style.animationCurve?.kind, LoomCurve.Kind.spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), legacyBehaviors[8])
        }
        let icon = try XCTUnwrap(all(in: resized) { $0.kind == .image }.first)
        XCTAssertEqual(icon.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[8])
        let eased = Value.record(LoomRecord(["duration": .double(0.2), "curve": .string("easeOut")]))
        XCTAssertTrue(runtime.handle("resize", [.double(320), .double(2), eased]))
        layout(runtime, width: 320, scale: 2, rowCount: rows.count)
        XCTAssertEqual(try XCTUnwrap(element("b0_1", in: runtime.root)).style.animationCurve?.kind, LoomCurve.Kind.timing("easeOut"), legacyBehaviors[8])
        update(runtime, width: 300, rows: [[button("x")]])
        XCTAssertEqual(try XCTUnwrap(element("b0_0", in: runtime.root)).style.animation, 0, legacyBehaviors[8])
    }
}

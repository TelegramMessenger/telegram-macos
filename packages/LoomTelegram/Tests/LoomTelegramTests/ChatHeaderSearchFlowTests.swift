import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderSearchFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The search field (hosted ChatSearchView) sits at (5, 5) with the width the host computes",
        "Prev, the result count, next, from, calendar and cancel follow it 8 pt apart, each centred vertically",
        "Prev / next / from / calendar / cancel run their legacy handlers; a disabled arrow does nothing",
        "The From: label sits after the search icon (field x + 35), centred, on an opaque grayBackground box",
        "A chosen member follows the From: label 3 pt later in the link colour",
        "An emoji tag token is a 36 x 20 accent tag at the same place with its 14 pt emoji 5 pt in, centred",
        "Tokens draw above the hosted field and leave the field's hit area to it",
    ]

    private final class Calls {
        var taps: [String] = []
    }

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func x(_ element: Element) -> CGFloat {
        var x: CGFloat = 0
        var current: Element? = element
        while let e = current {
            x += e.frame.minX + e.style.offsetX
            current = e.parent
        }
        return x
    }

    private func button(_ id: String, enabled: Bool = true) -> Value {
        .record(["id": .string(id), "icon": .string(""), "w": .double(20), "h": .double(20), "enabled": .bool(enabled), "label": .string(id)])
    }

    private func token(_ kind: String, text: String = "", x: Double, y: Double, w: Double, h: Double, bg: String = "", emoji: String = "") -> Value {
        .record(["kind": .string(kind), "text": .string(text), "x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h),
                 "maxWidth": .double(50), "bg": .string(bg), "emoji": .string(emoji)])
    }

    private func run(_ buttons: [Value], count: Bool, tokens: [Value] = [], width: Double = 400, options: String = "", calls: Calls) throws -> Element {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let bundled = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.search.loom"), encoding: .utf8)
        let source = bundled.replacingOccurrences(of: #"ns: "")"#, with: #"ns: """# + options + ")")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            let counter: Value = count ? .record([
                "text": .string("3 of 12"), "width": .double(60), "textWidth": .double(52), "textHeight": .double(16), "shown": .bool(true),
            ]) : .null
            push(.record(["searchWidth": .double(200), "scale": .double(2), "leading": .list(Array(buttons.prefix(1))),
                          "trailing": .list(Array(buttons.dropFirst())), "count": counter, "tokens": .list(tokens)]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(width))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 40))
        for id in ["prev", "next", "from", "calendar", "cancel"] {
            if let target = element(id, in: runtime.root), !target.style.disabled {
                runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
                _ = runtime.flush()
            }
        }
        return runtime.root
    }

    func testRowOrderAndTaps() throws {
        let calls = Calls()
        let root = try run([button("prev"), button("next", enabled: false), button("from"), button("cancel")], count: true, calls: calls)
        XCTAssertEqual(x(try XCTUnwrap(element("field", in: root))), 5, legacyBehaviors[0])
        XCTAssertEqual(x(try XCTUnwrap(element("prev", in: root))), 213, legacyBehaviors[1])
        XCTAssertEqual(x(try XCTUnwrap(element("count", in: root))), 241, legacyBehaviors[1])
        XCTAssertEqual(x(try XCTUnwrap(element("next", in: root))), 309, legacyBehaviors[1])
        XCTAssertEqual(x(try XCTUnwrap(element("cancel", in: root))), 365, legacyBehaviors[1])
        XCTAssertEqual(calls.taps, ["previousSearchResult", "searchFrom", "cancelSearch"], legacyBehaviors[2])
        XCTAssertNil(element("tokens", in: root))
    }

    private func frame(_ element: Element) -> CGRect {
        var y: CGFloat = 0
        var current: Element? = element
        while let e = current {
            y += e.frame.minY + e.style.offsetY
            current = e.parent
        }
        return CGRect(x: x(element), y: y, width: element.frame.width, height: element.frame.height)
    }

    func testNarrowRowFitsPaddedFieldTokensAndButtonHover() throws {
        let options = #", fieldPadding: 6, fieldHeight: 24, spacing: 4, buttonPadding: 5, hover: "accent""#
        let root = try run([button("prev"), button("cancel")], count: false,
                           tokens: [token("from", text: "From:", x: 35, y: 7, w: 38, h: 16)],
                           width: 220, options: options, calls: Calls())
        let field = try XCTUnwrap(element("field", in: root))
        XCTAssertEqual(field.kind, .media)
        XCTAssertEqual(frame(field), CGRect(x: 11, y: 8, width: 124, height: 24))
        XCTAssertEqual(frame(try XCTUnwrap(element("token.from.box", in: root))).origin, CGPoint(x: 46, y: 12))
        let cancel = try XCTUnwrap(element("cancel", in: root))
        XCTAssertEqual(frame(cancel), CGRect(x: 179, y: 5, width: 30, height: 30))
        XCTAssertEqual(cancel.style.hoverColor, .token("accent"))
        XCTAssertEqual(frame(try XCTUnwrap(element("cancel.icon", in: root))), CGRect(x: 184, y: 10, width: 20, height: 20))
    }

    func testFromAndMemberTokens() throws {
        let calls = Calls()
        let tokens = [token("from", text: "From:", x: 35, y: 7, w: 38, h: 16), token("peer", text: "Anna", x: 76, y: 7, w: 30, h: 16)]
        let root = try run([button("prev"), button("next"), button("cancel")], count: false, tokens: tokens, calls: calls)
        let container = try XCTUnwrap(element("tokens", in: root))
        XCTAssertTrue(container.style.aboveNatives, legacyBehaviors[6])
        XCTAssertNil(container.style.onTap, legacyBehaviors[6])
        let from = try XCTUnwrap(element("token.from.box", in: root))
        XCTAssertEqual(frame(from), CGRect(x: 40, y: 12, width: 38, height: 16), legacyBehaviors[3])
        XCTAssertEqual(from.style.background, .token("surface"), legacyBehaviors[3])
        XCTAssertEqual(frame(try XCTUnwrap(element("token.peer.box", in: root))), CGRect(x: 81, y: 12, width: 30, height: 16), legacyBehaviors[4])
        let peer = try XCTUnwrap(element("token.peer", in: root))
        var colors: [ColorRef?] = []
        peer.forEachDescendant { if $0.kind == .text { colors.append($0.style.foreground) } }
        XCTAssertEqual(colors, [.token("link")], legacyBehaviors[4])
    }

    func testEmojiTagToken() throws {
        let calls = Calls()
        let root = try run([button("prev"), button("next"), button("cancel")], count: false, tokens: [token("tag", x: 35, y: 5, w: 36, h: 20, bg: "chatHeaderCluster:token.tag.bg:1", emoji: "chatHeaderCluster:token.tag.emoji:2")], calls: calls)
        let tag = try XCTUnwrap(element("token.tag", in: root))
        XCTAssertEqual(frame(tag), CGRect(x: 40, y: 10, width: 36, height: 20), legacyBehaviors[5])
        var images: [(String, CGRect)] = []
        tag.forEachDescendant { if $0.kind == .image { images.append(($0.style.image, self.frame($0))) } }
        XCTAssertEqual(images.map(\.0), ["chatHeaderCluster:token.tag.bg:1", "chatHeaderCluster:token.tag.emoji:2"], legacyBehaviors[5])
        XCTAssertEqual(images.last?.1, CGRect(x: 45, y: 13, width: 14, height: 14), legacyBehaviors[5])
    }
}

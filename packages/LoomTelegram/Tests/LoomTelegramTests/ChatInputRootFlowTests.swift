import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputRootFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputContainerView.updateLayout: the keyboard glass is 13 pt from both sides, as tall as bottomHeight - 12, 12 pt up while the keyboard shows and parked below the panel (-height) when hidden; the markup scroll view is that glass inset by 3 pt, or 0 pt tall at its origin when the glass is 6 pt or less",
        "The content row starts at the keyboard's height (when shown) + 12 pt and spans the panel width",
        "The bot menu sits so its pill starts 12 pt from the edge and pushes attach right by the pill width + 10; attach is at 12 + that inset, its own width, 40 pt or the expanded AI height",
        "The text field starts 10 pt after attach (at attach's x with chips) and ends 12 pt from the edge, or 10 + send width earlier when send is outside the field",
        "Send is 12 pt from the edge outside the field; inside the field (or with chips) it ends fieldInset before the field's end, centred on the chips row with chips",
        "Glass ghosts: attach (none with chips) at the content row, text = field, voice = send outside the field or a fieldSize-tall capsule centred on send inside it (none with chips outside the field), bot menu at its pill, keyboard = keyboard glass",
        "The root calls only the input parts' own libraries (and ui menus), has no appear handler and only embedded-screen metadata",
    ]

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private struct Config {
        var w: Double = 600
        var keyboardShown = false
        var bottomHeight: Double = 0
        var contentHeight: Double = 40
        var botMenu: (w: Double, h: Double, pillX: Double, pillY: Double, pillW: Double, pillH: Double)?
        var attachW: Double = 40
        var attachH: Double = 40
        var hasChips = false
        var inField = false
        var sendW: Double = 40
        var sendH: Double = 40
        var fieldInset: Double = 4
        var fieldH: Double = 32
        var chipsH: Double = 40

        var value: Value {
            .record(LoomRecord([
                "w": .double(w), "keyboardShown": .bool(keyboardShown), "bottomHeight": .double(bottomHeight), "contentHeight": .double(contentHeight),
                "edge": .double(12), "gap": .double(10), "inputBottomInset": .double(12), "glassBottomMargin": .double(12), "keyboardInset": .double(3), "keyboardSide": .double(13),
                "hasBotMenu": .bool(botMenu != nil), "botW": .double(botMenu?.w ?? 0), "botH": .double(botMenu?.h ?? 0),
                "botPillX": .double(botMenu?.pillX ?? 0), "botPillY": .double(botMenu?.pillY ?? 0), "botPillW": .double(botMenu?.pillW ?? 0), "botPillH": .double(botMenu?.pillH ?? 0),
                "attachW": .double(attachW), "attachH": .double(attachH), "hasChips": .bool(hasChips), "inField": .bool(inField),
                "sendW": .double(sendW), "sendH": .double(sendH), "fieldInset": .double(fieldInset), "fieldH": .double(fieldH), "chipsH": .double(chipsH),
            ]))
        }

        func legacy() -> [String: CGRect] {
            var r: [String: CGRect] = [:]
            let edge = 12.0, gap = 10.0
            let bottomInset = keyboardShown ? bottomHeight : 0
            let contentY = bottomInset + 12
            let kgh = max(0, bottomHeight - 12)
            let kgy = keyboardShown ? 12 : -kgh
            let glass = CGRect(x: 13, y: kgy, width: w - 26, height: kgh)
            r["keyboardGlass"] = glass
            r["glass.keyboard"] = glass
            r["bottom"] = kgh > 6 ? glass.insetBy(dx: 3, dy: 3) : CGRect(x: glass.minX + 3, y: glass.minY, width: max(0, glass.width - 6), height: 0)
            r["content"] = CGRect(x: 0, y: contentY, width: w, height: contentHeight)
            var leftInset = 0.0
            if let botMenu {
                r["botMenu"] = CGRect(x: edge - botMenu.pillX, y: 0, width: botMenu.w, height: botMenu.h)
                r["glass.botMenu"] = CGRect(x: edge, y: contentY + botMenu.pillY, width: botMenu.pillW, height: botMenu.pillH)
                leftInset += botMenu.pillW + gap
            }
            let attachX = leftInset + edge
            let attach = CGRect(x: attachX, y: 0, width: attachW, height: attachH)
            r["attach"] = attach
            if !hasChips {
                r["glass.attach"] = CGRect(x: attach.minX, y: contentY, width: attach.width, height: attach.height)
            }
            let containerX = hasChips ? attachX : attach.maxX + gap
            let outside = hasChips || inField ? 0 : gap + sendW
            let containerWidth = w - edge - outside - containerX
            let field = CGRect(x: containerX, y: contentY, width: containerWidth, height: contentHeight)
            r["field"] = field
            r["glass.text"] = field
            let send: CGRect
            let voice: CGRect?
            if hasChips {
                send = CGRect(x: field.maxX - fieldInset - sendW, y: contentY + (chipsH - sendH) / 2, width: sendW, height: sendH)
                voice = inField ? CGRect(x: send.midX - sendW / 2, y: send.midY - fieldH / 2, width: sendW, height: fieldH) : nil
            } else if inField {
                send = CGRect(x: field.maxX - fieldInset - sendW, y: contentY, width: sendW, height: sendH)
                voice = CGRect(x: send.midX - sendW / 2, y: send.midY - fieldH / 2, width: sendW, height: fieldH)
            } else {
                send = CGRect(x: w - edge - sendW, y: contentY, width: sendW, height: sendH)
                voice = send
            }
            r["send"] = send
            r["glass.voice"] = voice
            return r
        }
    }

    private func sourceURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.loom")
    }

    private func compile() throws -> Document {
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let directory = sourceURL().deletingLastPathComponent()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: { path, _ in
            LoomModuleSource(id: path, text: try String(contentsOf: directory.appendingPathComponent(path), encoding: .utf8))
        })
        return try Document(data: document.encoded())
    }

    private func slots(_ runtime: LoomRuntime, width: Double) -> [String: CGRect] {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: Measurer())
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: width, height: 4096))
        var result: [String: CGRect] = [:]
        func collect(_ element: Element, origin: CGPoint) {
            let transparent = element.kind.isTransparent
            let frame = transparent ? CGRect(origin: origin, size: .zero) : element.frame.offsetBy(dx: origin.x, dy: origin.y)
            if !transparent, !element.style.id.isEmpty { result[element.style.id] = frame }
            for child in element.children { collect(child, origin: transparent ? origin : frame.origin) }
        }
        collect(runtime.root, origin: .zero)
        return result
    }

    private func assertMatches(_ config: Config, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let document = try compile()
        let runtime = LoomRuntime(document: document, trust: .app)
        XCTAssertTrue(runtime.handle("update", [config.value]), name, file: file, line: line)
        let actual = slots(runtime, width: config.w)
        let expected = config.legacy()
        XCTAssertEqual(Set(actual.keys), Set(expected.keys), "\(name): \(legacyBehaviors[5])", file: file, line: line)
        for (id, frame) in expected {
            guard let got = actual[id] else { continue }
            XCTAssertEqual(got.minX, frame.minX, accuracy: 0.0001, "\(name) \(id) x", file: file, line: line)
            XCTAssertEqual(got.minY, frame.minY, accuracy: 0.0001, "\(name) \(id) y", file: file, line: line)
            XCTAssertEqual(got.width, frame.width, accuracy: 0.0001, "\(name) \(id) width", file: file, line: line)
            XCTAssertEqual(got.height, frame.height, accuracy: 0.0001, "\(name) \(id) height", file: file, line: line)
        }
    }

    func testPlainInputMatchesLegacyLayout() throws {
        try assertMatches(Config(), legacyBehaviors[1])
        try assertMatches(Config(w: 433.5, contentHeight: 96), legacyBehaviors[3])
    }

    func testKeyboardGlassShownAndParked() throws {
        try assertMatches(Config(keyboardShown: true, bottomHeight: 120), legacyBehaviors[0])
        try assertMatches(Config(keyboardShown: false, bottomHeight: 120), legacyBehaviors[0])
        try assertMatches(Config(keyboardShown: true, bottomHeight: 16), legacyBehaviors[0])
        try assertMatches(Config(keyboardShown: true, bottomHeight: 0), legacyBehaviors[0])
    }

    func testBotMenuAndExpandedAttach() throws {
        try assertMatches(Config(botMenu: (w: 110, h: 40, pillX: 4, pillY: 0, pillW: 96, pillH: 40)), legacyBehaviors[2])
        try assertMatches(Config(botMenu: (w: 52, h: 44, pillX: 6, pillY: 2, pillW: 40, pillH: 40), attachH: 82), legacyBehaviors[2])
        try assertMatches(Config(attachW: 20), legacyBehaviors[2])
    }

    func testSendInsideFieldAndWithChips() throws {
        try assertMatches(Config(inField: true, sendW: 40, sendH: 40), legacyBehaviors[4])
        try assertMatches(Config(contentHeight: 120, hasChips: true, inField: false, sendW: 32, sendH: 32), legacyBehaviors[4])
        try assertMatches(Config(contentHeight: 120, hasChips: true, inField: true, sendW: 56, sendH: 32), legacyBehaviors[4])
        try assertMatches(Config(keyboardShown: true, bottomHeight: 80, botMenu: (w: 80, h: 40, pillX: 4, pillY: 0, pillW: 66, pillH: 40), inField: true, sendW: 56, sendH: 32), legacyBehaviors[4])
    }

    func testUpdatesReplaceTheGeometry() throws {
        let document = try compile()
        let runtime = LoomRuntime(document: document, trust: .app)
        XCTAssertTrue(runtime.handle("update", [Config(botMenu: (w: 110, h: 40, pillX: 4, pillY: 0, pillW: 96, pillH: 40)).value]))
        XCTAssertNotNil(slots(runtime, width: 600)["botMenu"], legacyBehaviors[2])
        XCTAssertTrue(runtime.handle("update", [Config(hasChips: true).value]))
        let after = slots(runtime, width: 600)
        XCTAssertNil(after["botMenu"], legacyBehaviors[2])
        XCTAssertNil(after["glass.attach"], legacyBehaviors[5])
        XCTAssertNil(after["glass.voice"], legacyBehaviors[5])
    }

    func testSourceAndBundledDocumentsAreLayoutOnly() throws {
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let bundledURL = sourceURL().deletingPathExtension().appendingPathExtension("loomb")
        for (name, document) in [("chat.input.loom", try compile()), ("chat.input.loomb", try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram)))] {
            XCTAssertTrue(document.functions.allSatisfy { $0.hasPrefix("chat") || $0.hasPrefix("ui.") }, "\(name): \(legacyBehaviors[6])")
            XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(name): \(legacyBehaviors[6])")
            XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(name): \(legacyBehaviors[6])")
        }
    }
}

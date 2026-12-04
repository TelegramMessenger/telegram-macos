import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputPanelsOwnLibraryTests: XCTestCase {
    private let behaviors = [
        "Each embedded panel uses its own library and ui.menu",
        "The embedded panels have no appear handler",
        "The embedded panels use only metadata supported by the embedded screen",
    ]

    private func sourceURL(_ name: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.\(name).loom")
    }

    func testSourceAndBundledDocumentsUseOnlyEmbeddedScreenCapabilities() throws {
        let libraries = LoomTelegramLibraries.registry()
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let panels = [("accessory", "chatAccessory."), ("chips", "chatChips."), ("staged", "chatStaged.")]

        for (name, prefix) in panels {
            let sourceURL = sourceURL(name)
            let bundledURL = sourceURL.deletingPathExtension().appendingPathExtension("loomb")
            let source = try String(contentsOf: sourceURL, encoding: .utf8)
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
            let bundled = try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))

            for (url, document) in [(sourceURL, compiled), (bundledURL, bundled)] {
                let file = url.lastPathComponent
                let unexpectedFunctions = document.functions.filter { !$0.hasPrefix(prefix) && $0 != "ui.menu" }
                XCTAssertEqual(unexpectedFunctions, [], "\(file): \(behaviors[0])")
                XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(file): \(behaviors[1])")
                XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(file): \(behaviors[2])")
            }
        }
    }

    func testSeededAccessoryMatchesLegacyUpdates() throws {
        let document = try bundledDocument("accessory")
        let size = CGSize(width: 380, height: 38)
        let cases = [
            (header: "Reply to Alice", message: "See you tomorrow", hasTap: true, quote: ""),
            (header: "Edit message", message: "See you at noon", hasTap: false, quote: ""),
            (header: "Quote from Alice", message: "the train leaves at nine sharp", hasTap: true, quote: "chatAccessory:quote:1"),
        ]
        for test in cases {
            let content = Value.record(LoomRecord([
                "line": .string("chatAccessory:line:1:76"), "lineX": .double(10), "lineY": .double(0), "lineH": .double(38),
                "header": span(test.header, weight: "medium", color: "#3e88f7ff"),
                "headerX": .double(18), "headerY": .double(2), "headerW": .double(160),
                "message": span(test.message, weight: "regular", color: "#000000ff"),
                "messageX": .double(18), "messageY": .double(19), "messageW": .double(245),
                "quote": .string(test.quote), "quoteX": .double(372), "quoteY": .double(2),
                "quoteW": .double(test.quote.isEmpty ? 0 : 6), "quoteH": .double(test.quote.isEmpty ? 0 : 6),
                "poll": .string(""), "pollX": .double(0), "pollY": .double(0), "pollW": .double(0), "pollH": .double(0),
                "label": .string("\(test.header). \(test.message)"),
            ]))
            let value = accessory(size: size, hasTap: test.hasTap, content: content)
            let beforeLayout = accessory(size: .zero, hasTap: test.hasTap, content: .string(""))
            assertSeedMatchesLegacy(document, state: "acc", value: value, earlierUpdates: [beforeLayout], size: size, at: test.header)
        }
    }

    func testSeededChipsMatchLegacyUpdateWithAndWithoutAttachLabel() throws {
        let document = try bundledDocument("chips")
        let chips: [Value] = [
            .record(LoomRecord([
                "id": .string("think"), "title": .string("Think"), "fg": .string("#3e88f7ff"), "bg": .string("#3e88f71f"), "hover": .string("#3e88f733"),
                "icon": .string("chatChips:sym:sparkles"), "iconW": .double(12), "iconH": .double(12), "iconY": .double(8), "textY": .double(6), "toggle": .bool(true),
            ])),
            .record(LoomRecord([
                "id": .string("model"), "title": .string("Model"), "fg": .string("#000000ff"), "bg": .string("#8e8e931f"), "hover": .string("#8e8e9333"),
                "icon": .string(""), "iconW": .double(0), "iconH": .double(0), "iconY": .double(14), "textY": .double(6), "toggle": .bool(false),
            ])),
        ]
        for label in ["Attach", ""] {
            let value = Value.record(LoomRecord([
                "attach": .string("chatChips:attach:1"), "attachW": .double(20), "attachH": .double(20),
                "attachX": .double(6), "attachY": .double(6), "attachLabel": .string(label), "chips": .list(chips),
            ]))
            let path = label.isEmpty ? "chips without attach label" : "chips with attach label"
            assertSeedMatchesLegacy(document, state: "c", value: value, size: CGSize(width: 380, height: 38), at: path)
        }
    }

    func testSeededStagedFilesMatchLegacyUpdate() throws {
        let document = try bundledDocument("staged")
        let files: [Value] = [
            .record(LoomRecord([
                "id": .int(1), "image": .bool(true), "w": .double(64),
                "thumb": .string("chatStaged:thumb:1:1"), "name": .string("photo.png"),
            ])),
            .record(LoomRecord([
                "id": .int(2), "image": .bool(false), "w": .double(200),
                "thumb": .string("chatStaged:icon:2:1"), "name": .string("schedule.pdf"),
                "info": .string("PDF · 2 KB"), "infoColor": .string("#8e8e93ff"), "nameY": .double(15), "infoY": .double(33),
            ])),
        ]
        let value = Value.record(LoomRecord([
            "files": .list(files), "bg": .string("#8e8e931f"), "remove": .string("chatStaged:remove"),
            "removeW": .double(8), "removeH": .double(8), "removeLabel": .string("Remove"), "reveal": .string("tile.2"),
        ]))
        assertSeedMatchesLegacy(document, state: "s", value: value, size: CGSize(width: 228, height: 80), at: "staged image and file")
    }

    private func bundledDocument(_ name: String) throws -> Document {
        let url = sourceURL(name).deletingPathExtension().appendingPathExtension("loomb")
        return try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
    }

    private func span(_ text: String, weight: String, color: String) -> Value {
        .list([.record(LoomRecord(["text": .string(text), "size": .double(13), "weight": .string(weight), "color": .string(color)]))])
    }

    private func accessory(size: CGSize, hasTap: Bool, content: Value) -> Value {
        .record(LoomRecord([
            "width": .double(Double(size.width)), "height": .double(Double(size.height)), "dismiss": .string("chatAccessory:dismiss:1"),
            "dismissX": .double(Double(size.width) - 30), "dismissY": .double(((Double(size.height) - 24) / 2).rounded()),
            "dismissW": .double(24), "dismissH": .double(24), "hasTap": .bool(hasTap),
            "dismissLabel": .string("Discard prepared content"), "content": content,
        ]))
    }

    private func assertSeedMatchesLegacy(_ document: Document, state: String, value: Value, earlierUpdates: [Value] = [], size: CGSize, at path: String) {
        let libraries = LoomTelegramLibraries.registry()
        let seeded = LoomRuntime(document: document, initialState: [state: value], libraries: libraries, trust: .app)
        let legacy = LoomRuntime(document: document, libraries: libraries, trust: .app)
        XCTAssertEqual(seeded.value(of: state), value, path)
        XCTAssertNotEqual(legacy.value(of: state), value, path)
        for update in earlierUpdates + [value] {
            XCTAssertTrue(legacy.handle("update", [update]), path)
            _ = legacy.flush()
        }
        for runtime in [seeded, legacy] {
            _ = runtime.flush()
            let engine = LayoutEngine(measurer: FixedMeasurer())
            engine.scale = 2
            runtime.root.invalidateSubtreeLayout()
            engine.layout(runtime.root, in: size)
        }
        assertTreesEqual(seeded.root, legacy.root, at: path)
    }

    private func assertTreesEqual(_ seeded: Element, _ legacy: Element, at path: String) {
        XCTAssertEqual(seeded.node, legacy.node, path)
        XCTAssertEqual(seeded.kind, legacy.kind, path)
        XCTAssertEqual(seeded.key, legacy.key, path)
        XCTAssertEqual(seeded.style.snapshot, legacy.style.snapshot, path)
        XCTAssertEqual(seeded.frame, legacy.frame, path)
        XCTAssertEqual(seeded.children.count, legacy.children.count, path)
        for (index, pair) in zip(seeded.children, legacy.children).enumerated() {
            assertTreesEqual(pair.0, pair.1, at: "\(path)/\(index)")
        }
    }
}

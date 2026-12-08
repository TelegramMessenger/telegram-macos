import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputRestOwnLibraryTests: XCTestCase {
    private typealias Handle = (name: String, arguments: [Value])

    func testSourceAndBundledDocumentsAreSelfContained() throws {
        let libraries = LoomTelegramLibraries.registry()
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let cases: [(String, LoomLibrary?)] = [
            ("paidstars", LoomTelegramLibraries.chatPaidStars),
            ("recording", nil),
            ("trimpill", nil),
            ("trimwave", nil),
            ("menu", LoomTelegramLibraries.chatInputMenu),
        ]

        for (name, library) in cases {
            let allowedFunctions = Set((library?.functions.map(\.name) ?? []) + ["ui.menu"])
            for (file, document) in try documents(named: name, libraries: libraries) {
                XCTAssertTrue(allowedFunctions.isSuperset(of: document.functions), "\(file): unsupported functions \(document.functions)")
                XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(file): unexpected appear handler")
                XCTAssertTrue((name == "paidstars" ? allowedMeta.union(["sensitive"]) : allowedMeta).isSuperset(of: document.meta.keys), "\(file): unsupported metadata \(document.meta.keys)")
            }
        }
    }

    func testPaidStarsSeedMatchesLegacyUpdate() throws {
        let record = Value.record([
            "price": .string("1.5K"), "icon": .string("chatPaidStars:star"),
            "iconW": .double(14), "iconH": .double(14), "textW": .double(22), "textH": .double(16),
            "w": .double(56), "h": .double(32), "scale": .double(2),
            "bg": .string("#3390ecff"), "fg": .string("#ffffffff"),
        ])
        let size = CGSize(width: 56, height: 32)
        try assertEquivalent("paidstars", initialState: ["p": record], initialSize: size, size: size,
                             legacyHandles: [("update", [record])], embeddedHandles: [])
    }

    func testRecordingInitialStateAndHandlesMatchLegacy() throws {
        let record = Value.record([
            "w": .double(380), "dot": .string("#3390ecff"), "fg": .string("#000000ff"),
            "timerX": .double(44), "timerY": .double(12), "desc": .string("Recording"),
            "descX": .double(150), "descY": .double(12), "descW": .double(210),
            "fadeFrom": .double(0), "fade": .int(1),
        ])
        try assertEquivalent("recording", size: CGSize(width: 380, height: 40), legacyHandles: [
            ("update", [record]), ("timer", [.string("0:03,47")]), ("blink", [.int(-1)]), ("blink", [.int(2)]),
        ])
    }

    func testTrimPillInitialStateAndUpdateMatchLegacy() throws {
        let record = Value.record([
            "icon": .string("chatTrim:101"), "iconX": .double(6), "iconY": .double(5),
            "iconW": .double(12), "iconH": .double(12), "text": .string("00:08"),
            "textX": .double(22), "textY": .double(3), "showText": .bool(true),
            "color": .string("#1f2233b3"), "w": .double(63), "h": .double(22),
        ])
        try assertEquivalent("trimpill", size: CGSize(width: 63, height: 22),
                             legacyHandles: [("update", [record])], expectedState: ["accessibilityDuration": .string("00:08")])
    }

    func testTrimWaveSizedInitialStateAndHandlesMatchLegacy() throws {
        let size = CGSize(width: 18, height: 34)
        let record = Value.record([
            "peaks": .list([0.0, 0.125, 0.25, 0.5, 0.75, 1.0].map(Value.double)),
            "width": .double(18), "height": .double(34), "lo": .double(4), "hi": .double(13),
            "outside": .string("#60708066"), "unplayed": .string("#ffffff80"), "played": .string("#ffffffff"),
        ])
        for progress in [0.0, 8.0] {
            let update: Handle = ("update", [record])
            let legacyHandles: [Handle] = [update, ("progress", [.double(progress)])]
            try assertEquivalent("trimwave", initialSize: size, size: size, legacyHandles: legacyHandles,
                                 embeddedHandles: progress == 0 ? [update] : legacyHandles)
        }
    }

    func testMenuInitialStateAndHandlesMatchLegacy() throws {
        let items = Value.list([.record(["title": .string("Send Without Sound"), "id": .int(0)])])
        try assertEquivalent("menu", size: .zero, legacyHandles: [
            ("menu", [items]), ("hovered", [.int(0)]), ("picked", [.int(0)]),
        ])
    }

    private func documents(named name: String, libraries: LoomLibraries) throws -> [(String, Document)] {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.\(name).loom")
        let bundledURL = sourceURL.deletingPathExtension().appendingPathExtension("loomb")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        let bundled = try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))
        return [(sourceURL.lastPathComponent, compiled), (bundledURL.lastPathComponent, bundled)]
    }

    private func assertEquivalent(_ name: String, initialState: [String: Value] = [:], initialSize: CGSize = .zero, size: CGSize,
                                  legacyHandles: [Handle], embeddedHandles: [Handle]? = nil, expectedState: [String: Value] = [:]) throws {
        let libraries = LoomTelegramLibraries.registry()
        for (file, document) in try documents(named: name, libraries: libraries) {
            let legacy = LoomRuntime(document: document, libraries: libraries, trust: .app)
            layout(legacy, size: .zero)
            layout(legacy, size: size)
            apply(legacyHandles, to: legacy, size: size, file: file)

            let embedded = LoomRuntime(document: document, initialState: initialState, libraries: libraries, trust: .app)
            layout(embedded, size: initialSize)
            if initialSize != size {
                layout(embedded, size: size)
            }
            apply(embeddedHandles ?? legacyHandles, to: embedded, size: size, file: file)

            for (slot, expected) in expectedState {
                XCTAssertEqual(embedded.value(of: slot), expected, "\(file): \(slot)")
            }
            assertTreesEqual(embedded.root, legacy.root, at: file)
        }
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func apply(_ handles: [Handle], to runtime: LoomRuntime, size: CGSize, file: String) {
        for (name, arguments) in handles {
            XCTAssertTrue(runtime.handle(name, arguments), "\(file): \(name)")
            layout(runtime, size: size)
        }
    }

    private func assertTreesEqual(_ embedded: Element, _ legacy: Element, at path: String) {
        XCTAssertEqual(embedded.node, legacy.node, path)
        XCTAssertEqual(embedded.kind, legacy.kind, path)
        XCTAssertEqual(embedded.key, legacy.key, path)
        XCTAssertEqual(embedded.style.snapshot, legacy.style.snapshot, path)
        XCTAssertEqual(embedded.frame, legacy.frame, path)
        XCTAssertEqual(embedded.children.count, legacy.children.count, path)
        for (index, pair) in zip(embedded.children, legacy.children).enumerated() {
            assertTreesEqual(pair.0, pair.1, at: "\(path)/\(index)")
        }
    }
}

import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import XCTest

final class LiveLibrariesBuildTests: XCTestCase {
    func testEveryTelegramStubPathIsDebugOnly() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = [
            "packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift",
            "Telegram-Mac/packages-integration/hooks/LoomUIActionsInstall.swift", "packages/AppWiring/Sources/AppWiring/LiveLoom.swift",
            "Telegram-Mac/packages-integration/hooks/LoomDebugPreview.swift"
        ]
        var checked = 0
        for file in files {
            let lines = try String(contentsOf: checkout.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "\n")
            for index in lines.indices where ["LoomLiveStubs", ".stubs", "registry(catalog", "repositoryPath = \"packages/LoomTelegram"].contains(where: { lines[index].contains($0) }) {
                checked += 1
                XCTAssertTrue(Self.isDebugOnly(lines, index), "\(file):\(index + 1) \(lines[index])")
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 5)
    }

    private static func isDebugOnly(_ lines: [String], _ target: Int) -> Bool {
        var stack: [Bool] = []
        for line in lines[..<target] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if ") {
                stack.append(trimmed == "#if DEBUG")
            } else if trimmed.hasPrefix("#else") || trimmed.hasPrefix("#elseif") {
                if !stack.isEmpty { stack[stack.count - 1] = false }
            } else if trimmed.hasPrefix("#endif") {
                _ = stack.popLast()
            }
        }
        return stack.contains(true)
    }
}

#if DEBUG
final class LiveLibrariesTests: XCTestCase {
    private let id = "demo.devflow"
    private var root: URL!
    private var catalog: URL!
    private var screen: URL!
    private var bundled: URL!
    private var savedCompile: ((String, String?, LoomLibraries?, LoomTrust) throws -> (document: Document, sourceMap: [Int32: Range<Int>]))!
    private var registry: LoomLiveRegistry?
    private var subscriptions: [LoomLiveRevisions.Subscription] = []
    private var events: [LoomLiveStubs.Event] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-live-libraries-\(UUID())")
        catalog = root.appendingPathComponent(LoomTelegramLibraries.repositoryPath)
        screen = root.appendingPathComponent("packages/DemoUI/Sources/DemoUI/Loom/\(id).loom")
        bundled = root.appendingPathComponent("bundle/\(id).loom")
        for folder in [catalog.deletingLastPathComponent(), screen.deletingLastPathComponent(), bundled.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(at: LoomTelegramLibraries.bundledCatalogURL, to: catalog)
        try Data("Text(\"bundled\")".utf8).write(to: bundled)
        try Data("""
        title "Demo"

        import demo

        state greeting = "…" from demo.greeting()

        on hello() { demo.hello("Ann") }

        Screen {
            SectionGap()
            Header(text: "demo.greeting()")
            Card {
                LinkRow(title: "Demo", id: "demo", value: "live")
                RowSeparator()
                Text(greeting).id("greeting")
            }
            Footer(text: "Declared live, no Swift yet.")
        }
        """.utf8).write(to: screen)
        try Data(#"{"libraries": {"demo.greeting": "Hello from the mock"}}"#.utf8).write(to: screen.deletingPathExtension().appendingPathExtension("mock.json"))
        savedCompile = LoomCompilation.compile
        LoomCompilation.compile = { try LoomCompilation.inProcess($0, prelude: $1, libraries: $2, trust: $3) }
    }

    override func tearDownWithError() throws {
        subscriptions.removeAll()
        registry = nil
        LoomCompilation.compile = savedCompile
        try? FileManager.default.removeItem(at: root)
    }

    private func waitUntil(_ predicate: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while !predicate() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return predicate()
    }

    private func declareDemo() throws {
        var libraries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [[String: Any]])
        libraries.append([
            "name": "demo",
            "summary": "A library function written live, before its Swift.",
            "functions": [
                ["name": "greeting", "kind": "source", "access": "app", "returnType": "string", "summary": "Source: a greeting for the signed-in user."],
                ["name": "hello", "parameters": ["name"], "kind": "action", "access": "app", "summary": "Says hello."]
            ]
        ])
        try JSONSerialization.data(withJSONObject: libraries, options: [.prettyPrinted]).write(to: catalog, options: .atomic)
    }

    private func makeRegistry() -> LoomLiveRegistry {
        let catalog = self.catalog!
        let registry = LoomLiveRegistry(root: root, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(),
                                        librariesPath: LoomTelegramLibraries.repositoryPath,
                                        readLibraries: { (try? Data(contentsOf: catalog)).flatMap { try? LoomTelegramLibraries.registry(catalog: $0) } },
                                        tooling: .telegram)
        self.registry = registry
        subscriptions.append(registry.revisions.subscribe(id: id) {})
        registry.register(id: id, bundledSource: bundled)
        return registry
    }

    private func document(_ registry: LoomLiveRegistry) -> Document? {
        registry.revisions.snapshot(for: id)?.document
    }

    private func view(_ document: Document, libraries: LoomLibraries) -> LoomView {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 320, height: 120), trust: .app, startsSources: true)
        view.updateNow()
        return view
    }

    func testADeclarationAddedLiveRunsWithMockDataUntilItsSwiftArrives() throws {
        let registry = makeRegistry()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertNil(document(registry), "demo.greeting is not declared yet")

        try declareDemo()
        XCTAssertTrue(waitUntil { document(registry) != nil })
        XCTAssertTrue(registry.declarationsChanged)
        let live = try XCTUnwrap(document(registry))

        let stubs = LoomLiveStubs(registry: registry, screenID: { [id] _ in id }, report: { [weak self] event, _ in self?.events.append(event) })
        let app = LoomTelegramLibraries.registry()
        XCTAssertNil(app.function("demo.greeting"), "the running app was built without the declaration")
        app.stubs = { stubs.libraries }
        let stubbed = view(live, libraries: app)
        XCTAssertEqual(stubbed.runtime.value(of: "greeting"), .string("Hello from the mock"))
        XCTAssertEqual(stubbed.element(id: "greeting")?.style.text, "Hello from the mock")

        XCTAssertTrue(stubbed.runtime.handle("hello"))
        XCTAssertEqual(events.last?.line, "stub: demo.hello(\"Ann\")")
        XCTAssertEqual(events.last?.screen, id)

        let built = try LoomTelegramLibraries.registry(catalog: Data(contentsOf: catalog))
        built.stubs = { stubs.libraries }
        built.implementSource("demo.greeting") { _, _, emit in
            emit(.string("Hello from Swift"))
            return {}
        }
        events.removeAll()
        let real = view(live, libraries: built)
        XCTAssertEqual(real.runtime.value(of: "greeting"), .string("Hello from Swift"))
        XCTAssertFalse(events.contains { $0.function == "demo.greeting" })
    }

    func testAnInvalidCatalogKeepsTheLastDeclarations() throws {
        let registry = makeRegistry()
        try declareDemo()
        XCTAssertTrue(waitUntil { document(registry) != nil })
        let revision = registry.revisions.snapshot(for: id)?.revision
        try Data("[{\"name\": \"demo\"".utf8).write(to: catalog, options: .atomic)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertNotNil(registry.libraries.function("demo.greeting"))
        XCTAssertEqual(registry.revisions.snapshot(for: id)?.revision, revision)
    }

    func testTheCheckoutCatalogParsesLikeTheBundledOne() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let parsed = try LoomTelegramLibraries.registry(catalog: Data(contentsOf: checkout.appendingPathComponent(LoomTelegramLibraries.repositoryPath)))
        XCTAssertTrue(parsed.libraries == LoomTelegramLibraries.registry().libraries)
    }
}
#endif

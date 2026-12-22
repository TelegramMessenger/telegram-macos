import XCTest
import LoomCompiler
import LoomCompilerContract
import LoomCompilerCore
import LoomCore

final class LoomSourceCompilerTests: XCTestCase {
    private func compile(_ source: String, _ profile: LoomCompileProfile = .widget, trust: LoomTrust? = nil, modules: LoomModuleResolver? = nil) -> (bytes: Data?, map: Data?, warnings: Data?, message: String?, line: Int32, column: Int32) {
        LoomSourceCompiler.compile(Data(source.utf8), profile: profile, trust: Int32((trust ?? profile.trustCeiling).rawValue), modules: modules, sourceID: "documents/main.loom")
    }

    private func refusal(_ source: Data, _ profile: LoomCompileProfile, trust: Int32) -> String? {
        let output = LoomSourceCompiler.compile(source, profile: profile, trust: trust)
        XCTAssertNil(output.bytes)
        XCTAssertNil(output.map)
        XCTAssertNil(output.warnings)
        return output.message
    }

    func testSmallWidgetReturnsACheckedDocumentSourceMapAndWarnings() throws {
        let source = "state n = 1\nVStack {\n    Text(\"a\").frame(height: 20).padding(bottom: 4)\n    Button(\"b\") { n += 1 }\n}"
        let output = compile(source)
        XCTAssertNil(output.message)
        let document = try Document(data: XCTUnwrap(output.bytes))
        XCTAssertNil(LoomWidgetProfile.violation(document))
        let map = try XCTUnwrap(output.map)
        let ranges = try XCTUnwrap(LoomCompilerXPCInterface.decodeSourceMap(map, nodeCount: document.nodes.count, sourceUTF16Count: source.utf16.count))
        XCTAssertFalse(ranges.isEmpty)
        let warnings = try XCTUnwrap(LoomCompilerXPCInterface.decodeWarnings(output.warnings, source: source))
        XCTAssertEqual(warnings.map(\.line), [3])
        XCTAssertEqual(warnings.map(\.column), [33])
        XCTAssertTrue(warnings.first?.message.contains("margin") == true, "\(warnings)")
        XCTAssertEqual(LoomCompilerXPCInterface.decodeWarnings(output.warnings, source: "")?.count, 0, "a location outside the source is dropped")
    }

    func testMalformedSourceReportsItsLocation() {
        let unknown = compile("VStack {\n  Foo()\n}")
        XCTAssertNil(unknown.bytes)
        XCTAssertEqual(unknown.line, 2)
        XCTAssertEqual(unknown.column, 3)
        XCTAssertTrue(unknown.message?.contains("unknown view Foo") == true, unknown.message ?? "")
        XCTAssertNil(compile("VStack {").bytes)
        XCTAssertNotNil(compile("VStack {").message)
        XCTAssertEqual(refusal(Data([0xff, 0xfe]), .plugin, trust: 1), "bad request")
        XCTAssertEqual(refusal(Data("Text(\"a\u{0}\")".utf8), .widget, trust: 0), "widgets require at most 64 KiB of Loom source")
    }

    func testSourceAndPreludeLimits() {
        let large = Data(repeating: 0x20, count: LoomCompilerXPCInterface.maximumSourceBytes + 1)
        XCTAssertEqual(refusal(large, .plugin, trust: 1), "input too large")
        XCTAssertEqual(refusal(Data(repeating: 0x20, count: LoomWidgetProfile.maximumSourceBytes + 1), .widget, trust: 0), "widgets require at most 64 KiB of Loom source")
        let prelude = Data(repeating: 0x20, count: LoomCompilerXPCInterface.maximumPreludeBytes + 1)
        XCTAssertEqual(LoomSourceCompiler.compile(Data("Text(\"a\")".utf8), profile: .screen, prelude: prelude, trust: 1).message, "input too large")
    }

    func testModulesComeOnlyFromTheResolver() {
        let source = "import parts from \"./parts.loom\"\nparts.Tile()"
        XCTAssertTrue(compile(source).message?.contains("require a resolver") == true)
        let refused = compile(source, .plugin) { _, _ in throw CocoaError(.fileReadNoPermission) }
        XCTAssertNil(refused.bytes)
        XCTAssertEqual(refused.line, 1)
        XCTAssertTrue(refused.message?.hasPrefix("./parts.loom: ") == true, refused.message ?? "")

        var requests: [String] = []
        let resolver: LoomModuleResolver = { path, importer in
            requests.append("\(importer ?? "") \(path)")
            return LoomModuleSource(id: "documents/parts.loom", text: "component Tile { Text(\"Notes\") }")
        }
        for path in ["/etc/parts.loom", "https://example.com/parts.loom", "./parts.loomb"] {
            XCTAssertNil(compile("import parts from \"\(path)\"\nparts.Tile()", .plugin, modules: resolver).bytes, path)
        }
        XCTAssertEqual(requests, [])
        XCTAssertNotNil(compile(source, .plugin, modules: resolver).bytes)
        XCTAssertEqual(requests, ["documents/main.loom ./parts.loom"])
    }

    func testImportBudgets() {
        func imports(_ count: Int) -> String {
            (0..<count).map { "import \"./m\($0).loom\"" }.joined(separator: "\n") + "\nText(\"a\")"
        }
        func modules(padding: Int = 0) -> LoomModuleResolver {
            { path, _ in
                let name = path.dropFirst(2).dropLast(5)
                return LoomModuleSource(id: path, text: "let \(name) = 1" + String(repeating: " ", count: padding))
            }
        }
        let maximum = LoomWidgetProfile.maximumPackageDocuments - 1
        XCTAssertNil(compile(imports(maximum), modules: LoomSourceCompiler.widgetModules(modules())).message)
        let documents = compile(imports(maximum + 1), modules: LoomSourceCompiler.widgetModules(modules()))
        XCTAssertNil(documents.bytes)
        XCTAssertTrue(documents.message?.contains("at most 24 documents and 256 KiB") == true, documents.message ?? "")
        let bytes = compile(imports(5), modules: LoomSourceCompiler.widgetModules(modules(padding: 60 << 10)))
        XCTAssertTrue(bytes.message?.contains("at most 24 documents and 256 KiB") == true, bytes.message ?? "")
        let single = compile(imports(1), modules: LoomSourceCompiler.widgetModules(modules(padding: 64 << 10)))
        XCTAssertTrue(single.message?.contains("at most 64 KiB each") == true, single.message ?? "")

        XCTAssertNil(compile(imports(64), .plugin, modules: modules()).message)
        let plugin = compile(imports(65), .plugin, modules: modules())
        XCTAssertNil(plugin.bytes)
        XCTAssertTrue(plugin.message?.contains("module source limit exceeded") == true, plugin.message ?? "")
    }

    func testSourceMapRejectsBadNodeIndices() {
        for map in [[2: 0..<1], [-1: 0..<1], [Int32.max: 0..<1]] as [[Int32: Range<Int>]] {
            XCTAssertNil(LoomCompilerXPCInterface.decodeSourceMap(LoomCompilerXPCInterface.encodeSourceMap(map), nodeCount: 2, sourceUTF16Count: 4))
        }
        let map: [Int32: Range<Int>] = [0: 0..<4, 1: 1..<2]
        XCTAssertEqual(LoomCompilerXPCInterface.decodeSourceMap(LoomCompilerXPCInterface.encodeSourceMap(map), nodeCount: 2, sourceUTF16Count: 4), map)
    }

    func testForgedTrustIsRefused() {
        let source = Data("Text(\"a\")".utf8)
        let app = Int32(LoomTrust.app.rawValue), user = Int32(LoomTrust.user.rawValue)
        XCTAssertEqual(refusal(source, .plugin, trust: app), "bad request")
        XCTAssertEqual(refusal(source, .widget, trust: app), "bad request")
        XCTAssertEqual(refusal(source, .widget, trust: user), "bad request")
        for trust in [-1, 3, 256, 258, Int32.max] as [Int32] {
            for profile in [LoomCompileProfile.screen, .plugin, .widget] { XCTAssertEqual(refusal(source, profile, trust: trust), "bad request") }
        }
        let privileged = "import account\nButton(\"Log out\") { account.logout() }"
        XCTAssertTrue(compile(privileged, .screen, trust: .user).message?.contains("needs app access") == true)
        XCTAssertNil(compile(privileged, .plugin).bytes)
        XCTAssertNil(compile("import plugin\nButton(\"x\") { plugin.copyText(\"a\") }").bytes, "widgets have no plugin library")
        XCTAssertNotNil(compile("import plugin\nButton(\"x\") { plugin.copyText(\"a\") }", .plugin).bytes)
    }

    func testExternalBytecodeIsRefused() throws {
        let binary = try LoomCompiler.compile("Text(\"Loom\")").encoded()
        XCTAssertEqual(refusal(binary, .widget, trust: 0), "widgets require at most 64 KiB of Loom source")
        XCTAssertNotNil(refusal(binary, .plugin, trust: 1))
        XCTAssertNotNil(refusal(binary, .screen, trust: 1))
        let modules: LoomModuleResolver = { path, _ in LoomModuleSource(id: path, text: String(decoding: binary, as: UTF8.self)) }
        let source = "import \"./parts.loom\"\nText(\"a\")"
        let widget = compile(source, modules: LoomSourceCompiler.widgetModules(modules))
        XCTAssertNil(widget.bytes)
        XCTAssertTrue(widget.message?.contains("widget modules are Loom source") == true, widget.message ?? "")
        XCTAssertNil(compile(source, .plugin, modules: modules).bytes)
    }
}

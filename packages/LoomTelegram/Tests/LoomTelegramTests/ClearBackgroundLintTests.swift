import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ClearBackgroundLintTests: XCTestCase {
    private func compile(_ source: String) throws -> Document {
        try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
    }

    func testClearDocumentRejectsOpaqueScreenWrappers() {
        for wrapper in ["Screen", "FillScreen"] {
            let source = """
            meta background = "clear"
            \(wrapper) {
                ZStack { Rect().fillWidth().frame(height: 10) }.fillWidth().fillHeight()
            }
            """
            XCTAssertThrowsError(try compile(source), wrapper) { error in
                XCTAssertTrue("\(error)".contains("meta background"), "\(error)")
            }
        }
    }

    func testClearDocumentAcceptsBareStack() throws {
        _ = try compile("""
        meta background = "clear"
        ZStack(alignment: .top) { Rect().fillWidth().frame(height: 10) }.fillWidth().fillHeight()
        """)
    }

    func testOpaqueDocumentKeepsScreen() throws {
        _ = try compile("""
        Screen { Rect().fillWidth().frame(height: 10) }
        """)
    }

    func testClearDocumentMayDefineItsOwnScreen() throws {
        _ = try compile("""
        meta background = "clear"
        component Screen() { ZStack { content }.fillWidth().fillHeight() }
        Screen { Rect().fillWidth().frame(height: 10) }
        """)
    }

    func testShippedClearDocumentsDoNotUseScreen() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let files = FileManager.default.enumerator(at: packages, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "loom" && !$0.path.contains("/.build/") } ?? []
        XCTAssertFalse(files.isEmpty)
        let wrapper = try NSRegularExpression(pattern: #"^\s*(Screen|FillScreen)\s*(\{|\()"#, options: .anchorsMatchLines)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains("meta background = \"clear\"") else { continue }
            XCTAssertNil(wrapper.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)), file.lastPathComponent)
        }
    }
}

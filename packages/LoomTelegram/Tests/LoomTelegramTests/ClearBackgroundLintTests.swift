import XCTest

final class ClearBackgroundLintTests: XCTestCase {
    func testShippedClearDocumentsDoNotUseScreen() throws {
        let files = featureLoomFiles()
        XCTAssertFalse(files.isEmpty)
        let wrapper = try NSRegularExpression(pattern: #"^\s*(Screen|FillScreen)\s*(\{|\()"#, options: .anchorsMatchLines)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains("meta background = \"clear\"") else { continue }
            XCTAssertNil(wrapper.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)), file.lastPathComponent)
        }
    }
}

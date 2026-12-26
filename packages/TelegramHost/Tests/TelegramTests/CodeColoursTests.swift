import CodeHighlightXPC
import Foundation
import IsolatedProcess
import PlatformServices
import XCTest

final class CodeColoursTests: XCTestCase {
    private let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private let helper = IsolatedHelper.codeHighlight

    override func setUpWithError() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: programs.appendingPathComponent(helper.name).path), "needs \(helper.name)")
    }

    private func colours(of code: String, from folder: URL) -> [CodeHighlightSpan]? {
        let platform = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: folder))
        let client = CodeHighlightClient { [helper] in platform.isolatedService(helper) }
        let answered = expectation(description: "colours")
        var colours: [CodeHighlightSpan]?
        client.highlight(code: code, language: "swift") {
            colours = $0
            answered.fulfill()
        }
        wait(for: [answered], timeout: 30)
        return colours
    }

    func testTheProgramColoursCodeWithTheHelperBesideIt() throws {
        for file in helper.files {
            let kind = try? FileManager.default.attributesOfItem(atPath: programs.appendingPathComponent(file).path)[.type] as? FileAttributeType
            XCTAssertEqual(kind, .typeRegular, "\(file) is not beside the program, or it is a link, which \(helper.name) doesn't read")
        }
        let code = "let value = 42"
        let colours = try XCTUnwrap(colours(of: code, from: programs), "\(helper.name) gave no colours")
        let texts = Dictionary(colours.map { ($0.kind, (code as NSString).substring(with: $0.range)) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(texts[.keyword], "let")
        XCTAssertEqual(texts[.number], "42")
    }

    func testWithoutItsGrammarsTheHelperGivesNoColours() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("colours-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: programs.appendingPathComponent(helper.name), to: folder.appendingPathComponent(helper.name))
        XCTAssertNil(colours(of: "let value = 42", from: folder))
    }
}

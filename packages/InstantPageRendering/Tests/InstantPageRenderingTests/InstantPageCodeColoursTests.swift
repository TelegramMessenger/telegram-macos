import CodeHighlightXPC
import Foundation
import InAppSettings
import PlatformServices
import TelegramCore
import XCTest
@testable import InstantPageRendering

final class InstantPageCodeColoursTests: XCTestCase {
    func testCodeInAnArticleGetsItsColours() throws {
        let helpers = HeadlessIsolatedHelpers(), platform = Platform.current, code = "let answer = \(Int.random(in: 1 ... .max))"
        let keyword = [0, 3, UInt32(CodeHighlightTokenKind.allCases.firstIndex(of: .keyword)! + 1)].flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: UInt32(value) >> ($0 * 8)) } }
        helpers.handle(IsolatedHelper.codeHighlight.name) { _, answer in answer(.reply(Data(keyword))) }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        defer { Platform.install(platform) }
        let theme = instantPageThemeForType(.light, settings: .defaultSettings), coloured = expectation(forNotification: instantPageCodeHighlightDidUpdate, object: nil)
        func colours() throws -> [PlatformColor?] {
            let items = instantPageTestLayout([.preformatted(text: .plain(code), language: "Swift")], theme: theme).items
            let block = try XCTUnwrap(items.compactMap { if case let .codeBlock(item) = $0 { item } else { nil } }.first)
            return block.textItem.text.spans.map(\.color)
        }
        XCTAssertEqual(try colours().count, 1)
        wait(for: [coloured], timeout: 10)
        let now = try colours()
        XCTAssertEqual(now.count, 2)
        XCTAssertEqual(now.first, PlatformColor(theme.linkColor.cgColor))
    }
}

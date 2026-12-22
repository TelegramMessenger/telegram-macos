import InstantPageRendering
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import InstantPageUI

final class InstantPageTaskListTests: XCTestCase {
    private func built(ordered: Bool) -> InstantPageSource {
        let items: [InstantPageListItem] = [
            .text(.plain("shipped"), "\u{001f}tg-md-task:checked", true),
            .text(.plain("pending"), "\u{001f}tg-md-task:unchecked", nil)
        ]
        let page = InstantPage(blocks: [.list(items: items, ordered: ordered)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        return InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil)))
    }

    func testTaskItemsKeepTheirStateInsteadOfAMarker() {
        for ordered in [false, true] {
            let source = built(ordered: ordered)
            let checked: [Value?] = source.blocks.map { block in
                if case let .record(record) = block { return record["checked"] }
                return nil
            }
            XCTAssertEqual(checked, [.bool(true), .bool(false)])
            XCTAssertEqual(source.lists, [.list(ordered ? [.null, .null] : [])])
        }
    }

    func testTaskItemsSpeakTheirState() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "instantPage.article", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: Data(contentsOf: url), limits: .bundled)
        for ordered in [false, true] {
            let doc = built(ordered: ordered).document(theme: instantPageThemeForType(.light, settings: .defaultSettings), ring: .black)
            let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), initialState: ["doc": .record(LoomRecord(doc))], lazy: false, trust: .app)
            _ = runtime.flush()
            var spoken: [String] = []
            runtime.root.forEachDescendant { element in
                if element.style.accessibilityRole == "staticText", !element.style.accessibilityLabel.isEmpty { spoken.append(element.style.accessibilityLabel) }
            }
            XCTAssertEqual(spoken, ["VoiceOver.Common.Checked", "VoiceOver.Common.Unchecked"])
        }
    }
}

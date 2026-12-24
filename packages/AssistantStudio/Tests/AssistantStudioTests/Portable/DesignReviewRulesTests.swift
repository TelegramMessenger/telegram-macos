import Foundation
import XCTest
@testable import AssistantStudio

final class DesignReviewRulesTests: XCTestCase {
    static let allRulesViolationSource = """
        state items = nil from demo.items()
        Screen {
            VStack(spacing: 7) {
                for item in items key item.id {
                    Row(id: item.id) { RowTitle(text: item.title) }.animation(duration: 0.3)
                }
            }
            Card {
                Card { Text("Hello there friend") }
            }
            Text("\\(count)").keyframes(scale: [1, 1.18, 1], restart: count)
            Rect().fillWidth().fillHeight().mask(image: "icon.back")
            Text("x").color("#3478F6").padding(h: 20)
            HStack { }.animation(duration: 0.6)
        }
        """

    func testAllRulesOfflineAndValidJSON() {
        let bad = Self.allRulesViolationSource
        let found = LoomDesignReview.findings(bad)
        XCTAssertEqual(Set(found.map(\.rule)), Set(LoomDesignReview.rules.map(\.id)))
        let ids = Set(LoomDesignReview.rules.map(\.id))
        XCTAssertEqual(ids.count, 10)
        XCTAssertTrue(found.allSatisfy { JSONSerialization.isValidJSONObject($0.json) })
        let clean = """
        state items = nil from demo.items()
        Screen {
            if items == nil { LoadingState() } else {
                SectionGap()
                Card {
                    for item in items key item.id {
                        Row(id: item.id) { RowTitle(text: item.title) }.transition("|fade/0.1/easeOut")
                    }
                }
            }
            Text("\\(count)").counter().animation(duration: 0.25)
        }
        """
        XCTAssertEqual(LoomDesignReview.findings(clean).map(\.rule), [])
    }
}

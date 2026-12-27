import XCTest
@testable import StoryViewerPolicy

final class StoryViewerListsTests: XCTestCase {
    private func shown(_ steps: [(inContacts: Bool, query: String)]) -> [[String]] {
        let viewers = ["Alice", "Alex", "Bob", "Alina"], contacts = ["Alice", "Bob"]
        var lists = StoryViewerLists(viewers)
        return steps.map { step in
            lists.open(contacts: step.inContacts, searching: !step.query.isEmpty) { parent in
                if step.query.isEmpty { return step.inContacts ? viewers.filter(contacts.contains) : viewers }
                return (parent ?? (step.inContacts ? contacts : viewers)).filter { $0.lowercased().hasPrefix(step.query) }
            }
        }
    }

    func testCorrectingATypoBringsTheViewerBack() {
        XCTAssertEqual(shown([(false, "alicx"), (false, "alic"), (false, "al")]), [[], ["Alice"], ["Alice", "Alex", "Alina"]])
        XCTAssertEqual(shown([(true, ""), (true, "alicx"), (true, "alic"), (true, "")]), [["Alice", "Bob"], [], ["Alice"], ["Alice", "Bob"]])
    }

    func testSearchKeptWhileSwitchingToContactsFindsOnlyContacts() {
        XCTAssertEqual(shown([(false, "al"), (true, "al"), (false, "al")]), [["Alice", "Alex", "Alina"], ["Alice"], ["Alice", "Alex", "Alina"]])
    }
}

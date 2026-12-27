import XCTest
@testable import StoryViewerPolicy

final class StoryViewerListsTests: XCTestCase {
    private func shown(_ steps: [(inContacts: Bool, query: String)]) -> [[String]] {
        var lists = StoryViewerLists(["Alice", "Alex", "Bob", "Alina"])
        return steps.map { step in
            lists.open(contacts: step.inContacts, searching: !step.query.isEmpty) { parent in
                if step.query.isEmpty { return step.inContacts ? ["Alice", "Bob"] : parent ?? [] }
                return parent.map { $0.filter { $0.lowercased().hasPrefix(step.query) } } ?? ["contacts from the server"]
            }
        }
    }

    func testCorrectingATypoBringsTheViewerBack() {
        XCTAssertEqual(shown([(false, "alicx"), (false, "alic"), (false, "al")]), [[], ["Alice"], ["Alice", "Alex", "Alina"]])
        XCTAssertEqual(shown([(true, ""), (true, "alicx"), (true, "alic"), (true, "")]), [["Alice", "Bob"], [], ["Alice"], ["Alice", "Bob"]])
    }

    func testSearchKeptWhileSwitchingToContactsFindsOnlyContacts() {
        XCTAssertEqual(shown([(false, "al"), (true, "al"), (true, ""), (true, "al"), (false, "al")]),
                       [["Alice", "Alex", "Alina"], ["contacts from the server"], ["Alice", "Bob"], ["Alice"], ["Alice", "Alex", "Alina"]])
    }
}

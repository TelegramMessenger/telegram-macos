@testable import ClientApp
import XCTest

final class ClientPrivacyRulesTests: XCTestCase {
    func testEveryRuleOpensAndClosesItsLists() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        for (kind, title, lists) in [("phoneNumber", "Phone Number", 1), ("presence", "Last Seen & Online", 2), ("groupInvitations", "Groups & Channels", 2), ("voiceCalls", "Calls", 4), ("profilePhoto", "Profile Photos", 1), ("bio", "Bio", 1),
                                     ("gifts", "Gifts", 2), ("birthday", "Birthday", 2), ("savedMusic", "Saved Music", 1), ("forwards", "Forwarded Messages", 1), ("voiceMessages", "Voice Messages", 0)] {
            try sample.open(kind, title)
            let shown = ["disable", "enable", "p2p.disable", "p2p.enable"].filter(sample.shows)
            XCTAssertEqual(shown.count, lists, kind)
            for list in shown {
                try sample.tap(list)
                try sample.settle("list \(list) of \(kind)") { sample.shows("add") }
                try sample.back(title)
            }
            try sample.back("Privacy and Security")
        }
        try sample.leave()
    }

    func testPeopleArePickedRemovedAndSaved() throws {
        let sample = try SampleApp(self)
        try sample.open("privacy", "Privacy and Security")
        try sample.settle("summary") { sample.texts("presence") == ["Last Seen & Online", "My Contacts (-2, +1)"] }
        try sample.open("presence", "Last Seen & Online")
        try sample.settle("counts") { sample.texts("disable") == ["Never Share With", "2 users"] }
        try sample.open("disable", "Never Share With")
        XCTAssertTrue(sample.shows("Ada Park") && sample.shows("Tomas Berg"))
        try sample.sheet("add", "Never Share With", close: "modal-primary") {
            try sample.settle("chosen people") { sample.texts().filter { ["Ada", "Tomas"].contains($0) } == ["Ada", "Tomas"] }
            for name in ["Tomas Berg", "Design Review", "Oskar Holm"] { try sample.tap(name) }
        }
        try sample.settle("picked people") { sample.shows("Oskar Holm") && sample.shows("Design Review") && !sample.shows("Tomas Berg") }
        try sample.act("Edit")
        try sample.tap("icon.deleteItem")
        try sample.settle("removed person") { !sample.shows("Ada Park") }
        try sample.act("Done")
        try sample.back("Last Seen & Online")
        try sample.settle("new counts") { sample.texts("disable") == ["Never Share With", "7 users"] && sample.texts("enable").last == "Add Users" }
        try sample.back("Privacy and Security")
        try sample.settle("new summary") { sample.texts("presence") == ["Last Seen & Online", "My Contacts (-7)"] }
        try sample.open("groupInvitations", "Groups & Channels")
        try sample.open("enable", "Always Allow")
        try sample.sheet("add", "Always Allow", close: "modal-primary") { try sample.tap("Premium Users") }
        try sample.back("Groups & Channels")
        try sample.back("Privacy and Security")
        try sample.settle("summary without premium users") { sample.texts("groupInvitations") == ["Groups & Channels", "My Contacts (+1)"] }
    }
}

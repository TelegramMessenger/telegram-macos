@testable import ClientApp
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientSearchTests: XCTestCase {
    private func search(_ text: String) throws -> SampleApp {
        let sample = try SampleApp(self)
        try sample.tap("settings-close")
        try sample.tap("search")
        try sample.settle("search") { sample.shows("search-tabs") }
        sample.type(text)
        return sample
    }

    private func found(_ sample: SampleApp) -> [String] {
        var texts: [String] = []
        sample.app.screens["search"]?.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        return texts
    }

    func testTheColumnIsTheAppsTabsAndResultsWithoutFilterChips() throws {
        let sample = try search("the")
        try sample.settle("results") { found(sample).contains { $0.hasPrefix("Morning!") } }
        XCTAssertFalse(sample.shows("filters"))
        XCTAssertFalse(sample.shows("filter.chat"))
    }

    func testTheArrowOnAFoundChatSearchesOnlyThereAndShowsBothSides() throws {
        let sample = try search("mira")
        try sample.settle("chat") { found(sample).contains("Mira Lindqvist") }
        let mira = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2)).toInt64()
        XCTAssertEqual(sample.app.screens["search"]?.emitted?("control", [.string("peer.\(mira)")]), true)
        try sample.settle("cleared") { sample.app.window?.value("search").asString == "" }
        sample.type("the")
        try sample.settle("messages") { found(sample).contains { $0.hasPrefix("Yes. This list") } && found(sample).contains { $0.hasPrefix("Morning!") } && !found(sample).contains("Looks right to me") }
    }
}

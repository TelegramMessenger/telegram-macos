import XCTest
@testable import LoomPlugins

final class PluginCatalogLinkTests: XCTestCase {
    func testShortNamesOpenOfficialPlugins() {
        XCTAssertEqual(LoomPluginInterface.catalogID(fromLink: "tg://plugins?name=terminal"), "org.telegram.loom.terminal")
        XCTAssertEqual(LoomPluginInterface.catalogID(fromLink: "TG://plugins?name=terminal"), "org.telegram.loom.terminal")
        XCTAssertEqual(LoomPluginInterface.catalogID(fromLink: "tg://PLUGINS?name=terminal"), "org.telegram.loom.terminal")
        XCTAssertEqual(LoomPluginInterface.catalogID(fromLink: "tg://plugins?terminal"), "org.telegram.loom.terminal")
        XCTAssertEqual(LoomPluginInterface.catalogID(fromLink: "tg://plugins?=terminal"), "org.telegram.loom.terminal")
        XCTAssertEqual(LoomPluginInterface.catalogID(fromLink: "tg://plugins?id=com.example.notes"), "com.example.notes")
    }

    func testMalformedLinksAreIgnored() {
        for link in ["tg://plugins", "tg://plugins?name=", "tg://plugins?name=a.b", "tg://plugins?name=terminal&id=x.y",
                     "tg://plugins?id=single", "tg://plugins/extra?name=terminal", "tg://plugins?name=terminal#x",
                     "tg://plugin?name=terminal", "https://plugins?name=terminal", "tg://plugins?name=Ter minal",
                     "tg://plugins?name=" + String(repeating: "a", count: 600)] {
            XCTAssertNil(LoomPluginInterface.catalogID(fromLink: link), link)
        }
    }
}

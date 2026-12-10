import Foundation
import XCTest
@testable import LoomPlugins

final class PluginTabIconTests: XCTestCase {
    private typealias JSON = [String: Any]

    private func manifest(_ entries: [JSON]) throws -> LoomPluginManifest {
        let json: JSON = [
            "format": 1, "id": "org.example.tabicon", "name": "Tab Icon", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "ui.page", "required": true, "reason": "Needed for the test"]],
            "extensions": entries
        ]
        let manifest = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONSerialization.data(withJSONObject: json))
        try manifest.validate()
        return manifest
    }

    func testATabEntryCarriesItsSymbolNameToTheContribution() throws {
        let manifest = try manifest([["id": "main-tab", "point": "tab", "document": "main", "title": "My Plugin", "icon": "star.fill"]])
        let entry = try XCTUnwrap(manifest.extensions.first)
        XCTAssertEqual(entry.icon, "star.fill")
        XCTAssertEqual(entry.tabSymbolName, "star.fill")
        XCTAssertEqual(LoomPluginContribution(pluginID: manifest.id, entry: entry).symbolName, "star.fill")
    }

    func testATabWithoutAnIconKeepsThePuzzlePieceFallback() throws {
        let manifest = try manifest([["id": "main-tab", "point": "tab", "document": "main", "title": "My Plugin"]])
        let entry = try XCTUnwrap(manifest.extensions.first)
        XCTAssertNil(entry.icon)
        XCTAssertNil(LoomPluginContribution(pluginID: manifest.id, entry: entry).symbolName)
    }

    func testMalformedIconsAndIconsOutsideTabsAreIgnoredWithoutRejectingThePlugin() throws {
        let malformed = ["", "Star.Fill", "star fill", "star..fill", ".star", "star.", "../star", "star/fill", String(repeating: "a", count: 65)]
        for icon in malformed {
            let manifest = try manifest([["id": "main-tab", "point": "tab", "document": "main", "title": "My Plugin", "icon": icon]])
            XCTAssertNil(manifest.extensions.first?.tabSymbolName, icon)
        }
        let page = try manifest([["id": "page", "point": "page", "document": "main", "title": "Page", "icon": "star.fill"]])
        XCTAssertNil(page.extensions.first?.tabSymbolName)
    }

    func testTheIconSurvivesTheInstalledIndexRoundTrip() throws {
        let manifest = try manifest([["id": "main-tab", "point": "tab", "document": "main", "title": "My Plugin", "icon": "cloud.sun.fill"]])
        let decoded = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONEncoder().encode(manifest))
        XCTAssertEqual(decoded.extensions.first?.tabSymbolName, "cloud.sun.fill")
    }
}

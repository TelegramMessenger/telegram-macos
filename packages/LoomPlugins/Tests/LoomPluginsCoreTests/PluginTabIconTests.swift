import Foundation
import XCTest
@testable import LoomPluginsCore
import LoomPluginsTestSupport

final class PluginTabIconTests: XCTestCase {
    private func manifest(_ entries: [[String: Any]]) throws -> LoomPluginManifest {
        let json: [String: Any] = [
            "format": 1, "id": "org.example.tabicon", "name": "Tab Icon", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "ui.page", "required": true, "reason": "Needed for the test"]],
            "extensions": entries
        ]
        let manifest = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONSerialization.data(withJSONObject: json))
        try manifest.validate()
        return manifest
    }

    func testTabIconsValidateRoundTripAndIgnoreMalformedOrNonTabEntries() throws {
        let valid = try manifest([["id": "main-tab", "point": "tab", "document": "main", "title": "My Plugin", "icon": "star.fill"]])
        let decoded = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONEncoder().encode(valid))
        XCTAssertEqual(LoomPluginContribution(pluginID: decoded.id, entry: try XCTUnwrap(decoded.extensions.first)).symbolName, "star.fill")
        XCTAssertNil(try manifest([["id": "main-tab", "point": "tab", "document": "main", "title": "My Plugin"]]).extensions.first?.tabSymbolName)
        XCTAssertNil(try manifest([["id": "page", "point": "page", "document": "main", "title": "Page", "icon": "star.fill"]]).extensions.first?.tabSymbolName)
        for icon in ["", "Star.Fill", "star fill", "star..fill", ".star", "star.", "../star", "star/fill", String(repeating: "a", count: 65)] {
            XCTAssertNil(try manifest([["id": "main-tab", "point": "tab", "document": "main", "title": "My Plugin", "icon": icon]]).extensions.first?.tabSymbolName, icon)
        }
    }
}

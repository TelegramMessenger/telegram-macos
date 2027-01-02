import Foundation
import LoomPluginsTestSupport
import XCTest
@testable import LoomPluginsCore

final class PluginUpdateSourceTests: XCTestCase {
    private let repository = "https://github.com/example/plugins"

    private func files(updates: [String: String]? = ["repository": "https://github.com/example/plugins"]) throws -> [String: Data] {
        try pluginFixtureFiles(id: "org.example.updates", name: "Updates", source: "Text(\"x\")") { $0["updates"] = updates }
    }

    func testSourceAcceptsOnlyGitHubRepositoriesAndReleaseAssets() throws {
        let source = LoomPluginUpdateSource(repository: repository, path: nil)
        XCTAssertTrue(source.isValid)
        XCTAssertEqual(source.feedURL?.absoluteString, "https://raw.githubusercontent.com/example/plugins/HEAD/index.json")
        XCTAssertEqual(LoomPluginUpdateSource(repository: repository, path: "plugins/terminal").feedURL?.absoluteString,
                       "https://raw.githubusercontent.com/example/plugins/HEAD/plugins/terminal/index.json")
        XCTAssertEqual(LoomPluginUpdateSource(repository: repository, path: "plugins/terminal").displayName, "github.com/example/plugins/plugins/terminal")
        XCTAssertNotNil(source.releaseAsset("https://github.com/example/plugins/releases/download/v1.0.1/x-1.0.1.loomplugin"))
        XCTAssertNotNil(source.releaseAsset("https://github.com/Example/Plugins/releases/download/v1/x.loomplugin"))
        for allowed in ["https://github.com/a", "https://raw.githubusercontent.com/a", "https://objects.githubusercontent.com/a?sig=1",
                        "https://release-assets.githubusercontent.com/a?sig=1",
                        "HTTPS://GitHub.com/a", "https://OBJECTS.GITHUBUSERCONTENT.COM/a?sig=1"] {
            XCTAssertTrue(LoomPluginUpdateSource.allowedHost(try XCTUnwrap(URL(string: allowed))), allowed)
        }
        for refused in ["http://github.com/a", "https://github.com.evil.example/a", "https://evil.example/github.com", "https://u:p@github.com/a",
                        "https://github.com:8443/a", "https://gist.githubusercontent.com/a", "file:///etc/hosts",
                        "http://GitHub.com/a", "https://GITHUB.COM.evil.example/a", "https://OBJECTS%2eGITHUBUSERCONTENT.COM/a"] {
            XCTAssertFalse(LoomPluginUpdateSource.allowedHost(try XCTUnwrap(URL(string: refused))), refused)
        }
        let package = try LoomPluginPackage(files: files())
        XCTAssertEqual(package.manifest.updates, source)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(updates: ["repository": "https://gitlab.com/example/plugins"])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(updates: ["repository": repository, "path": "../up"])))
        let plain = try LoomPluginPackage(files: files(updates: nil))
        XCTAssertNotEqual(plain.manifest, package.manifest)
        XCTAssertEqual(plain.manifest.withoutUpdateSource, package.manifest.withoutUpdateSource)
    }
}

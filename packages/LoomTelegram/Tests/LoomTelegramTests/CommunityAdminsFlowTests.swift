import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

extension CommunityAdminsFlowTests {
    func testLoadingEmptyAndPopulatedAdminListTexts() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.admins.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var publish: ((Value) -> Void)?
        libraries.implementSource("community.admins") { _, _, update in
            publish = update
            return {}
        }
        libraries.implementSource("peers.get") { args, _, update in
            update(.list((args[0].asList ?? []).map { ["id": $0, "title": $0, "avatar": ""] }))
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let environment = try EnglishFlowEnvironment()
        let runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertEqual(environment.localized(document.title), "Administrators")
        XCTAssertEqual(renderedFlowTexts(runtime), ["Loading…"])

        let update = try XCTUnwrap(publish)
        update(["loaded": true, "canAdd": false, "ids": [], "roles": [:]])
        XCTAssertEqual(renderedFlowTexts(runtime), [])

        update([
            "loaded": true, "canAdd": true, "ids": ["Ada", "Bea", "Cal"],
            "roles": [
                "Ada": ["creator": true, "promoter": ""],
                "Bea": ["creator": false, "promoter": "Ada"],
                "Cal": ["creator": false, "promoter": ""],
            ],
        ])
        XCTAssertEqual(renderedFlowTexts(runtime), [
            "Add Admin", "ADMINS", "Ada", "creator", "Bea", "promoted by Ada", "Cal", "admin",
        ])
    }
}

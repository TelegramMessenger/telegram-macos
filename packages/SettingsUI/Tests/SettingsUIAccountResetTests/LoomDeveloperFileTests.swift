import AccountTestSupport
import InputDataUI
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import XCTest
@testable import SettingsUI

final class LoomDeveloperFileTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-file-" + UUID().uuidString)
    private let saved = (LoomDeveloperHooks.root, LoomDeveloperHooks.previewConfiguration, LoomEditorConsent.installed)

    override func tearDown() {
        (LoomDeveloperHooks.root, LoomDeveloperHooks.previewConfiguration, LoomEditorConsent.installed) = saved
        OfflineAccount.removeAccountDirectory(root)
        super.tearDown()
    }

    private func configuration(_ source: String, trust: LoomTrust) -> LoomEditorConfiguration {
        var configuration = LoomEditorConfiguration(title: "", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        configuration.trust = trust
        return configuration
    }

    func testAChatFileIsPreviewedOnlyUntrusted() {
        let file = LoomDeveloperPreviewTarget.file(name: "main.tabbar.loom", source: "Text(\"a\")")
        for trust in [LoomTrust.app, .user] {
            LoomDeveloperHooks.previewConfiguration = { _ in self.configuration("Text(\"a\")", trust: trust) }
            XCTAssertNil(file.configuration())
            XCTAssertEqual(LoomDeveloperPreviewTarget.screen(id: "main.tabbar", source: "").configuration()?.trust, trust)
        }
        var untrusted = configuration("Text(\"a\")", trust: .untrusted)
        LoomDeveloperHooks.previewConfiguration = { _ in untrusted }
        XCTAssertEqual(file.configuration()?.trust, .untrusted)
        untrusted.trustedSource = "Text(\"a\")"
        XCTAssertNil(file.configuration())
        untrusted.trustedSource = nil
        untrusted.consentKey = "demo:a"
        XCTAssertNil(file.configuration())
    }

    func testAChatFileIsItsOwnKindAndStaysInMemory() throws {
        UITestBootstrap.install()
        LoomDeveloperHooks.root = { [root] in root.appendingPathComponent("workspace", isDirectory: true) }
        let offline = try OfflineAccount.open(at: root.path)
        let workspace = LoomDeveloperWorkspace(context: OfflineContext(offline.account, offline.manager))
        workspace.open(file: "main.tabbar.loom", source: "Text(\"One\")")
        XCTAssertEqual(workspace.kind, .file)
        XCTAssertEqual(workspace.editor.text, "Text(\"One\")")
        XCTAssertTrue(workspace.editor.isEditable)
        XCTAssertNil(workspace.active)
        XCTAssertNil(workspace.project)
        XCTAssertNil(workspace.draft(of: "main.tabbar"))
        XCTAssertFalse(workspace.writeDraft(id: "main.tabbar", source: ""))
        guard case .record(let state) = workspace.state(), case .record(let project)? = state["project"] else { return XCTFail() }
        XCTAssertEqual(project["kind"], .string("file"))
        XCTAssertNil(project["access"])

        workspace.editor.onChange?("Text(\"Two\")")
        workspace.save(announce: true)
        XCTAssertFalse(workspace.dirty)
        guard case let .file(name, source)? = workspace.previewTarget() else { return XCTFail() }
        XCTAssertEqual([name, source], ["main.tabbar.loom", "Text(\"Two\")"])

        workspace.open(file: "main.tabbar.loom", source: "Text(\"Three\")")
        XCTAssertEqual(workspace.editor.text, "Text(\"Three\")")
        workspace.detach()
        XCTAssertNil(workspace.key)
        XCTAssertNil(workspace.file)
        workspace.open(file: "other.loom", source: "Text(\"Four\")")
        workspace.open("demo:layout", check: false)
        XCTAssertNil(workspace.file)
    }

    func testAChatFileDoesNotInheritThePermissionsOfTheDocumentBeforeIt() throws {
        LoomCompilation.useInProcessCompiler()
        var asked = 0
        DeveloperLoomTools.installPermissions { _, _, approved in asked += 1; approved() }
        let consent = try XCTUnwrap(LoomEditorConsent.installed)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        func document(_ title: String) throws -> (Document, String) {
            let source = "import account\non go() { account.logout() }\nText(\"\(title)\")"
            return (try LoomCompilation.document(source, prelude: nil, libraries: libraries, trust: .app), source)
        }
        let pane = LoomPreviewPane(configuration: configuration("", trust: .app))
        let first = try document("Approved " + UUID().uuidString), next = try document("Copy")
        consent.review(pane, first.0, first.1) {}
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(consent.check(pane, first.0, first.1), .allowed)
        XCTAssertEqual(consent.check(pane, next.0, next.1), .allowed)
        DeveloperLoomTools.forgetApproval(of: pane)
        guard case .blocked = consent.check(pane, next.0, next.1) else { return XCTFail() }
    }
}

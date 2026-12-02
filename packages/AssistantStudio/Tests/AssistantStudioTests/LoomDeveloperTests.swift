import Foundation
import LoomCore
import LoomCompilerXPC
import LoomPlugins
import XCTest
@testable import AssistantStudio

final class LoomDeveloperTests: StudioTestCase {
    final class Host: LoomDeveloperRunHost {
        weak var registry: LoomPluginRegistry?
        var reviews: [LoomDeveloperAccess] = []
        var opened: [String] = []
        var closed: [String] = []

        init(registry: LoomPluginRegistry) { self.registry = registry }

        func install(_ plan: LoomPluginInstall, access: LoomDeveloperAccess, completion: @escaping (Result<Set<String>, Error>) -> Void) {
            reviews.append(access)
            guard let registry else { return }
            switch access {
            case .full, .app:
                completion(Result { try registry.installDevelopment(plan, trust: plan.package.trust) })
            case .user:
                completion(Result { try registry.install(plan, consent: []); return [] })
            }
        }

        func open(_ pluginID: String) -> [String] {
            opened.append(pluginID)
            return ["panel"]
        }

        func close(_ pluginID: String) { closed.append(pluginID) }
    }

    var projects: LoomDeveloperProjects!
    var runner: LoomDeveloperRunner!
    var host: Host!

    override func setUpWithError() throws {
        try super.setUpWithError()
        projects = LoomDeveloperProjects(root: root.appendingPathComponent("developer"))
        runner = LoomDeveloperRunner(projects: projects, compile: LoomPluginPackage.compileInProcess)
        runner.pollInterval = 60
        host = Host(registry: registry)
        runner.host = host
    }

    private func wait(until condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(20)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    func testProjectsAreCreatedFromEveryTemplateAndManaged() throws {
        XCTAssertEqual(LoomDeveloperProjects.templates.first?.kind, "empty")
        XCTAssertTrue(LoomDeveloperProjects.templates.contains { $0.kind == "overlay" })
        let project = try projects.create(kind: "empty", name: "Hello Panel")
        XCTAssertEqual(project.name, "Hello Panel")
        XCTAssertEqual(project.pluginID, "dev.hello-panel")
        XCTAssertEqual(projects.paths(project.key).first, "plugin.json")
        XCTAssertTrue(projects.paths(project.key).contains("documents/main.loom"))
        XCTAssertEqual(LoomDeveloperProjects.diagnose(try projects.files(project.key), compile: LoomPluginPackage.compileInProcess), [])

        let copy = try projects.duplicate(project.key)
        XCTAssertEqual(copy.name, "Hello Panel Copy")
        XCTAssertNotEqual(copy.pluginID, project.pluginID)
        let renamed = try projects.rename(copy.key, to: "Renamed")
        XCTAssertEqual(renamed.name, "Renamed")
        XCTAssertEqual(projects.list().count, 2)
        try projects.delete(renamed.key)
        XCTAssertEqual(projects.list().map(\.key), [project.key])

        try projects.write(project.key, path: "documents/main.loom", text: "Screen { Text(\"x\" }")
        let diagnostics = LoomDeveloperProjects.diagnose(try projects.files(project.key), compile: LoomPluginPackage.compileInProcess)
        XCTAssertEqual(diagnostics.first?.file, "documents/main.loom")
        XCTAssertGreaterThan(diagnostics.first?.line ?? 0, 0)
        XCTAssertThrowsError(try projects.write(project.key, path: "../escape.loom", text: ""))
        XCTAssertFalse(try projects.exportArchive(try projects.create(kind: "panel", name: "Export").key, compile: LoomPluginPackage.compileInProcess).isEmpty)
    }

    func testRunInstallsWithEveryDeclaredGrantReloadsOnEditAndStops() throws {
        let project = try projects.create(kind: "panel", name: "Unread")
        runner.run(project.key)
        wait { self.runner.phase == .running }
        let record = try XCTUnwrap(registry.record(project.pluginID))
        XCTAssertEqual(record.developmentFolder?.standardizedFileURL.path, project.key)
        XCTAssertEqual(record.grants, record.manifest.requestedGrants)
        XCTAssertTrue(record.grants.contains("chats.read"))
        XCTAssertTrue(record.enabled)
        XCTAssertEqual(host.reviews, [.full])
        XCTAssertEqual(host.opened, [project.pluginID])

        let source = try projects.read(project.key, path: "documents/main.loom")
        try projects.write(project.key, path: "documents/main.loom", text: source.replacingOccurrences(of: "Header(text:", with: "Header(text: \"Live \" +"))
        runner.reloadIfChanged()
        wait { self.registry.record(project.pluginID)?.digest != record.digest && self.runner.phase == .running }
        XCTAssertEqual(registry.record(project.pluginID)?.grants, record.manifest.requestedGrants)
        XCTAssertEqual(host.opened.count, 1)
        XCTAssertTrue(runner.log.contains { $0.text.hasPrefix("Reloaded after a change") })

        try projects.write(project.key, path: "documents/main.loom", text: "Screen { Text(\"x\" }")
        runner.reloadIfChanged()
        wait { self.runner.phase == .failed }
        XCTAssertEqual(runner.diagnostics.first?.file, "documents/main.loom")

        runner.stop()
        XCTAssertEqual(runner.phase, .stopped)
        XCTAssertEqual(registry.record(project.pluginID)?.enabled, false)
        XCTAssertEqual(host.closed, [project.pluginID])
        runner.uninstall(project.key)
        XCTAssertNil(registry.record(project.pluginID))
    }

    func testOrdinaryInstallOfTheSamePackageStillAsks() throws {
        let project = try projects.create(kind: "panel", name: "Asks")
        let package = try LoomPluginPackage(files: try projects.packageFiles(project.key), development: true, compile: LoomPluginPackage.compileInProcess)
        let plan = try registry.prepare(package)
        XCTAssertTrue(plan.added.contains("chats.read"))
        XCTAssertThrowsError(try registry.installDevelopment(plan))
        XCTAssertThrowsError(try registry.install(plan, consent: []))
        XCTAssertNil(registry.record(project.pluginID))
    }

    func testUserAccessGoesThroughTheConsentModelAndDeniedGrantsStayDenied() throws {
        let project = try projects.create(kind: "panel", name: "User Level")
        runner.setAccess(.user, for: project.key)
        XCTAssertEqual(runner.access(project.key), .user)
        runner.run(project.key)
        wait { self.runner.phase == .failed }
        XCTAssertEqual(host.reviews, [.user])
        XCTAssertNil(registry.record(project.pluginID))
        runner.stop()

        runner.setAccess(.full, for: project.key)
        runner.setGrant("chats.read", allowed: false, for: project.key)
        XCTAssertEqual(runner.deniedGrants(project.key), ["chats.read"])
        runner.run(project.key)
        wait { self.registry.record(project.pluginID) != nil && self.runner.phase == .running }
        let record = try XCTUnwrap(registry.record(project.pluginID))
        XCTAssertFalse(record.grants.contains("chats.read"))
        XCTAssertFalse(record.enabled)
    }

    private let appOnlyDocument = """
    import account
    state context = [:]
    state canAdd = false from account.canAdd()
    Screen { Text(canAdd ? "yes" : "no").id("value") }
    """

    func testAppAccessRunsAnAppOnlyFunctionInADevelopmentProject() throws {
        let project = try projects.create(kind: "empty", name: "App Level")
        try projects.write(project.key, path: "documents/main.loom", text: appOnlyDocument)
        runner.run(project.key)
        wait { self.runner.phase == .failed }
        XCTAssertTrue(runner.diagnostics.first?.message.contains("unknown library account") == true, "\(runner.diagnostics)")
        runner.stop()

        runner.setAccess(.app, for: project.key)
        XCTAssertEqual(projects.access(project.key), .app)
        runner.run(project.key)
        wait { self.runner.phase == .running }
        let record = try XCTUnwrap(registry.record(project.pluginID))
        XCTAssertEqual(record.trust, .app)
        XCTAssertEqual(record.appTrust, true)
        XCTAssertEqual(host.reviews.last, .app)

        let account = try XCTUnwrap(LoomPluginLibraries.appDeclarations().libraries["account"])
        runtime.appLibraries = {
            let libraries = LoomLibraries([account])
            libraries.implementSource("account.canAdd") { _, _, update in
                update(.bool(true))
                return {}
            }
            return libraries
        }
        let item = try XCTUnwrap(runtime.contributions(.floatingPanel(nil)).first { $0.pluginID == project.pluginID })
        let session = try runtime.open(item, context: .floatingPanel(nil))
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 320, height: 200)))
        XCTAssertEqual(view.runtime.value(of: "canAdd"), .bool(true))
        session.cancel()
    }

    func testSensitiveFunctionsAreRefusedAtAppAccess() throws {
        let project = try projects.create(kind: "empty", name: "Sensitive")
        try projects.write(project.key, path: "documents/main.loom", text: "import account\nstate context = [:]\non go() { account.logout() }\nScreen { Text(\"x\") }\n")
        runner.setAccess(.app, for: project.key)
        runner.run(project.key)
        wait { self.runner.phase == .failed }
        XCTAssertTrue(runner.diagnostics.first?.message.contains("signs in or out") == true, "\(runner.diagnostics)")
        XCTAssertNil(registry.record(project.pluginID))
    }

    func testTheSamePackageInstalledNormallyRunsAtUserAndRejectsAppFunctions() throws {
        let project = try projects.create(kind: "empty", name: "Normal")
        try projects.write(project.key, path: "documents/main.loom", text: appOnlyDocument)
        let files = try projects.packageFiles(project.key)
        XCTAssertThrowsError(try LoomPluginPackage(files: files, development: true, compile: LoomPluginPackage.compileInProcess)) { error in
            XCTAssertTrue("\(error)".contains("unknown library account"), "\(error)")
        }
        let appPackage = try LoomPluginPackage(developmentFiles: files, trust: .app)
        XCTAssertEqual(appPackage.trust, .app)
        let plan = try registry.prepare(appPackage)
        XCTAssertThrowsError(try registry.install(plan, consent: plan.added))
        XCTAssertThrowsError(try registry.installDevelopment(plan, trust: .app))
        XCTAssertNil(registry.record(project.pluginID))
    }

    func testAnIndexClaimingAppAccessForAnOrdinaryInstallIsIgnored() throws {
        let project = try projects.create(kind: "empty", name: "Edited")
        let package = try LoomPluginPackage(files: try projects.packageFiles(project.key), development: true, compile: LoomPluginPackage.compileInProcess)
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: plan.added)
        XCTAssertEqual(registry.record(project.pluginID)?.trust, .user)
        let index = root.appendingPathComponent("plugins/index.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        var records = try XCTUnwrap(object["records"] as? [String: Any])
        var record = try XCTUnwrap(records[project.pluginID] as? [String: Any])
        record["appTrust"] = true
        records[project.pluginID] = record
        object["records"] = records
        try JSONSerialization.data(withJSONObject: object).write(to: index)
        let store = self.store!
        let reopened = try LoomPluginRegistry(root: root.appendingPathComponent("plugins"), store: { store })
        let edited = try XCTUnwrap(reopened.record(project.pluginID))
        XCTAssertEqual(edited.appTrust, true)
        XCTAssertNil(edited.developmentFolder)
        XCTAssertEqual(edited.trust, .user)
    }

    func testExportIsRefusedAtAppAccessAndAllowedAtFullAndUser() throws {
        let project = try projects.create(kind: "empty", name: "Export Levels")
        XCTAssertFalse(try projects.exportArchive(project.key, compile: LoomPluginPackage.compileInProcess).isEmpty)
        runner.setAccess(.app, for: project.key)
        XCTAssertThrowsError(try projects.exportArchive(project.key, compile: LoomPluginPackage.compileInProcess)) { error in
            XCTAssertTrue("\(error)".contains("this Mac only"), "\(error)")
        }
        runner.setAccess(.user, for: project.key)
        XCTAssertFalse(try projects.exportArchive(project.key, compile: LoomPluginPackage.compileInProcess).isEmpty)
        runner.setAccess(.full, for: project.key)
        XCTAssertFalse(try projects.exportArchive(project.key, compile: LoomPluginPackage.compileInProcess).isEmpty)
    }
}

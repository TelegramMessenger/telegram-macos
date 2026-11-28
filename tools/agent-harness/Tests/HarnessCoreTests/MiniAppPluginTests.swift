import XCTest
@testable import HarnessCore

final class MiniAppPluginTests: XCTestCase {
    private var package: URL {
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func run(_ arguments: [String], input: String? = nil, directory: URL? = nil) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let stdin = Pipe()
        process.standardInput = stdin
        try process.run()
        if let input {
            stdin.fileHandleForWriting.write(Data(input.utf8))
        }
        stdin.fileHandleForWriting.closeFile()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private var recipe: PluginManifest {
        get throws {
            return try XCTUnwrap(PluginLibrary.builtIn.first { $0.id == GuestMiniApps.pluginId })
        }
    }

    func testTheRecipeParsesAsADefaultVMPluginWithItsOwnToken() throws {
        let manifest = try recipe
        XCTAssertEqual(manifest.kind, .vm)
        XCTAssertEqual(manifest.secrets.map(\.name), ["TGCLOUD_TOKEN"])
        XCTAssertTrue(manifest.secrets[0].reason.contains("stays in Dictator on the Mac"))
        XCTAssertEqual(try PluginManifest.parse(manifest.markdown).get(), manifest, "the file round-trips through export_plugin")
        XCTAssertTrue(manifest.guide.contains("MINIAPPS.md"))
        XCTAssertTrue(manifest.guide.contains("set_bot_menu_app"))
        XCTAssertTrue(manifest.guide.contains("Dictator writes all server code itself"))
        XCTAssertTrue(manifest.guide.contains("You edit only two things: ui/"))
        XCTAssertTrue(manifest.guide.replacingOccurrences(of: "\n", with: " ").contains("Never set the bot's default menu button and never turn on \"Main Mini App\""))
        XCTAssertTrue(manifest.setup.contains("\"@tgcloud/cli\": \"0.2.0\""), "the CLI is the package Telegram's docs name, pinned exactly")
        XCTAssertTrue(manifest.setup.contains("\"integrity\": \"sha512-YBlmOY8hh+mU0et+yoYcUG1P3aQ6qbffi19JOzn/Du8Ha0nHNGk5ScavwpB1xJ7ubcMV0UdOPGZsfPk8lDt1Ow==\""), "the lockfile pins the reviewed CLI tarball")
        XCTAssertTrue(manifest.setup.contains("\nnpm ci --silent --no-fund --no-audit --ignore-scripts"), "npm ci checks every package against the lockfile and runs no install scripts")
        XCTAssertTrue(manifest.setup.contains("4f862bab52039835efbe613b532238b6e4dde98d139a34e6923193e073438b13") && manifest.setup.contains("27453f7a0dd6b9e6738f1f6ea6a09b102ec7aa484de1e39d6a1c3608ad47aa6a") && manifest.setup.contains("sha256sum -c"), "the Node tarball is checked against nodejs.org's SHASUMS256")
        XCTAssertFalse(manifest.setup.contains("npm install"), "nothing is installed unpinned")
        XCTAssertFalse(manifest.setup.contains("tgcloud/handlers/message.js"), "the template ships no handler")
        XCTAssertTrue(Integrations.defaults.contains(manifest.id))
        XCTAssertNotNil(Integrations.builtIn.first { $0.id == manifest.id })
    }

    func testADefaultPluginStaysRemovedOnceTheUserRemovesIt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-integrations-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let integrations = Integrations(url: url, journal: Journal(url: nil))
        XCTAssertEqual(integrations.pendingDefaults().map(\.id), [GuestMiniApps.pluginId])
        integrations.markInstalled(GuestMiniApps.pluginId, true)
        XCTAssertTrue(integrations.pendingDefaults().isEmpty)
        XCTAssertTrue(integrations.remove(GuestMiniApps.pluginId))
        XCTAssertTrue(integrations.pendingDefaults().isEmpty, "removing it declines the default")
        XCTAssertTrue(Integrations(url: url, journal: Journal(url: nil)).pendingDefaults().isEmpty, "and that survives a restart")
        integrations.markInstalled(GuestMiniApps.pluginId, true)
        integrations.markInstalled(GuestMiniApps.pluginId, false)
        XCTAssertEqual(integrations.pendingDefaults().map(\.id), [GuestMiniApps.pluginId], "installing it again by hand makes it a default again")
        let legacy = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-legacy-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: legacy) }
        try Data(#"{"custom": [], "installed": {"weather": "2026-11-01T10:00:00Z"}}"#.utf8).write(to: legacy)
        let old = Integrations(url: legacy, journal: Journal(url: nil))
        XCTAssertNotNil(old.installedAt("weather"), "a file from before defaults still loads")
        XCTAssertEqual(old.pendingDefaults().map(\.id), [GuestMiniApps.pluginId])
    }

    func testSetupWritesTheHelperAndAnOwnerOnlyTemplate() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("miniapp-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let offline = try recipe.setup.components(separatedBy: "\n").filter { !$0.hasPrefix("npm ") && !$0.contains("nodejs.org") }.joined(separator: "\n")
        let (status, output) = try run(["env", "HOME=\(home.path)", "bash", "-e"], input: offline)
        XCTAssertEqual(status, 0, output)
        let helper = home.appendingPathComponent(".local/bin/tgapp")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helper.path))
        let template = home.appendingPathComponent(".harness/plugins/telegram-miniapp/templates/admin")
        XCTAssertFalse(FileManager.default.fileExists(atPath: template.appendingPathComponent("tgcloud/handlers").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: template.appendingPathComponent("tgcloud/lib/owner.js").path), "Dictator writes the owner into every deploy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: template.appendingPathComponent("tables.json").path), "the agent edits the tables, not the schema")
        let endpoints = try FileManager.default.contentsOfDirectory(atPath: template.appendingPathComponent("tgcloud/endpoints").path)
        XCTAssertFalse(endpoints.isEmpty)
        for name in endpoints {
            let source = try String(contentsOf: template.appendingPathComponent("tgcloud/endpoints/\(name)"), encoding: .utf8)
            XCTAssertTrue(source.contains("export default async function (input, ctx) {\n  requireOwner(ctx);"), name)
        }
        let page = try String(contentsOf: template.appendingPathComponent("web/index.html"), encoding: .utf8)
        XCTAssertTrue(page.contains("https://telegram.org/js/telegram-web-app.js"))
        XCTAssertFalse(page.contains("@font-face"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: template.appendingPathComponent("web").path).sorted(), ["index.html", "loader.js"], "the public folder is only the loader")
        XCTAssertTrue(page.contains("<body></body>"))
        let style = try String(contentsOf: template.appendingPathComponent("ui/style.css"), encoding: .utf8)
        XCTAssertTrue(style.contains("prefers-reduced-motion"))
        XCTAssertTrue(style.contains("--tg-content-safe-area-inset-top"))
        XCTAssertFalse(style.contains("box-shadow") || style.contains("gradient"), "no decorative shadows or gradients")
    }

    func testTheAgentLearnsWhenAndHowToBuildMiniApps() {
        let guide = GuestFiles.file(named: GuestMiniApps.fileName, config: .default) ?? ""
        XCTAssertEqual(guide, GuestMiniApps.guide)
        for phrase in ["Design rules", "60 KB", "tgcloud/handlers", "tables.json", "tableInsert", "Custom server logic isn't available", "request_secret with name TGCLOUD_TOKEN", "set_bot_menu_app", "restore_bot_polling", "confirm_serverless_ready", "This publishes your Mini App to", "prefers-reduced-motion", "Main Mini App", "default menu button", "may be lost", "blank loader"] {
            XCTAssertTrue(guide.contains(phrase), phrase)
        }
        let soul = GuestFiles.soul(config: .default)
        XCTAssertTrue(soul.contains(GuestMiniApps.soulLine))
        XCTAssertTrue(GuestMiniApps.soulLine.contains("Never make one instead of a widget"))
        let bootstrap = GuestScripts.bootstrap(config: .default, agentAPIKey: "k")
        XCTAssertTrue(bootstrap.contains("fetch MINIAPPS.md \"$HOME/.harness/MINIAPPS.md\""))
    }

    func testTheTemplateEndpointsSizeBudgetAndSecretScanPassTheirNodeTests() throws {
        let candidates = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]
        guard let node = candidates.map({ URL(fileURLWithPath: $0).appendingPathComponent("node").path }).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("node isn't installed")
        }
        let (versionStatus, version) = try run([node, "-p", "typeof require('node:module').registerHooks === 'function' && typeof require('node:sqlite').DatabaseSync === 'function'"])
        guard versionStatus == 0, version.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            throw XCTSkip("node 22.15 or newer is needed for the template tests")
        }
        let folder = package.appendingPathComponent("Tests/MiniAppTemplate")
        let (status, output) = try run([node, "--test", "endpoints.test.mjs", "tgapp.test.mjs", "loader.test.mjs"], directory: folder)
        XCTAssertEqual(status, 0, output)
        XCTAssertTrue(output.contains("# fail 0") || output.contains("ℹ fail 0"), output)
    }
}

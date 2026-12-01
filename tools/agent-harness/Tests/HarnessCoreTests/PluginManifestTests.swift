import XCTest
@testable import HarnessCore

final class PluginManifestTests: XCTestCase {
    let coda = """
    ---
    id: coda
    name: Coda
    summary: "Reads pages: fast"
    secrets:
      CODA_TOKEN: From coda.so/my-integrations.
    ---

    # Coda
        coda /pages/ID

    ## Setup

    ```bash setup
    echo ready
    ```
    """

    func testParsesFrontMatterGuideAndSetup() throws {
        let manifest = try PluginManifest.parse(coda).get()
        XCTAssertEqual(manifest.id, "coda")
        XCTAssertEqual(manifest.summary, "Reads pages: fast")
        XCTAssertEqual(manifest.kind, .vm)
        XCTAssertEqual(manifest.secrets, [HarnessIntegration.Secret(name: "CODA_TOKEN", reason: "From coda.so/my-integrations.")])
        XCTAssertEqual(manifest.setup, "echo ready")
        XCTAssertEqual(manifest.guide, "# Coda\n    coda /pages/ID")
        XCTAssertEqual(try PluginManifest.parse(manifest.markdown).get(), manifest)
        XCTAssertEqual(manifest.integration?.setup, "echo ready")
        XCTAssertNil(manifest.mcpServer)
    }

    func testMCPManifestBecomesAServer() throws {
        let manifest = try PluginManifest.parse("---\nid: blender\nname: Blender\nkind: mcp\ncommand: uvx \"blender mcp\" --port 1\nsecrets:\n  BLENDER_KEY: x\n---\nInstall the add-on.").get()
        XCTAssertEqual(manifest.mcpServer, MacMCPServer(id: "blender", name: "Blender", command: "uvx", args: ["blender mcp", "--port", "1"], secrets: ["BLENDER_KEY"], setupHint: "Install the add-on."))
        XCTAssertNil(manifest.integration)
    }

    func testRejectsBrokenFiles() {
        XCTAssertThrowsError(try PluginManifest.parse("# no front matter").get())
        XCTAssertThrowsError(try PluginManifest.parse("---\nid: Bad Id\nname: x\n---\nguide").get())
        XCTAssertThrowsError(try PluginManifest.parse("---\nid: x\n---\nguide").get())
        XCTAssertThrowsError(try PluginManifest.parse("---\nid: x\nname: X\nkind: mcp\n---\n").get())
        XCTAssertThrowsError(try PluginManifest.parse("---\nid: x\nname: X\n---\n").get())
        XCTAssertThrowsError(try PluginManifest.parse("---\nid: x\nname: X\nsecrets:\n  lower: no\n---\nguide").get())
        XCTAssertThrowsError(try PluginManifest.parse("---\nid: x\nname: X\nkind: docker\n---\nguide").get())
    }

    func testFenceLongerThanSetupContent() throws {
        let manifest = PluginManifest(id: "md", name: "MD", summary: "", setup: "cat <<'EOF'\n```\nEOF", guide: "Guide")
        XCTAssertTrue(manifest.markdown.contains("````bash setup"))
        XCTAssertEqual(try PluginManifest.parse(manifest.markdown).get(), manifest)
    }

    func testBundledPluginsAllLoad() throws {
        let directory = try XCTUnwrap(PluginLibrary.directory)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".md") && $0 != "README.md" }
        XCTAssertEqual(PluginLibrary.builtIn.count, names.count, "every file in plugins/ must parse")
        for manifest in PluginLibrary.builtIn {
            XCTAssertFalse(manifest.summary.isEmpty, manifest.id)
            XCTAssertTrue(names.contains("\(manifest.id).md"), "\(manifest.id) should live in \(manifest.id).md")
        }
        XCTAssertEqual(Set(MacMCPServers.presets.map(\.id)), ["blender", "files", "mac-apps", "playwright", "xcode"])
    }

    func testPluginFilesAreReadOnceUntilOneChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let integrations = Integrations(url: root.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        _ = try integrations.save(markdown: "---\nid: standup\nname: Standup\nsummary: Notes.\n---\nGuide.").get()
        for _ in 0 ..< 5 {
            XCTAssertTrue(integrations.all.contains { $0.id == "standup" })
            _ = integrations.commands
        }
        let after = integrations.loads
        XCTAssertLessThanOrEqual(after, 2, "the plugin folder isn't re-read and re-parsed on every look")
        _ = try integrations.save(markdown: "---\nid: standup\nname: Standup Notes\nsummary: Daily notes.\n---\nA longer guide.").get()
        XCTAssertEqual(integrations.all.first { $0.id == "standup" }?.name, "Standup Notes", "an edited file is picked up")
    }

    func testUserPluginFilesSaveListAndRemove() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let integrations = Integrations(url: root.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        XCTAssertThrowsError(try integrations.save(markdown: coda.replacingOccurrences(of: "id: coda", with: "id: gmail")).get())
        let saved = try integrations.save(markdown: coda).get()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("plugins/coda.md").path))
        XCTAssertEqual(integrations.find("coda")?.custom, true)
        XCTAssertEqual(integrations.manifest("coda"), saved)
        try "---\nid: shop\nname: Shop\nkind: mcp\ncommand: shop-mcp\n---\nRun it.".write(to: root.appendingPathComponent("plugins/my shop.md"), atomically: true, encoding: .utf8)
        let servers = MacMCPServers(url: root.appendingPathComponent("mcp.json"), journal: Journal(url: nil))
        XCTAssertEqual(servers.availablePresets.last?.id, "shop")
        XCTAssertNil(integrations.find("shop"))
        XCTAssertTrue(integrations.remove("coda"))
        XCTAssertNil(integrations.find("coda"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("plugins/coda.md").path))
    }

    func testPluginsAddTheirOwnChatCommands() throws {
        let file = """
        ---
        id: standup
        name: Standup
        summary: Daily standup notes.
        commands:
          /standup: Write my standup for {args} from today's chats and tasks.
          blockers: List what blocks me right now.
        ---
        Use the chats and tasks to write standups.
        """
        let manifest = try PluginManifest.parse(file).get()
        XCTAssertEqual(manifest.commands, [PluginCommand(name: "standup", prompt: "Write my standup for {args} from today's chats and tasks."), PluginCommand(name: "blockers", prompt: "List what blocks me right now.")])
        XCTAssertEqual(try PluginManifest.parse(manifest.markdown).get().commands, manifest.commands)
        XCTAssertEqual(manifest.commands[0].expand(" team Alpha "), "Write my standup for team Alpha from today's chats and tasks.")
        XCTAssertEqual(manifest.commands[1].expand(""), "List what blocks me right now.")
        XCTAssertEqual(manifest.commands[1].expand("in the release"), "List what blocks me right now.\n\nin the release")
        XCTAssertThrowsError(try PluginManifest.parse(file.replacingOccurrences(of: "blockers:", with: "status:")).get()) { error in
            XCTAssertEqual((error as? HarnessFailure)?.message, "/status is a built-in command; pick another name")
        }
        XCTAssertThrowsError(try PluginManifest.parse(file.replacingOccurrences(of: "blockers:", with: "Block-ers:")).get())
        XCTAssertThrowsError(try PluginManifest.parse(file.replacingOccurrences(of: "blockers: List what blocks me right now.", with: "blockers:")).get())
        XCTAssertEqual(PluginLibrary.builtIn.first { $0.id == "weather" }?.commands.map(\.name), ["weather"])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-commands-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let integrations = Integrations(url: root.appendingPathComponent("integrations.json"), journal: Journal(url: nil))
        _ = try integrations.save(markdown: file).get()
        let server = ClientServer(socketURL: URL(fileURLWithPath: "/tmp/unused.sock"), hooks: ClientHooks(link: { nil }), journal: Journal(url: nil), integrations: integrations)
        XCTAssertNil(server.pluginPrompt("/standup team Alpha"))
        XCTAssertFalse(server.command("/commands")?.contains("/standup") == true)
        integrations.markInstalled("standup", true)
        XCTAssertEqual(server.pluginPrompt("/standup team Alpha"), "[The user ran /standup from the Standup plugin (standup); its guide is in ~/.harness/plugins/standup]\nWrite my standup for team Alpha from today's chats and tasks.")
        XCTAssertNil(server.pluginPrompt("/status"))
        XCTAssertNil(server.pluginPrompt("standup"))
        XCTAssertNil(server.command("/standup team Alpha"))
        let help = server.command("/commands") ?? ""
        XCTAssertTrue(help.contains("**Plugin commands** (run by the AI model)\n/standup: from Standup\n/blockers: from Standup"), help)
    }
}

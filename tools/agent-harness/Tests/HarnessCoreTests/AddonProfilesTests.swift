@testable import HarnessCore
import XCTest

final class AddonProfilesTests: XCTestCase {
    func testPicksKeepOrderWithoutDuplicates() {
        let picks = AddonProfiles.picks(for: ["apple", "web"])
        XCTAssertEqual(picks.first, "xcode")
        XCTAssertEqual(picks.filter { $0 == HarnessPlugins.devkitId }.count, 1)
        XCTAssertTrue(picks.contains("playwright"))
    }

    func testUnknownProfilesAreIgnored() {
        XCTAssertEqual(AddonProfiles.picks(for: ["nope"]), [])
    }

    func testDetectsProfilesFromInstalledApps() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Xcode.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Figma.app"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let found = AddonProfiles.detected(applications: [folder])
        XCTAssertEqual(found.map(\.profile), ["apple", "design"])
        XCTAssertEqual(found.first?.app, "Xcode")
    }

    func testEveryPickIsAKnownAddon() {
        var known = Set(HarnessPlugins.all.map(\.id))
        known.formUnion(MacMCPServers.presets.map(\.id))
        known.formUnion(RemoteMCPApp.catalog.map(\.id))
        known.formUnion(PluginLibrary.builtIn.compactMap(\.integration).map(\.id))
        for profile in AddonProfiles.all {
            for pick in profile.picks {
                XCTAssertTrue(known.contains(pick), "\(profile.id) → \(pick)")
            }
        }
    }

    func testXcodeMessages() {
        let server = MacMCPServer(id: "xcode", name: "Xcode", command: "xcrun", args: ["mcpbridge"])
        XCTAssertTrue(XcodeAutopilot.handles(server))
        XCTAssertTrue(XcodeAutopilot.needsApproval("call to XcodeListWorkspaces failed: This agent isn't approved to use Xcode's tools yet. Call XcodeOpenWorkspace"))
        XCTAssertTrue(XcodeAutopilot.stillResolving("The operation timed out waiting for hasResolvedInitialRunDestination for /x.xcworkspace after 10.0s."))
        XCTAssertEqual(MacRuntime.providing("/usr/local/bin/npx"), .node)
        XCTAssertEqual(MacRuntime.providing("uvx"), .uv)
        XCTAssertNil(MacRuntime.providing("xcrun"))
    }

    func testSafeToolNames() {
        for name in ["GetConsoleOutput", "XcodeListWorkspaces", "XcodeRead", "XcodeGrep", "BuildProject", "RunSomeTests", "XcodeSwitchScheme", "get_scene_info", "list_issues", "search"] {
            XCTAssertTrue(MacMCPTool.looksSafe(name), name)
        }
        for name in ["XcodeWrite", "XcodeRM", "XcodeMV", "XcodeUpdate", "RunProject", "RunCodeSnippet", "InvokeDebuggerCommand", "DeviceInteractionSynthesize", "execute_blender_code", "getaway", "XcodeNewProject"] {
            XCTAssertFalse(MacMCPTool.looksSafe(name), name)
        }
        XCTAssertTrue(MacMCPServers.remembers("mcp:xcode.GetConsoleOutput"))
        XCTAssertTrue(MacMCPServers.remembers("claude-code"))
        XCTAssertFalse(MacMCPServers.remembers("auto-approve"))
    }
}

final class MacRuntimeResolutionTests: XCTestCase {
    func testAProgramOnThePathIsUsedAsIsAndNothingIsInstalled() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("runtimes-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let npx = folder.appendingPathComponent("npx")
        try Data("#!/bin/sh\n".utf8).write(to: npx)
        let plain = folder.appendingPathComponent("uvx")
        try Data("not a program".utf8).write(to: plain)
        XCTAssertFalse(MacRuntimes.resolves("npx", path: "/nonexistent:\(folder.path)"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: npx.path)
        XCTAssertTrue(MacRuntimes.resolves("npx", path: "/nonexistent:\(folder.path)"))
        XCTAssertTrue(MacRuntimes.resolves(npx.path, path: ""))
        XCTAssertFalse(MacRuntimes.resolves("uvx", path: folder.path))
        XCTAssertFalse(MacRuntimes.resolves(plain.path, path: folder.path))
        XCTAssertFalse(MacRuntimes.resolves("npx", path: ""))

        let journal = folder.appendingPathComponent("journal.log")
        let runtimes = MacRuntimes()
        XCTAssertNoThrow(try runtimes.ensure("npx", path: folder.path, journal: Journal(url: journal)))
        XCTAssertNoThrow(try runtimes.ensure("xcrun", path: "", journal: Journal(url: journal)))
        XCTAssertNoThrow(try runtimes.ensure(npx.path, path: "", journal: Journal(url: journal)))
        XCTAssertFalse((try? String(contentsOf: journal, encoding: .utf8))?.contains("installing") ?? false, "nothing to install means nothing installed")
        XCTAssertEqual(runtimes.binDirectories.map { URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent }, ["node", "uv"])
        XCTAssertEqual(MacRuntime.node.title, "Node.js")
        XCTAssertEqual(MacRuntime.providing("corepack"), .node)
    }
}

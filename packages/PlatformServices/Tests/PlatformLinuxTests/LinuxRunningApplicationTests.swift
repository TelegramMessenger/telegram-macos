import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxRunningApplicationTests: XCTestCase {
    private let shell = ProcessShell()
    private lazy var workspace = PortalWorkspace(bus: shell, base: Platform.current.workspace, processShell: shell)

    func testRelativeXDGDataHomeFallsBackToTheDefaultUserDirectory() {
        let home = "/home/alex"
        let dirs = "/data/system:relative/other:/opt/share"
        XCTAssertEqual(LinuxRunningApplication.applicationDirectories(
            environment: ["XDG_DATA_HOME": "relative/user", "XDG_DATA_DIRS": dirs], homeDirectory: home
        ), ["/home/alex/.local/share/applications", "/data/system/applications", "/opt/share/applications"])
        XCTAssertEqual(LinuxRunningApplication.applicationDirectories(
            environment: ["XDG_DATA_HOME": "/data/user", "XDG_DATA_DIRS": dirs], homeDirectory: home
        ), ["/data/user/applications", "/data/system/applications", "/opt/share/applications"])
    }

    func testEmptyXDGPathsUseDefaultsAndAbsoluteHomeAcceptsColon() {
        let home = "/home/alex"
        let defaults = ["/home/alex/.local/share/applications", "/usr/local/share/applications", "/usr/share/applications"]
        for env in [[:], ["XDG_DATA_HOME": "", "XDG_DATA_DIRS": ""]] {
            XCTAssertEqual(LinuxRunningApplication.applicationDirectories(environment: env, homeDirectory: home), defaults)
        }
        XCTAssertEqual(LinuxRunningApplication.applicationDirectories(
            environment: ["XDG_DATA_HOME": "/data/user:archive", "XDG_DATA_DIRS": ":relative:/opt/share:"], homeDirectory: home
        ), ["/data/user:archive/applications", "/opt/share/applications"])
    }

    func testProcessNameAndLifetime() throws {
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 42))
        XCTAssertEqual(app.localizedName, "a ) (test) b")
        XCTAssertNil(app.bundleIdentifier)
        XCTAssertTrue(app.isCurrent)
        XCTAssertFalse(app.isTerminated)
        shell.stat(start: 501)
        XCTAssertTrue(app.isTerminated)
        XCTAssertFalse(try XCTUnwrap(workspace.runningApplication(processIdentifier: 42)).isTerminated)
        shell.files["/proc/42/stat"] = nil
        XCTAssertNil(workspace.runningApplication(processIdentifier: 42))
    }

    func testDeadAndTruncatedStat() throws {
        for state in ["Z", "X"] {
            shell.stat()
            let app = try XCTUnwrap(workspace.frontmostApplication)
            shell.stat(state: state)
            XCTAssertTrue(app.isTerminated)
            XCTAssertNil(workspace.frontmostApplication)
            app.activate()
        }
        shell.files["/proc/42/stat"] = "42 (incomplete) S 1"
        XCTAssertNil(workspace.frontmostApplication)
        XCTAssertEqual(shell.requests, [])
    }

    func testFlatpakTakesPrecedenceAndUsesDesktopGroup() throws {
        shell.files["/proc/42/root/.flatpak-info"] = "[Application]\nname=org.telegram.desktop\n[Instance]\nname=other"
        shell.files["/proc/42/cgroup"] = "0::/app.slice/app-org.example.Other-42.scope"
        shell.files["/proc/42/cmdline"] = "/app/bin/chat\0--start\0"
        shell.files["/user/applications/org.telegram.desktop.desktop"] = "[Desktop Action New]\nName=New\n[Desktop Entry]\nName = Чат"
        shell.files["/system/applications/org.telegram.desktop.desktop"] = "[Desktop Entry]\nName=System"
        let app = try XCTUnwrap(workspace.frontmostApplication)
        XCTAssertEqual(app.bundleIdentifier, "org.telegram.desktop")
        XCTAssertEqual(app.localizedName, "Чат")
    }

    func testDesktopEntryNameDecodesEscapesOnce() throws {
        shell.files["/proc/42/cmdline"] = "/app/bin/org.telegram.desktop\0"
        shell.files["/user/applications/org.telegram.desktop.desktop"] =
            "[Desktop Entry]\nName=" + #"\sChat\tRoom\nLine\rReturn\\s\s"#
        let app = try XCTUnwrap(workspace.frontmostApplication)
        XCTAssertEqual(app.bundleIdentifier, "org.telegram.desktop")
        XCTAssertEqual(app.localizedName, " Chat\tRoom\nLine\rReturn\\s ")
    }

    func testDesktopEntryEscapeBeforeCombiningMark() throws {
        shell.files["/proc/42/cmdline"] = "/app/bin/org.telegram.desktop\0"
        shell.files["/user/applications/org.telegram.desktop.desktop"] =
            "[Desktop Entry]\nName=" + #"\s"# + "\u{0301}Chat"
        let app = try XCTUnwrap(workspace.frontmostApplication)
        XCTAssertEqual(app.localizedName?.unicodeScalars.map(\.value), [32, 769, 67, 104, 97, 116])
    }

    func testScopeIgnoresLauncher() throws {
        shell.stat(pid: 12345)
        shell.files["/proc/12345/cgroup"] = "0::/app.slice/app-gnome-org.gnome.Evince-12345.scope"
        shell.files["/system/applications/org.gnome.Evince.desktop"] = "[Desktop Entry]\nName=Document Viewer"
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 12345))
        XCTAssertEqual(app.bundleIdentifier, "org.gnome.Evince")
        XCTAssertEqual(app.localizedName, "Document Viewer")
    }

    func testDesktopScopeAndCommandLine() throws {
        shell.files["/proc/42/cgroup"] = "0::/user.slice/app-gnome-org.example.My\\x2dApp-99999.scope\n"
        shell.files["/system/applications/org.example.My-App.desktop"] = "[Desktop Entry]\nName=My App"
        shell.files["/proc/42/cmdline"] = "/opt/org.example.Player\0org.example.Other\0"
        let app = try XCTUnwrap(workspace.frontmostApplication)
        XCTAssertEqual(app.bundleIdentifier, "org.example.My-App")
        XCTAssertEqual(app.localizedName, "My App")
        shell.files["/proc/42/cgroup"] = "0::/app-org.example.My\\x2dApp-random1.scope"
        XCTAssertEqual(workspace.frontmostApplication?.bundleIdentifier, "org.example.My-App")
        shell.files["/proc/42/cgroup"] = nil
        XCTAssertEqual(workspace.frontmostApplication?.bundleIdentifier, "org.example.Player")
        shell.files["/proc/42/cmdline"] = "/usr/bin/chat\0org.telegram.desktop\0"
        XCTAssertEqual(workspace.frontmostApplication?.localizedName, "chat")
        XCTAssertNil(workspace.frontmostApplication?.bundleIdentifier)
    }

    func testShellOwnsLookupEvenWhenBaseHasAnApplication() throws {
        let other = ProcessShell()
        other.currentPID = 100
        other.files["/proc/42/cmdline"] = "/bin/other\0"
        let overlay = PortalWorkspace(bus: other, base: workspace, processShell: other)
        let app = try XCTUnwrap(overlay.frontmostApplication)
        XCTAssertFalse(app.isCurrent)
        XCTAssertEqual(app.localizedName, "other")
        other.files.removeAll()
        for pid: Int32 in [-1, 0, 42] {
            other.frontmostPID = pid
            XCTAssertNil(overlay.runningApplication(processIdentifier: pid))
            XCTAssertNil(overlay.frontmostApplication)
        }
        other.frontmostPID = nil
        XCTAssertNil(overlay.frontmostApplication)
        XCTAssertEqual(other.reads.suffix(2), ["/proc/42/stat", "/proc/42/stat"])
        XCTAssertFalse(other.reads.contains { $0.hasPrefix("/proc/-1/") || $0.hasPrefix("/proc/0/") })
        XCTAssertTrue(shell.reads.isEmpty)
        let delegated = PortalWorkspace(bus: other, base: workspace)
        XCTAssertEqual(delegated.runningApplication(processIdentifier: 42)?.localizedName, "a ) (test) b")
        XCTAssertEqual(delegated.frontmostApplication?.localizedName, "a ) (test) b")
    }

    func testActivationUsesLiveTargetOnly() throws {
        let app = try XCTUnwrap(workspace.frontmostApplication)
        XCTAssertTrue(app.canActivate)
        app.activate()
        shell.target = .wayland(token: "token")
        app.activate()
        for target: LinuxActivationTarget? in [nil, .x11(windowID: 0), .wayland(token: "")] {
            shell.target = target
            XCTAssertFalse(app.canActivate)
            app.activate()
        }
        shell.target = .x11(windowID: 88)
        shell.files.removeAll()
        XCTAssertTrue(app.isTerminated)
        XCTAssertFalse(app.canActivate)
        app.activate()
        XCTAssertEqual(shell.requests, ["_NET_ACTIVE_WINDOW 77", "xdg_activation_v1 42 token"])
    }
}

private final class ProcessShell: LinuxProcessShell, PortalWorkspaceBus {
    var currentPID: Int32 = 42
    var frontmostPID: Int32? = 42
    let applicationDirectories = ["/user/applications", "/system/applications"]
    var files: [String: String] = [:]
    var reads: [String] = []
    var target: LinuxActivationTarget? = .x11(windowID: 77)
    var requests: [String] = []

    init() { stat() }

    func stat(pid: Int32 = 42, state: String = "S", start: UInt64 = 500) {
        files["/proc/\(pid)/stat"] = "\(pid) (a ) (test) b) \(state) 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 \(start) 20\n"
    }

    func readFile(_ path: String) -> Data? {
        reads.append(path)
        return files[path].map { Data($0.utf8) }
    }

    func activationTarget(for pid: Int32) -> LinuxActivationTarget? { pid == 42 ? target : nil }
    func sendXdgActivationToken(_ token: String, to pid: Int32) { requests.append("xdg_activation_v1 \(pid) \(token)") }
    func requestNetActiveWindow(_ windowID: UInt32) { requests.append("_NET_ACTIVE_WINDOW \(windowID)") }
    func openURI(_ uri: String) -> Bool { XCTFail(); return false }
    func openFile(_ path: String) -> Bool { XCTFail(); return false }
    func showItems(_ uris: [String]) -> Bool { XCTFail(); return false }
    func openDirectory(containing path: String) { XCTFail() }
}

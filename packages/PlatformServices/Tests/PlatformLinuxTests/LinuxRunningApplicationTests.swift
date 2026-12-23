import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxRunningApplicationTests: XCTestCase {
    private let shell = ProcessShell()
    private lazy var workspace = PortalWorkspace(bus: shell, base: Platform.current.workspace, processShell: shell)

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

    func testSnapApplicationsUseInstalledDesktopNames() {
        let uuid = "4706fe54-7802-4808-aa7e-ae8b567239e0"
        shell.messagesLocale = "fr_FR.UTF-8"
        shell.files["/proc/42/cmdline"] = "/snap/chat-client/current/bin/chat\0"
        shell.files["/system/applications/chat-client_chat-ui.desktop"] = "[Desktop Entry]\nName=Chat\nName[fr]=Discussion"
        for unit in ["snap.chat-client.chat-ui-\(uuid).scope", "snap.chat-client.chat-ui.\(uuid).scope", "snap.chat-client.chat-ui.service"] {
            shell.files["/proc/42/cgroup"] = "0::/user.slice/app.slice/\(unit)\n"
            let app = workspace.frontmostApplication
            XCTAssertEqual(app?.bundleIdentifier, "chat-client_chat-ui", unit)
            XCTAssertEqual(app?.localizedName, "Discussion", unit)
        }
        shell.files["/proc/42/cgroup"] = "0::/snap.chat-client_test.chat-ui-\(uuid).scope"
        XCTAssertEqual(workspace.frontmostApplication?.bundleIdentifier, "chat-client+test_chat-ui")
        XCTAssertEqual(workspace.frontmostApplication?.localizedName, "chat")
        for unit in ["snap.chat-client.hook.install-\(uuid).scope", "snap.chat-client.chat-ui.scope"] {
            shell.files["/proc/42/cgroup"] = "0::/\(unit)"
            XCTAssertNil(workspace.frontmostApplication?.bundleIdentifier, unit)
        }
    }

    func testServiceUnitsNameTheApplication() {
        shell.files["/proc/42/cmdline"] = "/usr/bin/okular\0"
        for (unit, id) in [
            ("app-org.kde.amarok.service", "org.kde.amarok"),
            ("app-org.kde.okular@0123456789abcdef.service", "org.kde.okular"),
            ("app-KDE-org.kde.okular@12345.service", "org.kde.okular"),
            ("app-org.example.My\\x2dApp@autostart.service", "org.example.My-App"),
            ("app-flatpak-org.telegram.desktop@a-b.service", "org.telegram.desktop"),
        ] {
            shell.files["/proc/42/cgroup"] = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/\(unit)\n"
            XCTAssertEqual(workspace.frontmostApplication?.bundleIdentifier, id, unit)
        }
        for unit in ["app-@12345.service", "app-a-b-org.kde.okular@12345.service", "app--org.kde.okular.service", "org.kde.okular.service", "app-org.kde.okular.scope"] {
            shell.files["/proc/42/cgroup"] = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/\(unit)\n"
            XCTAssertNil(workspace.frontmostApplication?.bundleIdentifier, unit)
        }
    }

    func testBusActivatedApplicationsUseTheirDesktopEntry() {
        shell.files["/proc/42/cmdline"] = "/usr/bin/nautilus\0--gapplication-service\0"
        shell.files["/system/applications/org.gnome.Nautilus.desktop"] = "[Desktop Entry]\nName=Files\nDBusActivatable=true"
        shell.files["/user/applications/org.example.My-App.desktop"] = "[Desktop Entry]\nName=My App"
        for (unit, id, name) in [
            ("dbus-:1.2-org.gnome.Nautilus@0.service", "org.gnome.Nautilus", "Files"),
            ("dbus-:1.24-org.example.My\\x2dApp@18446744073709551615.service", "org.example.My-App", "My App"),
        ] {
            shell.files["/proc/42/cgroup"] = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/\(unit)\n"
            XCTAssertEqual(workspace.frontmostApplication?.bundleIdentifier, id, unit)
            XCTAssertEqual(workspace.frontmostApplication?.localizedName, name, unit)
        }
        for unit in [
            "dbus-:1.2-org.freedesktop.impl.portal.desktop.gnome@0.service", "dbus-:1.2-org.gnome.Nautilus.service",
            "dbus-:1.2-org.gnome.Nautilus@a.service", "dbus-:1.2-org.gnome.Nautilus@0.scope", "dbus-org.gnome.Nautilus@0.service",
            "dbus-:1.2-a-org.gnome.Nautilus@0.service", "dbus-:1.2-@0.service", "dbus-:1.2-org.gnome.Nautilus\\x2f@0.service",
        ] {
            shell.files["/proc/42/cgroup"] = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/\(unit)\n"
            XCTAssertNil(workspace.frontmostApplication?.bundleIdentifier, unit)
            XCTAssertEqual(workspace.frontmostApplication?.localizedName, "nautilus", unit)
        }
    }

    func testNameFollowsTheLocaleOfMessages() {
        shell.files["/proc/42/cgroup"] = "0::/app-org.gnome.Nautilus-42.scope"
        shell.files["/system/applications/org.gnome.Nautilus.desktop"] = """
        [Desktop Entry]
        Name[sr@latin]=Datoteke
        Name[sr]=Датотеке
        Name[pt_BR]=Arquivos
        Name[pt]=Ficheiros
        Name=Files
        Name[ru]=Файлы
        Name[de]=
        [Desktop Action new-window]
        Name[fr]=Nouvelle fenêtre
        """
        for (locale, name) in [
            ("", "Files"), ("C", "Files"), ("en_US.UTF-8", "Files"), ("fr_FR.UTF-8", "Files"), ("de_DE.UTF-8", "Files"),
            ("ru_RU.UTF-8", "Файлы"), ("ru", "Файлы"), ("pt_BR.UTF-8", "Arquivos"), ("pt_PT", "Ficheiros"),
            ("sr_RS.UTF-8@latin", "Datoteke"), ("sr_RS", "Датотеке"),
        ] {
            shell.messagesLocale = locale
            XCTAssertEqual(workspace.frontmostApplication?.localizedName, name, locale)
        }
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
    var messagesLocale = ""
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

#if !os(Windows)
import Foundation
import PlatformServices
import XCTest
@testable import PlatformLinux

final class LinuxSettingsTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID())")
    private var programs: URL { folder.appendingPathComponent("bin") }
    private var record: URL { folder.appendingPathComponent("started") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("share/applications"), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func install(_ names: String..., panels: [String] = []) throws {
        for name in names {
            let program = programs.appendingPathComponent(name)
            try Data("#!/bin/sh\necho \"\(name)\" \"$@\" >\"\(record.path).new\" && mv \"\(record.path).new\" \"\(record.path)\"\n".utf8).write(to: program)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        }
        for panel in panels { try Data().write(to: folder.appendingPathComponent("share/applications/\(panel)-panel.desktop")) }
    }

    private func workspace(_ desktop: String?, path: String? = nil) -> PortalWorkspace {
        var environment = ["PATH": path ?? "\(folder.path)/none:\(folder.path)/broken:\(programs.path)", "XDG_DATA_DIRS": "\(folder.path)/none:\(folder.path)/share"]
        environment["XDG_CURRENT_DESKTOP"] = desktop
        let workspace = PortalWorkspace(bus: SilentWorkspaceBus(), base: Platform.headless().workspace)
        workspace.settings = LinuxSettings(environment)
        return workspace
    }

    private func started(by desktop: String?, _ page: PlatformSettingsPage) -> String? {
        try? FileManager.default.removeItem(at: record)
        let service: PlatformWorkspace = workspace(desktop)
        guard service.openSettings(page) else { return nil }
        let end = Date() + 30
        while Date() < end {
            if let text = try? String(contentsOf: record, encoding: .utf8) { return text.trimmingCharacters(in: .newlines) }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return "nothing"
    }

    func testEachDesktopOpensItsOwnProgramAtThePage() throws {
        try install("gnome-control-center", "budgie-control-center", "systemsettings", "cinnamon-settings", "mate-notification-properties", "mate-volume-control",
                    "xfce4-notifyd-config", "pavucontrol", "lxqt-config-notificationd", "pavucontrol-qt", "cosmic-settings",
                    panels: ["gnome-notifications", "gnome-sound", "gnome-privacy", "budgie-notifications", "budgie-sound"])
        let expected: [(String, notifications: String, microphone: String)] = [
            ("GNOME", "gnome-control-center notifications", "gnome-control-center sound"),
            ("Budgie", "budgie-control-center notifications", "budgie-control-center sound"),
            ("KDE", "systemsettings kcm_notifications", "systemsettings kcm_pulseaudio"),
            ("X-Cinnamon", "cinnamon-settings notifications", "cinnamon-settings sound"),
            ("MATE", "mate-notification-properties", "mate-volume-control"),
            ("XFCE", "xfce4-notifyd-config", "pavucontrol"),
            ("LXQt", "lxqt-config-notificationd", "pavucontrol-qt"),
            ("COSMIC", "cosmic-settings", "cosmic-settings sound"),
        ]
        for (desktop, notifications, microphone) in expected {
            XCTAssertEqual(started(by: desktop, .notifications), notifications)
            XCTAssertEqual(started(by: desktop, .microphone), microphone)
        }
        XCTAssertEqual(started(by: "KDE", .camera), "systemsettings kcm_app-permissions")
    }

    func testTheCameraPageMovedInNewerGNOME() throws {
        try install("gnome-control-center", panels: ["gnome-camera", "gnome-microphone", "gnome-sound"])
        let broken = folder.appendingPathComponent("broken")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data().write(to: broken.appendingPathComponent("gnome-control-center"))
        XCTAssertEqual(started(by: "ubuntu:GNOME", .camera), "gnome-control-center camera")
        XCTAssertEqual(started(by: "ubuntu:GNOME", .microphone), "gnome-control-center microphone")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("share/applications/gnome-camera-panel.desktop"))
        try install(panels: ["gnome-privacy"])
        XCTAssertEqual(started(by: "ubuntu:GNOME", .camera), "gnome-control-center privacy camera")
    }

    func testWithoutThePageTheSettingsOpenAtTheirStart() throws {
        try install("gnome-control-center", "xfce4-settings-manager")
        XCTAssertEqual(started(by: "GNOME", .notifications), "gnome-control-center")
        XCTAssertEqual(started(by: "XFCE", .camera), "xfce4-settings-manager")
        XCTAssertEqual(started(by: "Budgie:GNOME", .camera), "gnome-control-center")
    }

    func testNothingStartsWhereNothingFits() throws {
        XCTAssertNil(started(by: "GNOME", .notifications))
        try install("gnome-control-center", panels: ["gnome-notifications"])
        for desktop in [nil, "", "sway", "gnome"] { XCTAssertNil(started(by: desktop, .notifications)) }
        for page in [PlatformSettingsPage.speechRecognition, .sharing, .accessibility, .inputMonitoring, .storage] {
            XCTAssertNil(started(by: "GNOME", page))
        }
        let here = FileManager.default.currentDirectoryPath.split(separator: "/").map { _ in "../" }.joined()
        XCTAssertTrue(FileManager.default.fileExists(atPath: here + programs.path.dropFirst()))
        XCTAssertFalse(workspace("GNOME", path: here + programs.path.dropFirst()).openSettings(.notifications))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: programs.appendingPathComponent("gnome-control-center").path)
        XCTAssertNil(started(by: "GNOME", .notifications))
    }
}

private final class SilentWorkspaceBus: PortalWorkspaceBus {
    func openURI(_ uri: String) -> Bool { false }
    func openFile(_ path: String) -> Bool { false }
    func showItems(_ uris: [String]) -> Bool { false }
    func openDirectory(containing path: String) {}
}
#endif

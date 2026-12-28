#if !os(Windows)
import Foundation
@testable import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class LinuxTextScaleTests: XCTestCase {
    private lazy var root = temporaryFolder("text-scale-")

    private func write(_ text: String, to path: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func follow(_ desktop: String, _ display: String, value: String, changed: @escaping (Double) -> Void) throws -> LinuxTextScale? {
        try write("#!/bin/sh\necho \"$@\" > '\(root.path)/asked'\ncat '\(root.path)/value'\n", to: "bin/gsettings")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path + "/bin/gsettings")
        try write(value + "\n", to: "value")
        try write("", to: ".config/dconf/user")
        return LinuxTextScale(["XDG_CURRENT_DESKTOP": desktop, "WAYLAND_DISPLAY": display, "PATH": root.path + "/bin:/usr/bin:/bin"], home: root.path, changed: changed)
    }

    func testLargeTextIsTakenAndFollowed() throws {
        let lock = NSLock()
        var factors: [Double] = []
        let changed = expectation(description: "changed")
        let watched = try XCTUnwrap(follow("ubuntu:GNOME", "wayland-0", value: "1.5") { factor in
            if lock.withLock({ factors.append(factor); return factors.count }) == 2 { changed.fulfill() }
        })
        XCTAssertEqual(try String(contentsOfFile: root.path + "/asked", encoding: .utf8), "get org.gnome.desktop.interface text-scaling-factor\n")
        try write("1.25\n", to: "value")
        try write("changed", to: ".config/dconf/user")
        wait(for: [changed], timeout: 10)
        XCTAssertEqual(lock.withLock { factors }, [1.5, 1.25])
        withExtendedLifetime(watched) {}
    }

    func testAStrangeValueChangesNothing() throws {
        for value in ["0.0", "nan", "10.0", "'large'", ""] {
            var factors: [Double] = []
            let watched = try follow("GNOME", "wayland-0", value: value) { factors.append($0) }
            XCTAssertEqual(factors, [1], value)
            withExtendedLifetime(watched) {}
        }
    }

    func testX11AndOtherDesktopsAreLeftAlone() throws {
        XCTAssertNil(try follow("GNOME", "", value: "1.5") { _ in XCTFail() })
        XCTAssertNil(try follow("KDE", "wayland-0", value: "1.5") { _ in XCTFail() })
    }
}
#endif

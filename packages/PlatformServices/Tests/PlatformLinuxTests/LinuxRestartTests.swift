#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class LinuxRestartTests: XCTestCase {
    private let files = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("restart-\(UUID().uuidString)")
    private var program: String { root.path + #"/Tele gram's "app" $HOME"# }
    private var started: [Process] = []
    private var isWaiting = true
    private var app: LinuxApplication!

    override func setUpWithError() throws {
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        XCTAssertTrue(files.createFile(atPath: program, contents: nil, attributes: [.posixPermissions: 0o755]))
        app = LinuxApplication(host: LinuxApplicationTests.Host())
        app.flatpakInfo = root.path + "/flatpak-info"
        app.program = program
        app.start = { [unowned self] process in
            started.append(process)
            return { self.isWaiting }
        }
    }

    override func tearDownWithError() throws { try files.removeItem(at: root) }

    private func assertRestartFails(_ code: CocoaError.Code, line: UInt = #line) {
        XCTAssertThrowsError(try app.relaunchAfterExit(), line: line) { XCTAssertEqual(($0 as? CocoaError)?.code, code, line: line) }
    }

    func testAShellWaitsForTheEndOfTheAppAndStartsTheProgramWithItsArguments() throws {
        XCTAssertEqual(LinuxApplication(host: LinuxApplicationTests.Host()).program, Bundle.main.executableURL?.path)
        app.restartArguments = ["--root", "/a \"folder\" $HOME"]
        try app.relaunchAfterExit()
        XCTAssertEqual(started.count, 1)
        XCTAssertEqual(started[0].executableURL?.path, "/bin/sh")
        XCTAssertEqual(started[0].arguments, ["-c", #"read -r line; exec "$@" </dev/null"#, "telegram-restart", program, "--root", "/a \"folder\" $HOME"])
        let exit = try XCTUnwrap(app.restart?.exit.fileDescriptor), input = try XCTUnwrap(started[0].standardInput as? FileHandle)
        XCTAssertEqual(fcntl(exit, F_GETFD) & FD_CLOEXEC, FD_CLOEXEC)
        let end = LinuxDescriptor(dup(input.fileDescriptor))
        XCTAssertNil(try end.read(upTo: 1, for: 0))
        app = nil
        XCTAssertThrowsError(try end.read(upTo: 1, for: 0))
    }

    func testOnlyOneShellWaitsAtATime() throws {
        try app.relaunchAfterExit()
        try app.relaunchAfterExit()
        XCTAssertEqual(started.count, 1)
        isWaiting = false
        try app.relaunchAfterExit()
        XCTAssertEqual(started.count, 2)
    }

    func testARestartThatCannotWorkThrowsAndCanBeRepeated() throws {
        let start = app.start
        app.start = { _ in throw CocoaError(.fileReadNoPermission) }
        assertRestartFails(.fileReadNoPermission)
        app.start = start
        XCTAssertTrue(files.createFile(atPath: app.flatpakInfo, contents: nil))
        assertRestartFails(.featureUnsupported)
        try files.removeItem(atPath: app.flatpakInfo)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: program)
        assertRestartFails(.executableNotLoadable)
        app.program = root.path + "/missing"
        assertRestartFails(.executableNotLoadable)
        app.program = nil
        assertRestartFails(.executableNotLoadable)
        XCTAssertEqual(started.count, 0)
        app.program = program
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
        try app.relaunchAfterExit()
        XCTAssertEqual(started.count, 1)
    }
}
#endif

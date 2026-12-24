#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class LinuxRestartTests: XCTestCase {
    private let files = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("restart-\(UUID().uuidString)")
    private var program: URL { root.appendingPathComponent(#"Tele gram's "app" $HOME"#) }
    private var flatpakInfo: URL { root.appendingPathComponent("flatpak-info") }
    private var commands = Pipe()
    private var app = Process()
    private var asked = 0

    override class func setUp() {
        guard let folder = ProcessInfo.processInfo.environment["RESTART_TEST_APP"] else { return }
        let app = LinuxApplication(host: LinuxApplicationTests.Host())
        app.flatpakInfo = folder + "/flatpak-info"
        for number in 1... {
            var answer = "started"
            switch readLine() {
            case "helper": system("sleep 30 &")
            case "restart": do { try app.relaunchAfterExit() } catch { answer = "\((error as? CocoaError)?.code.rawValue ?? 0)" }
            default: exit(0)
            }
            try? Data(answer.utf8).write(to: URL(fileURLWithPath: folder + "/answer-\(number)"), options: .atomic)
        }
    }

    override func setUpWithError() throws { try files.createDirectory(at: root, withIntermediateDirectories: false) }

    override func tearDownWithError() throws {
        stop()
        try files.removeItem(at: root)
    }

    private func stop() {
        waiting.compactMap { Int32($0) }.forEach { kill($0, SIGKILL) }
        guard app.processIdentifier > 0 else { return }
        kill(-app.processIdentifier, SIGKILL)
        app.waitUntilExit()
    }

    private func start() throws {
        let tests = try XCTUnwrap(Bundle.main.executableURL)
        do { try files.linkItem(at: tests, to: program) } catch { try files.copyItem(at: tests, to: program) }
        (app, commands, asked) = (Process(), Pipe(), 0)
        app.executableURL = program
        app.arguments = ["PlatformLinuxTests.LinuxRestartTests"]
        app.environment = ProcessInfo.processInfo.environment.merging(["RESTART_TEST_APP": root.path]) { $1 }
        app.standardInput = commands
        app.standardOutput = FileHandle.nullDevice
        try app.run()
        XCTAssertEqual(try ask("helper"), "started")
    }

    private func ask(_ command: String) throws -> String {
        asked += 1
        try commands.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
        return try read("answer-\(asked)")
    }

    private func read(_ name: String) throws -> String {
        let file = root.appendingPathComponent(name)
        try wait { files.fileExists(atPath: file.path) }
        defer { try? files.removeItem(at: file) }
        return try String(contentsOf: file, encoding: .utf8)
    }

    private func wait(for condition: () throws -> Bool) throws {
        let end = Date().addingTimeInterval(10)
        while try !condition() {
            guard Date() < end else { throw CocoaError(.userCancelled) }
            usleep(5000)
        }
    }

    private func update() throws {
        let next = root.appendingPathComponent("next")
        try Data("""
        #!/bin/sh
        echo "$# arguments, old copy: $(readlink /proc/\(app.processIdentifier)/exe || echo gone), input: $(readlink /proc/$$/fd/0)" > '\(root.path)/part'
        mv '\(root.path)/part' '\(root.path)/started'
        """.utf8).write(to: next)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: next.path)
        try files.removeItem(at: program)
        try files.moveItem(at: next, to: program)
    }

    private var waiting: [String] {
        ((try? files.contentsOfDirectory(atPath: "/proc")) ?? []).filter {
            guard Int32($0) != nil, let command = files.contents(atPath: "/proc/\($0)/cmdline") else { return false }
            return String(decoding: command, as: UTF8.self).hasSuffix("telegram-restart\0\(program.path)\0")
        }
    }

    private func expectOneWaitingCopy(line: UInt = #line) throws {
        try wait {
            files.fileExists(atPath: root.path + "/started") || !waiting.isEmpty && waiting.allSatisfy {
                files.contents(atPath: "/proc/\($0)/status").map { String(decoding: $0, as: UTF8.self).contains("State:\tS") } ?? false
            }
        }
        XCTAssertFalse(files.fileExists(atPath: root.path + "/started"), line: line)
        XCTAssertEqual(waiting.count, 1, line: line)
    }

    func testTheUpdatedProgramStartsOnceAfterTheExitAndWithoutTheOldArguments() throws {
        try start()
        try update()
        XCTAssertEqual(try ask("restart"), "started")
        XCTAssertEqual(try ask("restart"), "started")
        XCTAssertEqual(try ask("helper"), "started")
        try expectOneWaitingCopy()
        try commands.fileHandleForWriting.close()
        XCTAssertEqual(try read("started"), "0 arguments, old copy: gone, input: /dev/null\n")
    }

    func testItComesBackAfterACrashAndWhenItsTerminalCloses() throws {
        for (signal, group) in [(SIGKILL, Int32(1)), (SIGHUP, -1)] {
            try start()
            try update()
            XCTAssertEqual(try ask("restart"), "started")
            try expectOneWaitingCopy()
            XCTAssertEqual(kill(group * app.processIdentifier, signal), 0)
            XCTAssertEqual(try read("started"), "0 arguments, old copy: gone, input: /dev/null\n")
            stop()
            try files.removeItem(at: program)
        }
    }

    func testARestartThatCannotWorkThrowsAndCanBeRepeated() throws {
        try start()
        try Data().write(to: flatpakInfo)
        XCTAssertEqual(try ask("restart"), "\(CocoaError.featureUnsupported.rawValue)")
        try files.removeItem(at: flatpakInfo)
        try update()
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: program.path)
        XCTAssertEqual(try ask("restart"), "\(CocoaError.executableNotLoadable.rawValue)")
        try files.removeItem(at: program)
        XCTAssertEqual(try ask("restart"), "\(CocoaError.executableNotLoadable.rawValue)")
        XCTAssertEqual(waiting, [])
        try Data("#!/bin/sh\n".utf8).write(to: program)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        XCTAssertEqual(try ask("restart"), "started")
        try expectOneWaitingCopy()
        waiting.compactMap { Int32($0) }.forEach { kill($0, SIGKILL) }
        try wait { try ask("restart") == "started" && !waiting.isEmpty }
        try expectOneWaitingCopy()
    }
}
#endif

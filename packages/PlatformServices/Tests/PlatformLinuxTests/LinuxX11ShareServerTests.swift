#if os(Linux)
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxX11ShareServerTests: XCTestCase {
    private var processes: [Process] = []
    private var environment: [String: String] = [:]
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("x11-share-\(UUID().uuidString)")

    override func tearDown() {
        for process in processes.reversed() where process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    @discardableResult
    private func start(_ tool: String, _ arguments: [String], output: Pipe? = nil) throws -> Process {
        guard let path = ["/usr/bin/", "/usr/local/bin/"].map({ $0 + tool }).first(where: FileManager.default.isExecutableFile) else {
            throw XCTSkip("\(tool) is not installed")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.standardOutput = output ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        processes.append(process)
        return process
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        try start(tool, arguments).waitUntilExit()
    }

    private func startServer() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        environment = ["HOME": folder.path, "PATH": "/usr/local/bin:/usr/bin:/bin"]
        func field(_ bytes: [UInt8]) -> [UInt8] { [UInt8(bytes.count >> 8), UInt8(bytes.count & 0xff)] + bytes }
        let cookie = (0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) }
        let authority = folder.appendingPathComponent("authority")
        try Data([0xff, 0xff] + field([]) + field([]) + field([UInt8]("MIT-MAGIC-COOKIE-1".utf8)) + field(cookie)).write(to: authority)
        let output = Pipe()
        try start("Xvfb", ["-displayfd", "1", "-screen", "0", "1280x720x24", "-nolisten", "tcp", "-noreset", "-auth", authority.path], output: output)
        var line: [UInt8] = []
        while line.last != 10 {
            let part = output.fileHandleForReading.availableData
            guard !part.isEmpty else { throw XCTSkip("Xvfb did not start") }
            line += part
        }
        environment["DISPLAY"] = ":" + String(decoding: line.dropLast(), as: UTF8.self)
        environment["XAUTHORITY"] = authority.path
    }

    private func shown(_ sharing: LinuxX11ScreenSharing, windows titles: [String], file: StaticString = #filePath, line: UInt = #line) -> [PlatformShareSource] {
        let end = Date().addingTimeInterval(10)
        while true {
            let windows = sharing.sources().filter { $0.kind == .window }
            if windows.map(\.title) == titles || Date() > end {
                XCTAssertEqual(windows.map(\.title), titles, file: file, line: line)
                return windows
            }
            usleep(50_000)
        }
    }

    private func open(_ title: String, _ size: String = "300x200") throws -> Process {
        try start("xlogo", ["-title", title, "-geometry", size])
    }

    func testTheListFollowsAPrivateXServer() throws {
        try startServer()
        for tool in ["openbox", "xlogo", "xdotool", "xprop"] where !["/usr/bin/", "/usr/local/bin/"].contains(where: { FileManager.default.isExecutableFile(atPath: $0 + tool) }) {
            throw XCTSkip("\(tool) is not installed")
        }
        try start("openbox", ["--sm-disable"])
        let server = try XCTUnwrap(LinuxX11ShareServer(environment: environment))
        let sharing = LinuxX11ScreenSharing(system: server, ownProcess: 4242)

        var heard: [[String]] = []
        let observation = LinuxX11ScreenSharing(system: server, ownProcess: 4242, schedule: { PlatformBlockObservation.repeating(every: 0.05, $0) })
            .observeSources { heard.append($0.filter { $0.kind == .window }.map(\.title)) }
        defer { observation.cancel() }
        func hear(_ titles: [String], line: UInt = #line) {
            let end = Date().addingTimeInterval(10)
            while heard.last != titles, Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            XCTAssertEqual(heard.last, titles, line: line)
        }

        let screen = try XCTUnwrap(sharing.sources().first)
        XCTAssertEqual([screen.kind == .screen ? screen.title : "", "\(screen.pixelWidth)x\(screen.pixelHeight)"], ["Screen", "1280x720"])

        let first = try open("First")
        let firstWindow = try XCTUnwrap(shown(sharing, windows: ["First"]).first)
        XCTAssertEqual([firstWindow.pixelWidth, firstWindow.pixelHeight], [300, 200])
        let number = try XCTUnwrap(firstWindow.id.split(separator: "_").last.map(String.init))
        hear(["First"])

        _ = try open("Second", "400x250")
        _ = shown(sharing, windows: ["Second", "First"])
        hear(["First", "Second"])

        try run("xdotool", ["set_window", "--name", "Renamed - заметки", number])
        _ = shown(sharing, windows: ["Second", "Renamed - заметки"])
        hear(["Renamed - заметки", "Second"])

        try run("xdotool", ["windowminimize", number])
        _ = shown(sharing, windows: ["Second"])
        hear(["Second"])

        try run("xdotool", ["windowmap", number])
        _ = shown(sharing, windows: ["Renamed - заметки", "Second"])
        hear(["Second", "Renamed - заметки"])

        try run("xprop", ["-id", number, "-f", "_NET_WM_PID", "32c", "-set", "_NET_WM_PID", "4242"])
        _ = shown(sharing, windows: ["Second"])
        try run("xprop", ["-id", number, "-remove", "_NET_WM_PID"])
        _ = shown(sharing, windows: ["Renamed - заметки", "Second"])

        first.terminate()
        _ = shown(sharing, windows: ["Second"])
        hear(["Second"])

        var stranger = environment
        stranger["XAUTHORITY"] = folder.appendingPathComponent("missing").path
        XCTAssertEqual(try XCTUnwrap(LinuxX11ShareServer(environment: stranger)).read().monitors, [])
    }

    func testEveryMonitorOfTheServerIsAScreen() throws {
        try startServer()
        try run("xrandr", ["--setmonitor", "right", "640/170x720/190+640+0", "screen"])
        try run("xrandr", ["--setmonitor", "left", "640/170x720/190+0+0", "none"])
        let server = try XCTUnwrap(LinuxX11ShareServer(environment: environment))
        let monitors = server.read().monitors
        XCTAssertEqual(monitors.map(\.monitor.name).sorted(), ["left", "right"])
        XCTAssertEqual(monitors.map(\.monitor.geometry).sorted { $0.x < $1.x },
                       [LinuxRect(x: 0, y: 0, width: 640, height: 720), LinuxRect(x: 640, y: 0, width: 640, height: 720)])
        XCTAssertFalse(monitors.contains { $0.number == 0 })
        let screens = LinuxX11ScreenSharing(system: server, ownProcess: 1).sources()
        XCTAssertEqual(screens.map(\.title), ["Screen 1", "Screen 2"])
        XCTAssertEqual(screens.map(\.id), monitors.sorted { $0.monitor.geometry.x < $1.monitor.geometry.x }.map { "desktop_capturer_screen_\($0.number)" })
    }

    func testAServerThatIsGoneGivesAnEmptyList() throws {
        try startServer()
        let server = try XCTUnwrap(LinuxX11ShareServer(environment: environment))
        XCTAssertFalse(server.read().monitors.isEmpty)
        processes[0].terminate()
        processes[0].waitUntilExit()
        XCTAssertEqual(server.read().monitors, [])
        XCTAssertEqual(server.read().windowsFromFrontToBack, [])
    }
}
#endif

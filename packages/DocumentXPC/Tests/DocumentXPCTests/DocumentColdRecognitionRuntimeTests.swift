import XCTest

final class DocumentColdRecognitionRuntimeTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testFreshRecognitionHelperServicesFoundationRunLoopSources() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/DocumentService/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let service = try XCTUnwrap(plist["XPCService"] as? [String: Any])
        XCTAssertEqual(service["RunLoopType"] as? String, "NSRunLoop")
    }

    func testSignedLabPreservesTheProductionRecognitionRunLoop() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [root.appendingPathComponent("tools/tests/docs-lab/bundle.py").path, directory.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        for name in ["DocumentService", "DocumentFastService"] {
            let data = try Data(contentsOf: directory.appendingPathComponent("Contents/XPCServices/\(name).xpc/Contents/Info.plist"))
            let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let service = try XCTUnwrap(plist["XPCService"] as? [String: Any])
            XCTAssertEqual(service["RunLoopType"] as? String, "NSRunLoop")
        }
    }

    func testServiceRuntimeDeliversFrameworkRunLoopCallbacks() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("main.swift")
        let program = """
        import Foundation
        import CoreFoundation
        RunLoop.main.add(Timer(timeInterval: 60, repeats: true) { _ in }, forMode: .default)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            CFRunLoopPerformBlock(CFRunLoopGetMain(), RunLoop.Mode.default.rawValue as NSString) { exit(0) }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { exit(42) }
        if CommandLine.arguments[1] == "NSRunLoop" { RunLoop.main.run() }
        else { dispatchMain() }
        """
        try program.write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        let executable = directory.appendingPathComponent("probe")
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", source.path, "-o", executable.path, "-module-cache-path", directory.appendingPathComponent("modules").path]
        try compiler.run()
        compiler.waitUntilExit()
        XCTAssertEqual(compiler.terminationStatus, 0)
        guard compiler.terminationStatus == 0 else { return }
        let data = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/DocumentService/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let service = try XCTUnwrap(plist["XPCService"] as? [String: Any])
        let runtime = try XCTUnwrap(service["RunLoopType"] as? String)
        for (choice, expected): (String, Int32) in [(runtime, 0), ("dispatch_main", 42)] {
            let probe = Process()
            probe.executableURL = executable
            probe.arguments = [choice]
            try probe.run()
            probe.waitUntilExit()
            XCTAssertEqual(probe.terminationStatus, expected)
        }
    }
}

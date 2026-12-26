import Foundation
import LoomAppsCore
#if os(Windows) || os(Linux)
import IsolatedProcess
#endif

final class LoomAppProcess {
    private let process: Backend
    let channel: LoomAppChannel
    var processIdentifier: Int32 { process.processIdentifier }
    var isRunning: Bool { process.isRunning }

    init(helper: URL, arguments: [String], label: String, onEnd: @escaping (String) -> Void) throws {
        (process, channel) = try Self.start(helper: helper, arguments: arguments, label: label, onEnd: onEnd)
    }

    func terminate() { process.terminate() }
}

extension LoomAppProcess {
    #if os(Windows) || os(Linux)
    private typealias Backend = IsolatedProgram

    private static func start(helper: URL, arguments: [String], label: String, onEnd: @escaping (String) -> Void) throws -> (IsolatedProgram, LoomAppChannel) {
        var channel: LoomAppChannel?
        let connect: (LoomAppChannel.Descriptor, LoomAppChannel.Descriptor) -> Bool = { input, output in
            channel = LoomAppChannel(duplicatingRead: input, write: output, label: label)
            return channel != nil
        }
        guard let program = try launch(helper: helper, arguments: arguments, connect: connect, onEnd: onEnd),
              let channel else {
            throw LoomAppStoreError("helper_failed", "Could not start the app in its own protected process.")
        }
        return (program, channel)
    }

    #if os(Windows)
    static let bundledPath = "loom-app-host.exe"
    var isContained: Bool { true }

    private static func launch(helper: URL, arguments: [String], connect: (LoomAppChannel.Descriptor, LoomAppChannel.Descriptor) -> Bool, onEnd: @escaping (String) -> Void) throws -> IsolatedProgram? {
        let folder = helper.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let files = names.filter { $0.hasPrefix("Loom") && ($0.hasSuffix(".resources") || $0.hasSuffix(".bundle")) }.map { folder.appendingPathComponent($0).path }
        return IsolatedProgram(path: helper.path, files: files, showsWindow: !arguments.contains("--headless"), connect: connect) { status in
            onEnd(status >= 0x8000_0000 ? "crashed (0x\(String(status, radix: 16)))" : "exited (\(status))")
        }
    }
    #else
    static let bundledPath = "loom-app-host"
    var isContained: Bool { process.isContained }

    private static func launch(helper: URL, arguments: [String], connect: (LoomAppChannel.Descriptor, LoomAppChannel.Descriptor) -> Bool, onEnd: @escaping (String) -> Void) throws -> IsolatedProgram? {
        guard arguments.contains("--headless") else {
            throw LoomAppStoreError("unavailable", "Loom apps have no window on Linux yet.")
        }
        return IsolatedProgram(path: helper.path, connect: connect) { ending in
            switch ending {
            case let .exited(status): onEnd("exited (\(status))")
            case let .killed(signal): onEnd("crashed (signal \(signal))")
            }
        }
    }
    #endif
    #else
    private typealias Backend = Process
    static let bundledPath = "Contents/Helpers/\(LoomAppsManager.helperName).app/Contents/MacOS/\(LoomAppsManager.helperName)"
    private static let environmentKeys = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "PATH"]
    var isContained: Bool { true }

    private static func start(helper: URL, arguments: [String], label: String, onEnd: @escaping (String) -> Void) throws -> (Process, LoomAppChannel) {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = helper
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.environment = ProcessInfo.processInfo.environment.filter { environmentKeys.contains($0.key) }
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            onEnd(finished.terminationReason == .uncaughtSignal ? "crashed (signal \(status))" : "exited (\(status))")
        }
        guard let channel = LoomAppChannel(duplicatingRead: output.fileHandleForReading, write: input.fileHandleForWriting, label: label) else {
            throw LoomAppStoreError("helper_failed", "Could not open a channel to the app.")
        }
        do {
            try process.run()
        } catch {
            channel.close()
            throw error
        }
        output.fileHandleForReading.closeFile()
        input.fileHandleForWriting.closeFile()
        return (process, channel)
    }
    #endif
}

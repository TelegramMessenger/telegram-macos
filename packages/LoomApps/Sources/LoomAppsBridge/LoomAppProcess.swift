import Foundation
import LoomAppsCore
#if os(Windows) || os(Linux)
import IsolatedProcess
#endif

final class LoomAppProcess {
    #if os(Windows)
    static let bundledPath = "loom-app-host.exe"
    private let process: IsolatedProgram
    #elseif os(Linux)
    static let bundledPath = "loom-app-host"
    private let process: IsolatedProgram
    #else
    static let bundledPath = "Contents/Helpers/\(LoomAppsManager.helperName).app/Contents/MacOS/\(LoomAppsManager.helperName)"
    private static let environmentKeys = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "PATH"]
    private let process = Process()
    #endif
    let channel: LoomAppChannel

    var processIdentifier: Int32 { process.processIdentifier }
    var isRunning: Bool { process.isRunning }
    #if os(Linux)
    var isContained: Bool { process.isContained }
    #else
    let isContained = true
    #endif

    init(helper: URL, arguments: [String], label: String, onEnd: @escaping (String) -> Void) throws {
        #if os(Windows)
        let folder = helper.deletingLastPathComponent()
        var channel: LoomAppChannel?
        let program = IsolatedProgram(path: helper.path, files: Self.files(in: folder), showsWindow: !arguments.contains("--headless"), connect: { input, output in
            channel = LoomAppChannel(duplicatingRead: input, write: output, label: label)
            return channel != nil
        }, onEnd: { status in
            let crashed = status >= 0x8000_0000
            onEnd(crashed ? "crashed (0x\(String(status, radix: 16)))" : "exited (\(status))")
        })
        guard let program, let channel else {
            throw LoomAppStoreError("helper_failed", "Could not start the app in its own protected process.")
        }
        self.process = program
        self.channel = channel
        #elseif os(Linux)
        guard arguments.contains("--headless") else {
            throw LoomAppStoreError("unavailable", "Loom apps have no window on Linux yet.")
        }
        var channel: LoomAppChannel?
        let program = IsolatedProgram(path: helper.path, connect: { input, output in
            channel = LoomAppChannel(duplicatingRead: input, write: output, label: label)
            return channel != nil
        }, onEnd: { ending in
            switch ending {
            case let .exited(status): onEnd("exited (\(status))")
            case let .killed(signal): onEnd("crashed (signal \(signal))")
            }
        })
        guard let program, let channel else {
            throw LoomAppStoreError("helper_failed", "Could not start the app in its own protected process.")
        }
        self.process = program
        self.channel = channel
        #else
        let input = Pipe()
        let output = Pipe()
        process.executableURL = helper
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let environment = ProcessInfo.processInfo.environment
        process.environment = environment.filter { Self.environmentKeys.contains($0.key) }
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            let crashed = finished.terminationReason == .uncaughtSignal
            onEnd(crashed ? "crashed (signal \(status))" : "exited (\(status))")
        }
        guard let channel = LoomAppChannel(duplicatingRead: output.fileHandleForReading,
                                           write: input.fileHandleForWriting,
                                           label: label) else {
            throw LoomAppStoreError("helper_failed", "Could not open a channel to the app.")
        }
        self.channel = channel
        do {
            try process.run()
        } catch {
            channel.close()
            throw error
        }
        output.fileHandleForReading.closeFile()
        input.fileHandleForWriting.closeFile()
        #endif
    }

    func terminate() { process.terminate() }

    #if os(Windows)
    private static func files(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix("Loom") && ($0.hasSuffix(".resources") || $0.hasSuffix(".bundle")) }.map { folder.appendingPathComponent($0).path }
    }
    #endif
}

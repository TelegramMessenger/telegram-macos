import Foundation
import LoomAppsCore
#if os(Windows)
import IsolatedProcess

final class LoomAppProcess {
    static let bundledPath = "loom-app-host.exe"
    let channel: LoomAppChannel
    private let program: IsolatedProgram

    var processIdentifier: Int32 { program.processIdentifier }
    var isRunning: Bool { program.isRunning }

    init(helper: URL, arguments: [String], label: String, onEnd: @escaping (String) -> Void) throws {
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
        self.program = program
        self.channel = channel
    }

    func terminate() { program.terminate() }

    private static func files(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix("Loom") && $0.hasSuffix(".resources") }.map { folder.appendingPathComponent($0).path }
    }
}
#else

final class LoomAppProcess {
    static let bundledPath = "Contents/Helpers/\(LoomAppsManager.helperName).app/Contents/MacOS/\(LoomAppsManager.helperName)"
    private static let environmentKeys = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TMPDIR", "PATH"]
    let channel: LoomAppChannel
    private let process = Process()

    var processIdentifier: Int32 { process.processIdentifier }
    var isRunning: Bool { process.isRunning }

    init(helper: URL, arguments: [String], label: String, onEnd: @escaping (String) -> Void) throws {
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
    }

    func terminate() { process.terminate() }
}
#endif

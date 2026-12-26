import AppUpdates
import Foundation

let program = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let folder = program.deletingLastPathComponent()
let installation = UpdateInstallation(folder: folder, program: program.lastPathComponent)

func text(_ name: String) -> String { (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? "" }

func log(_ line: String) {
    let file = folder.deletingLastPathComponent().appendingPathComponent("log")
    if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
    guard let handle = try? FileHandle(forWritingTo: file) else { return }
    handle.seekToEndOfFile()
    handle.write(Data((line + "\n").utf8))
    handle.closeFile()
}

let build = text("build"), behaviour = text("behaviour"), arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == UpdateInstallation.argument {
    do {
        try installation.replaceAndRestart(Array(arguments.dropFirst()), timeout: 5)
        log("\(build) leaves")
    } catch { log("\(build) stays: \(error)") }
    exit(0)
}
log("\(build) starts \(arguments.last ?? "")")
switch behaviour {
case "fails": exit(3)
case "hangs": Thread.sleep(forTimeInterval: 600)
default: break
}
if !installation.claim() { log("\(build) waits for another copy") }
if installation.recover() { log("\(build) recovers") }
installation.confirmStart(build: build)
guard arguments.count == 4, arguments[0] == "--update", let key = Data(base64Encoded: arguments[2]) else { exit(0) }
let updater = AppUpdater(.init(feed: URL(fileURLWithPath: arguments[1]), publicKey: key, build: build), installation: installation) { state in
    switch state {
    case .ready:
        do {
            try installation.installAfterExit([arguments[3]])
            exit(0)
        } catch {
            log("\(build) can't install: \(error)")
            exit(1)
        }
    case .upToDate, .failed:
        log("\(build) \(state)")
        exit(1)
    default: break
    }
}
updater.check()
RunLoop.main.run(until: Date(timeIntervalSinceNow: 60))
exit(2)

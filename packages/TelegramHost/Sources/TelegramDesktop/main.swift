import CLoomHost
import Foundation
import LoomDesktop
import PlatformServices
import TelegramStart
#if os(macOS)
import PlatformMac
#elseif os(Linux)
import LinuxPortal
import LinuxServices
#elseif os(Windows)
import PlatformWindows
import WindowsServices
#endif

#if os(Windows)
WindowsOutput.prepare()
WindowsLongPaths.allow()
#elseif os(Linux)
PlatformAllocator.shareFewPools()
#endif

func report(_ message: String) { try? FileHandle.standardError.write(contentsOf: Data((message + "\n").utf8)) }

let given = Array(CommandLine.arguments.dropFirst())
if TelegramStart.installsUpdate(given, warn: report) { exit(0) }

var temporary: URL?
do { temporary = try PlatformFiles.usePrivateTemporaryDirectory() } catch { report("The temporary files stay in the shared folder: \(error)") }

var arguments = given
let shareArguments = TelegramStart.takeShare(from: &arguments)
let markedLinks = TelegramStart.takeMarkedLinks(from: &arguments)
let options = arguments

func take(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
    defer { arguments.removeSubrange(index ... index + 1) }
    return arguments[index + 1]
}

func takeFlag(_ name: String) -> Bool {
    defer { arguments.removeAll { $0 == name } }
    return arguments.contains(name)
}

let folder = take("--root").map { URL(fileURLWithPath: $0) } ?? TelegramStart.home
let screen = take("--open"), sample = take("--sample"), pages = take("--pages")
let peer = take("--peer").flatMap(Int.init), story = take("--story").flatMap(Int64.init)
let mapTiles = take("--map-tiles")
let production = takeFlag("--production") || TelegramStart.hasOwnFolder && sample == nil
let removesData = takeFlag("--remove-data")
let isDark = takeFlag("--night") ? true : takeFlag("--day") ? false : nil
let links = markedLinks + TelegramStart.takeLinks(from: &arguments)
let restart = TelegramStart.restartArguments(options, links: links)
var windowButtons: CGPoint?

func end(_ status: Int32) -> Never {
    temporary.map(PlatformFiles.removeDirectory)
    TelegramStart.disarmCrashReports()
    exit(status)
}

do {
    let files = try shareArguments.map { try TelegramStart.sharedFiles($0) }
    files?.problems.forEach { report("Not shared: \($0)") }
    let sharedFiles = files?.paths ?? []
    #if os(macOS)
    Platform.install(MacPlatform(input: WindowInput.start(), portableWindows: true))
    windowButtons = CGPoint(x: 19, y: 19)
    #elseif os(Linux)
    LinuxServices.install(options: StartServices.options())
    StartSound.install()
    #elseif os(Windows)
    WindowsServices.install(options: WindowsServices.Options(input: WindowInput.start(), films: StartFilms.make()))
    #else
    Platform.install(Platform.headless(input: WindowInput.start(), films: StartFilms.make()))
    #endif
    var runPages: ((TelegramStart) throws -> Void)?
    #if DEBUG
    if let sample, arguments.contains("--shot"), takeFlag("--live-checks"), options.contains("--root"),
       ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"] == folder.lastPathComponent, folder.lastPathComponent.hasPrefix("stress-") {
        arguments += repeatElement(["--wait", "0.05"], count: 4000).joined()
        runPages = { start in
            start.inspectSample(in: folder) { command, value, x, y in
                switch command {
                case "key": _ = loom_host_send_key(value, false, false)
                case "type": loom_host_send_text(0, value, .max, .max)
                case "scroll": loom_host_send_scroll(x, y, 0, Float(value) ?? 0)
                case "photo": loom_host_send_files(x, y, sample + "/photo.jpg", true)
                case "hover": loom_host_send_mouse(0, x, y, false, 0)
                case "press", "menu", "resize":
                    for kind: UInt32 in [0, 1, 3, 2] { loom_host_send_mouse(kind, kind < 2 ? x : x + (command == "resize" ? 85 : 1), y, command == "menu", 1) }
                default: break
                }
            }
        }
    }
    if let pages, sample != nil {
        if takeFlag("--press-pages") {
            for _ in 0..<20_000 { arguments += ["--wait", "0.05"] }
            TelegramStart.prepareClicks(report) { point, secondary in
                for kind: UInt32 in 0...2 { loom_host_send_mouse(kind, Float(point.x), Float(point.y), secondary, 1) }
            }
        }
        runPages = { try $0.openEveryPage(of: URL(fileURLWithPath: pages)) }
    }
    #endif
    let program = try LoomHostProgram(TelegramStart.windowArguments(arguments, keptIn: folder), size: TelegramStart.size, identity: HostIdentity(id: StartIdentity.id, name: StartIdentity.name, program: Bundle.main.executablePath ?? CommandLine.arguments[0], earlierID: StartIdentity.earlierID, icon: Bundle.main.path(forResource: "Logo_64", ofType: "png")))
    #if os(Windows)
    WindowsTimeZone.repairCurrent()
    #elseif os(Linux)
    LinuxPlatform.makeSharePreview = StartFilms.shareSurface
    LinuxPlatform.install(searchProvider: (busName: StartSearch.busName, objectPath: StartSearch.objectPath))
    LoomHostProgram.filmEncoders = StartServices.filmEncoders()
    #endif
    Platform.current.application.restartArguments = restart
    registerAutostart()
    if removesData {
        try TelegramStart.removeData(in: folder, warn: report)
        end(0)
    }
    let start: TelegramStart
    do {
        start = try TelegramStart(folder: folder, size: program.size, isDark: isDark, usesTestServers: !production, mapTiles: mapTiles, links: links, files: sharedFiles, activationToken: { loom_host_activation_token($0) }, warn: report)
    } catch let error where !(error is TelegramStart.LinksHandedOver) {
        let failure = StartFailure(error), message = StartFailureWindow(failure, size: program.size, isDark: isDark)
        report(failure.text)
        _ = try program.run(message.window, title: "Telegram")
        guard message.triesAgain else { end(1) }
        Platform.current.application.restartArguments = TelegramStart.retryArguments(restart, links: links, files: sharedFiles)
        try Platform.current.application.relaunchAfterExit()
        exit(0)
    }
    start.window.drawsToFile = arguments.contains("--shot")
    let closing = StartClosing(start.window) { program.staysInTray = $0 }
    if let sample {
        start.start(first: screen, peer: peer, sample: sample, story: story)
        try runPages?(start)
    } else if let screen {
        guard start.open(screen) else { throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "\(screen) can't be opened"]) }
    } else {
        start.start()
    }
    if sample == nil { registerProgram(in: folder) }
    let finished = try withExtendedLifetime(closing) { try program.run(start.window, title: "Telegram", buttons: windowButtons) }
    start.finish(restart: restart)
    exit(finished && start.unopened == nil ? 0 : 1)
} catch is TelegramStart.LinksHandedOver {
    end(0)
} catch {
    report("\(error)")
    end(1)
}

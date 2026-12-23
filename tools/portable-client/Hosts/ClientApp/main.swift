import CLoomHost
import ClientPlatform
import ClientSession
import Foundation
import IsolatedProcess
import SwiftSignalKit
import TelegramCore

struct ClientOptions {
    static let usage = "usage: ClientApp [--root folder] [--documents folder] [--sample] [--production] [--walk chats] [--size WxH] [--scale n] [--theme Day|Night] [--verbose] [--shot out.png] [steps] | --compile app"

    var root = URL.documentsDirectoryFallback.appendingPathComponent("TelegramPortable").path
    var documents: URL?
    var compiled: URL?
    var sample = false
    var production = false
    var walk = 0
    var rest: [String] = []

    init(_ arguments: [String]) {
        var values = arguments[...]
        while let argument = values.popFirst() {
            switch argument {
            case "--root": root = values.popFirst() ?? root
            case "--documents": documents = values.popFirst().map { URL(fileURLWithPath: $0) }
            case "--compile": compiled = values.popFirst().map { URL(fileURLWithPath: $0) }
            case "--sample": sample = true
            case "--production": production = true
            case "--walk": walk = values.popFirst().flatMap { Int($0) } ?? 0
            default: rest.append(argument)
            }
        }
        if sample { root = URL(fileURLWithPath: root).appendingPathComponent("sample").path }
    }
}

extension URL {
    static var documentsDirectoryFallback: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }
}

let options = ClientOptions(Array(CommandLine.arguments.dropFirst()))
if options.rest.contains("--help") {
    print(ClientOptions.usage)
    exit(0)
}

#if !os(macOS)
ProcessIsolatedBackend.install()
#endif

client_output_prepare()
ClientLabels.useSystemTimeZone()

do {
    if let app = options.compiled {
        try ClientScreens.compile(app)
        exit(0)
    }
    try FileManager.default.createDirectory(atPath: options.root + "/logs", withIntermediateDirectories: true)
    Logger.setSharedLogger(Logger(rootPath: options.root, basePath: options.root + "/logs"))
    Logger.shared.logToConsole = false
    Logger.shared.logToFile = true
    Log.record = { Logger.shared.log("Client", $0) }
    let app = try ClientApp(options)
    loom_host_attend { client_main_queue_drain() }
    client_main_queue_watch { loom_host_signal() }
    app.start()
    Desktop.pause = { seconds in
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.02)))
            client_main_queue_drain()
        }
    }
    let finished = try app.run()
    exit(finished ? 0 : 1)
} catch {
    Log.warn("\(error)")
    exit(1)
}

import CLoomHost
import ClientPlatform
import ClientSession
import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramCore

struct ClientOptions {
    static let usage = "usage: ClientApp [--root folder] [--documents folder] [--sample] [--production] [--walk chats] [--size WxH] [--scale n] [--theme Day|Night] [--verbose] [--shot out.png] [steps] [links] [-- links] | --compile app"

    private static let home = URL.documentsDirectoryFallback.appendingPathComponent("TelegramPortable").path

    var root = home
    var documents: URL?
    var compiled: URL?
    var sample = false
    var production = false
    var walk = 0
    var links: [String] = []
    var rest: [String] = []
    var opensSystemLinks: Bool { root == Self.home && walk == 0 && !rest.contains("--shot") }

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
            case "--":
                links += values
                values = []
            case "--help", "--verbose": rest.append(argument)
            case _ where argument.hasPrefix("--"): rest += [argument] + (values.popFirst().map { [$0] } ?? [])
            case _ where ClientRoute.isLink(argument): links.append(argument)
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

ClientServices.install()

client_output_prepare()
ClientLabels.useSystemTimeZone()

do {
    if let app = options.compiled {
        try ClientScreens.compile(app)
        exit(0)
    }
    try FileManager.default.createDirectory(atPath: options.root + "/logs", withIntermediateDirectories: true)
    if !options.rest.contains("--shot"), ClientInstance.hand(options.links, in: options.root) { exit(0) }
    Logger.setSharedLogger(Logger(rootPath: options.root, basePath: options.root + "/logs"))
    Logger.shared.logToConsole = false
    Logger.shared.logToFile = true
    Log.record = { Logger.shared.log("Client", $0) }
    let app = try ClientApp(options)
    loom_host_attend { client_main_queue_drain() }
    client_main_queue_watch { loom_host_signal() }
    app.start()
    let openLinks = { if options.opensSystemLinks { Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg") } }
    openLinks()
    ClientServices.onPaste(app.paste)
    ClientServices.arrived = {
        openLinks()
        app.followSystem()
        ClientServices.onPaste(app.paste)
    }
    ClientInstance.received = { links in
        links.forEach(app.visit)
        loom_host_activate()
    }
    Desktop.pause = { seconds in
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.02)))
            client_main_queue_drain()
        }
    }
    let finished = try app.run()
    ClientServices.prepareToQuit()
    ClientCallEngines.prepareToQuit()
    exit(finished ? 0 : 1)
} catch {
    Log.warn("\(error)")
    exit(1)
}

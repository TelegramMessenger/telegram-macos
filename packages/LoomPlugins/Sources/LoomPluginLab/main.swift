import AppKit
import CryptoKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomAssetServer
@_spi(LoomPluginTools) import LoomPlugins
import LoomStore
import LoomTelegram
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI

LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)

private enum PluginLabError: LocalizedError {
    case usage
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .usage: return """
            loom-plugin check <folder|archive>
            loom-plugin pack <folder> <file.loomplugin>
            loom-plugin compile-screen <file.loom> [--telegram]
            loom-plugin run <folder|archive> <entry> [--locale en|ru] [--mode populated|empty|loading|error]
            loom-plugin shot <folder|archive> <entry> <day|night> <file.png> [--locale en|ru] [--mode populated|empty|loading|error] [--deny grant] [--deny-all] [--width W] [--height H] [--tap id]
            loom-plugin panel-shot <folder|archive> <entry> <floating|docked> <day|night> <file.png> [--locale en|ru] [--mode populated|empty|loading|error]
            loom-plugin settings-shot <folder|archive> <day|night> <file.png>
            loom-plugin consent-shot <folder|archive> <day|night> <file.png>
            loom-plugin drag-bench <folder|archive> <entry>
            """
        case let .invalid(reason): return reason
        }
    }
}

private struct LabOptions {
    var mode: TelegramReadMockBackend.Mode = .populated
    var locale: Locale = Locale(identifier: "en")
    var denied: Set<String> = []
    var denyAll = false
    var width: CGFloat?
    var height: CGFloat?
    var taps: [String] = []

    static func parse(_ tokens: ArraySlice<String>) throws -> LabOptions {
        var result = LabOptions()
        var index = tokens.startIndex
        while index < tokens.endIndex {
            let token = tokens[index]
            switch token {
            case "--mode":
                let next = tokens.index(after: index)
                guard next < tokens.endIndex, let mode = TelegramReadMockBackend.Mode(rawValue: tokens[next]) else {
                    throw PluginLabError.invalid("Invalid --mode")
                }
                result.mode = mode
                index = tokens.index(after: next)
            case "--locale":
                let next = tokens.index(after: index)
                guard next < tokens.endIndex else { throw PluginLabError.invalid("Missing --locale value") }
                result.locale = Locale(identifier: tokens[next])
                index = tokens.index(after: next)
            case "--deny":
                let next = tokens.index(after: index)
                guard next < tokens.endIndex else { throw PluginLabError.invalid("Missing --deny value") }
                result.denied.insert(tokens[next])
                index = tokens.index(after: next)
            case "--deny-all":
                result.denyAll = true
                index = tokens.index(after: index)
            case "--width":
                let next = tokens.index(after: index)
                guard next < tokens.endIndex, let value = Double(tokens[next]), value > 0 else {
                    throw PluginLabError.invalid("Invalid --width")
                }
                result.width = CGFloat(value)
                index = tokens.index(after: next)
            case "--height":
                let next = tokens.index(after: index)
                guard next < tokens.endIndex, let value = Double(tokens[next]), value > 0 else {
                    throw PluginLabError.invalid("Invalid --height")
                }
                result.height = CGFloat(value)
                index = tokens.index(after: next)
            case "--tap":
                let next = tokens.index(after: index)
                guard next < tokens.endIndex else { throw PluginLabError.invalid("Missing --tap value") }
                result.taps.append(tokens[next])
                index = tokens.index(after: next)
            default:
                throw PluginLabError.invalid("Unknown option \(token)")
            }
        }
        return result
    }
}

private let fixturePeer = LoomPluginPeer(namespace: 2, id: 42)
private let fixtureMessage = LoomPluginMessage(peer: fixturePeer, namespace: 0, id: 7)

private final class LabBackend: TelegramReadBackend {
    private let mock: TelegramReadMockBackend
    private let pluginID: String

    init(mode: TelegramReadMockBackend.Mode, pluginID: String) {
        self.mock = TelegramReadMockBackend(mode: mode)
        self.pluginID = pluginID
    }

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void,
               complete: @escaping () -> Void) -> () -> Void {
        if pluginID == "org.example.phrasebook", source == .messagesGet, mock.mode == .populated {
            emit(TelegramReadRecords.message(id: .string(fixtureMessage.id), peerId: .string(fixturePeer.id),
                                             text: "Bonjour !", timestamp: 1_795_206_607, isIncoming: true))
            complete()
            return {}
        }
        if pluginID == "org.example.chat-stats", source == .chatsLastMessages, mock.mode == .populated {
            let messages = (1...24).map { number in
                TelegramReadRecords.message(id: .string("message:2:42:0:\(number)"), peerId: .string(fixturePeer.id),
                                            text: "Bonjour !", timestamp: 1_795_206_600 + number, isIncoming: number <= 15)
            }
            emit(.list(messages))
            return {}
        }
        return mock.start(source, arguments: arguments, emit: emit, complete: complete)
    }
}

private final class LabHostImages: LoomPluginHostImageProvider {
    private static let palette: [(CGFloat, CGFloat, CGFloat)] = [
        (0.20, 0.56, 0.96), (0.31, 0.72, 0.45), (0.93, 0.52, 0.22),
        (0.60, 0.38, 0.90), (0.88, 0.34, 0.44), (0.18, 0.68, 0.76)
    ]

    func loadHostImage(_ handle: LoomPluginImageHandle, maxPixelSize: Int, completion: @escaping (CGImage?) -> Void) -> LoomImageRequest? {
        let key = handle.key
        let side = min(128, max(32, maxPixelSize))
        var hash = 5381
        for byte in key.utf8 { hash = ((hash << 5) &+ hash) &+ Int(byte) }
        let color = Self.palette[Int(UInt(bitPattern: hash) % UInt(Self.palette.count))]
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            completion(nil)
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        ctx.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
        if key.hasPrefix("peer:") {
            ctx.fillEllipse(in: rect)
        } else {
            ctx.fill(rect)
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
        ctx.fillEllipse(in: rect.insetBy(dx: CGFloat(side) * 0.25, dy: CGFloat(side) * 0.25))
        completion(ctx.makeImage())
        return nil
    }
}

private func input(_ entry: LoomPluginManifest.Entry) -> LoomPluginContext {
    switch entry.point {
    case .messageMenu: return .messageMenu(fixtureMessage)
    case .message: return .message
    case .chatMenu: return .chatMenu(fixturePeer)
    case .chatHeader: return .chatHeader(fixturePeer)
    case .chatInputAccessory: return .chatInputAccessory(peer: fixturePeer, prefix: "")
    case .sidePanel: return .sidePanel(fixturePeer)
    case .floatingPanel: return .floatingPanel(fixturePeer)
    case .settings: return .settings
    case .tab: return .tab
    case .chatListBadge: return .chatListBadge(fixturePeer)
    case .link: return .link(route: entry.trigger ?? "", payload: "fixture")
    case .command: return .command(name: entry.trigger ?? "", arguments: "status", peer: fixturePeer)
    case .widget: return .widget(fixturePeer, size: entry.size ?? .medium)
    case .page: return .page(fixturePeer)
    case .modal: return .modal(fixturePeer)
    case .overlay: return .overlay(entry.overlayTarget ?? .window, peer: fixturePeer)
    case .newMessage: return .newMessage(fixtureMessage)
    case .messageEdit:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        let msgId = TelegramReadMessageID(fixtureMessage.id)
        let msg = Value.record(["id": .string(fixtureMessage.id), "peerId": .string(fixturePeer.id), "text": .string("Edited")])
        return .event(.messageEdit, TelegramEvent(kind: .edit, timestamp: 1_795_206_700, peerId: peerId, messageId: msgId, payload: TelegramEventRecords.edit(timestamp: 1_795_206_700, peerId: fixturePeer.id, messageId: fixtureMessage.id, message: msg, editedAt: 1_795_206_700)))
    case .messageDelete:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        return .event(.messageDelete, TelegramEvent(kind: .delete, timestamp: 1_795_206_700, peerId: peerId, payload: TelegramEventRecords.delete(timestamp: 1_795_206_700, peerId: fixturePeer.id, messageIds: [fixtureMessage.id])))
    case .reaction:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        let msgId = TelegramReadMessageID(fixtureMessage.id)
        return .event(.reaction, TelegramEvent(kind: .reaction, timestamp: 1_795_206_700, peerId: peerId, messageId: msgId, payload: TelegramEventRecords.reaction(timestamp: 1_795_206_700, peerId: fixturePeer.id, messageId: fixtureMessage.id, reactions: .list([]), added: .list([.string("👍")]))))
    case .readState:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        return .event(.readState, TelegramEvent(kind: .readState, timestamp: 1_795_206_700, peerId: peerId, payload: TelegramEventRecords.readState(timestamp: 1_795_206_700, peerId: fixturePeer.id, maxIncomingReadId: 7, maxOutgoingReadId: 7, unreadCount: 0)))
    case .typing:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        return .event(.typing, TelegramEvent(kind: .typing, timestamp: 1_795_206_700, peerId: peerId, payload: TelegramEventRecords.typing(timestamp: 1_795_206_700, peerId: fixturePeer.id, activities: [])))
    case .chatListChange:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        return .event(.chatListChange, TelegramEvent(kind: .chatListChange, timestamp: 1_795_206_700, peerId: peerId, payload: TelegramEventRecords.chatListChange(timestamp: 1_795_206_700, folder: "root", changeKind: "updated", peerIds: [fixturePeer.id])))
    case .call:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        return .event(.call, TelegramEvent(kind: .call, timestamp: 1_795_206_700, peerId: peerId, payload: TelegramEventRecords.call(timestamp: 1_795_206_700, peerId: fixturePeer.id, callId: "call:1", state: "missed", isIncoming: true, isVideo: false)))
    case .storyPosted:
        let peerId = TelegramReadPeerID(fixturePeer.id)
        return .event(.storyPosted, TelegramEvent(kind: .storyPosted, timestamp: 1_795_206_700, peerId: peerId, payload: TelegramEventRecords.storyPosted(timestamp: 1_795_206_700, peerId: fixturePeer.id, storyId: 1, story: .record(["id": .int(1)]))))
    case .timer: return .timer
    }
}

private func load(_ path: String) throws -> LoomPluginPackage {
    let url = URL(fileURLWithPath: path)
    if url.hasDirectoryPath { return try LoomPluginPackage(folder: url) }
    var isFolder: ObjCBool = false
    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
        return try LoomPluginPackage(folder: url)
    }
    return try LoomPluginPackage(archive: Data(contentsOf: url))
}

private func pack(_ folder: String, _ outputPath: String) throws {
    let output = URL(fileURLWithPath: outputPath).standardizedFileURL
    guard output.pathExtension == "loomplugin" else { throw PluginLabError.invalid("Archive must use .loomplugin") }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-pack-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let package = try LoomPluginPackage(folder: URL(fileURLWithPath: folder), development: true)
    var files = package.files
    files["integrity.sha256"] = Data((LoomPluginPackage.hash(files) + "\n").utf8)
    for (path, data) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    zip.currentDirectoryURL = root
    zip.arguments = ["-q", "-X", "archive.zip"] + files.keys.sorted()
    try zip.run()
    zip.waitUntilExit()
    guard zip.terminationStatus == 0 else { throw PluginLabError.invalid("ZIP creation failed") }
    let bytes = try Data(contentsOf: root.appendingPathComponent("archive.zip"))
    let parsed = try LoomPluginPackage(archive: bytes)
    try bytes.write(to: output, options: .atomic)
    print(parsed.manifest.id, parsed.digest)
}

private func installFixture(_ package: LoomPluginPackage, in registry: LoomPluginRegistry, options: LabOptions) throws {
    let grants = options.denyAll ? Set<String>() : package.manifest.requestedGrants.subtracting(options.denied)
    var fixture = package
    if !package.manifest.requiredGrants.isSubset(of: grants) {
        var files = package.files
        guard let data = files["plugin.json"], var manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PluginLabError.invalid("The fixture manifest is unavailable")
        }
        manifest["permissions"] = package.manifest.permissions.map {
            ["id": $0.id, "required": $0.required && grants.contains($0.id), "reason": $0.reason]
        }
        files["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest)
        files["signature.json"] = nil
        files["integrity.sha256"] = nil
        fixture = try LoomPluginPackage(files: files)
    }
    try registry.install(registry.prepare(fixture), consent: grants)
}

private func render(_ package: LoomPluginPackage, entryID: String, dark: Bool, output: String?, options: LabOptions) throws {
    guard let entry = package.manifest.extensions.first(where: { $0.id == entryID }) else {
        throw PluginLabError.invalid("Unknown entry " + entryID)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-run-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LoomStore(backend: LoomStoreMemoryBackend())
    let registry = try LoomPluginRegistry(root: root, store: { store })
    try installFixture(package, in: registry, options: options)
    let engine = LabBackend(mode: options.mode, pluginID: package.manifest.id)
    let hostImages = LabHostImages()
    let runtime = LoomPluginRuntime(registry: registry, backend: { engine }, isPeerVisible: { _ in true })
    runtime.hostImageProvider = hostImages
    runtime.confirmAction = { _, _, _, _, _, done in done(true) }
    runtime.requestPermission = { _, _, done in done(true) }
    runtime.openChatAction = { _, _ in true }
    runtime.openURLAction = { _, _, done in done(true) }
    runtime.copyTextAction = { _ in true }
    runtime.authorizeMuteScheduleAction = { _, _, _, _, done in done(true) }
    let context = input(entry)
    guard let item = runtime.contributions(context).first(where: { $0.entryID == entryID }) else {
        throw PluginLabError.invalid("Extension is disabled")
    }
    let palette: LoomTheme = dark ? .dark : .light
    let session = try runtime.open(item, context: context)
    if entry.point.background {
        var finished = false
        session.run { finished = true }
        while !finished { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03)) }
        print("completed", registry.journal(package.manifest.id).count, "journal entries")
        return
    }
    let renderView: () throws -> Void = {
        let defaultWidth: CGFloat
        let defaultHeight: CGFloat
        switch entry.point {
        case .widget:
            defaultWidth = 290
            defaultHeight = entry.size == .compact ? 156 : 320
        case .chatInputAccessory:
            defaultWidth = 390
            defaultHeight = 44
        default:
            defaultWidth = 390
            defaultHeight = 560
        }
        let frame = CGRect(x: 120, y: 100, width: options.width ?? defaultWidth, height: options.height ?? defaultHeight)
        let window = NSWindow(contentRect: frame, styleMask: output == nil ? [.titled, .closable, .resizable] : [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); session.cancel() }
        window.title = package.manifest.name
        if #available(macOS 10.14, *) {
            window.appearance = dark ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
        }
        guard let view = session.makeView(theme: palette, locale: options.locale, frame: CGRect(origin: .zero, size: frame.size)) else {
            throw PluginLabError.invalid("Unable to render extension")
        }
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        if let output {
            if package.manifest.id == "org.example.quick-notes" {
                view.publish("draft", .string("Check the launch checklist before Friday."))
                view.handle("save")
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            view.updateNow()
            for tapID in options.taps {
                if let element = view.elements(where: { $0.style.id == tapID }).first {
                    _ = view.automationTap(element)
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
                    view.updateNow()
                }
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
            view.updateNow()
            window.displayIfNeeded()
            try capture(view, output: output)
            print("\(view.runtime.liveElements) elements · \(registry.journal(package.manifest.id).count) accesses")
        } else {
            while window.isVisible { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
        }
    }
    if output != nil {
        try LoomView.withSoftwareSnapshot(renderView)
    } else {
        try renderView()
    }
}

private func capture(_ view: NSView, output: String) throws {
    view.layoutSubtreeIfNeeded()
    let destination = URL(fileURLWithPath: output)
    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw PluginLabError.invalid("Capture unavailable") }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { throw PluginLabError.invalid("PNG unavailable") }
    try png.write(to: destination, options: .atomic)
    print("\(output) \(rep.pixelsWide)×\(rep.pixelsHigh)")
}

private final class LabLayoutView: NSView {
    private(set) var layoutCount = 0

    override func layout() {
        layoutCount += 1
        super.layout()
    }
}

private enum LabScene {
    case panel(String, docked: Bool)
    case settings
    case consent
    case drag(String)

    var usesSignedFixture: Bool {
        switch self {
        case .settings, .consent: return true
        case .panel, .drag: return false
        }
    }
}

private func labStrings() -> [String: String] {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    let url = root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings")
    guard let data = try? Data(contentsOf: url),
          let strings = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String] else { return [:] }
    return strings
}

private func runScene(_ scene: LabScene, package: LoomPluginPackage?, dark: Bool, output: String?, options: LabOptions) throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-scene-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let store = LoomStore(backend: LoomStoreMemoryBackend())
    let registry = try LoomPluginRegistry(root: temporary, store: { store })
    let engine = LabBackend(mode: options.mode, pluginID: package?.manifest.id ?? "")
    let runtime = LoomPluginRuntime(registry: registry, backend: { engine }, isPeerVisible: { _ in true })
    let palette: LoomTheme = dark ? .dark : .light
    let parent = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 840, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
    parent.isReleasedWhenClosed = false
    if #available(macOS 10.14, *) { parent.appearance = NSAppearance(named: dark ? .darkAqua : .aqua) }
    let host = LabLayoutView(frame: NSRect(origin: .zero, size: parent.frame.size))
    parent.contentView = host
    parent.makeKeyAndOrderFront(nil)
    defer { parent.orderOut(nil) }
    let dock = NSView(frame: NSRect(x: 450, y: 0, width: 390, height: 560))
    host.addSubview(dock)
    let strings = labStrings()
    let trust: LoomPluginInstallTrust?
    let signedArchive: Data?
    let repository: LoomPluginRepository?
    if #available(macOS 10.15, *), scene.usesSignedFixture, let package {
        let key = Curve25519.Signing.PrivateKey()
        trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let archive = try LoomPluginArchive.export(files: package.files, sign: {
            LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: try key.signature(for: $0))
        })
        signedArchive = archive.archive
        repository = LoomPluginRepository(base: URL(string: "https://plugins.example.com")!,
            verify: LoomPluginPackage.ed25519(keys: [LoomPluginInstallTrust.publisherKeyID: key.publicKey])) { _, _, complete in
            complete(.success(archive.archive))
            return {}
        }
    } else {
        trust = nil
        signedArchive = nil
        repository = nil
    }
    switch scene {
    case .consent:
        break
    default:
        if let package {
            let installed = try signedArchive.map { try LoomPluginPackage(archive: $0, verifier: trust?.verifier) } ?? package
            try installFixture(installed, in: registry, options: options)
        }
    }
    let interface = LoomPluginInterface(runtime: runtime, parent: parent, placementFile: temporary.appendingPathComponent("panels.json"),
                                        theme: { palette }, compile: LoomPluginPackage.compileInProcess, trust: trust, repository: repository, localize: { strings[$0] ?? $0 }, dock: { view, _ in
        for old in dock.subviews { old.removeFromSuperview() }
        if let view { view.frame = dock.bounds; dock.addSubview(view) }
        return true
    })
    defer { interface.dismiss() }
    app.activate(ignoringOtherApps: true)

    func pump(_ seconds: TimeInterval) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
    func opening(_ id: String) throws -> (LoomPluginContribution, LoomPluginSession) {
        guard let entry = package?.manifest.extensions.first(where: { $0.id == id }),
              let item = runtime.contributions(input(entry)).first(where: { $0.entryID == id }) else {
            throw PluginLabError.invalid("Unknown entry " + id)
        }
        return (item, try runtime.open(item, context: input(entry)))
    }
    func panel(named name: String) -> NSWindow? {
        app.windows.first { $0 !== parent && $0.isVisible && $0.title == name }
    }

    let presentScene: () throws -> Void = {
        var target: NSView?
        switch scene {
        case let .panel(id, docked):
            let (item, session) = try opening(id)
            _ = try interface.panels.open(item, session: session, docked: docked)
            target = docked ? interface.panels.dockedView : panel(named: session.manifest.name)?.contentView
            if package?.manifest.id == "org.example.quick-notes", let document = target?.subviews.compactMap({ $0 as? LoomView }).first {
                document.publish("draft", .string("Check the launch checklist before Friday."))
                document.handle("save")
            }
        case .settings:
            interface.show()
            target = panel(named: strings["Plugins.Title"] ?? "Plugins.Title")?.contentView
        case .consent:
            guard let package, let repository else { throw PluginLabError.invalid("The fixture could not be signed") }
            let manifest = package.manifest
            let entry = LoomPluginRepository.Entry(id: manifest.id, name: manifest.name, author: manifest.author,
                                                   version: manifest.version, digest: package.digest)
            interface.download(entry, from: repository)
            let deadline = Date(timeIntervalSinceNow: 5)
            repeat {
                pump(0.03)
                target = app.windows.lazy.compactMap { $0.contentView as? LoomView }.first {
                    $0.runtime.value(of: "severity")?.asString?.isEmpty == false
                }
            } while target == nil && Date() < deadline
        case let .drag(id):
            let (item, session) = try opening(id)
            _ = try interface.panels.open(item, session: session)
            guard let floating = panel(named: session.manifest.name) else { throw PluginLabError.invalid("Floating panel is unavailable") }
            pump(1.2)
            let origin = floating.frame.origin
            let layouts = host.layoutCount
            let start = ProcessInfo.processInfo.systemUptime
            var late = 0
            let samples = 240
            for index in 0..<samples {
                let next = start + Double(index + 1) / 120
                floating.setFrameOrigin(NSPoint(x: origin.x + CGFloat(index % 80), y: origin.y))
                host.layoutSubtreeIfNeeded()
                let remaining = next - ProcessInfo.processInfo.systemUptime
                if remaining > 0 { pump(remaining) } else { late += 1 }
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            print("requested_hz=120 samples=\(samples) seconds=\(elapsed) late=\(late) parent_layouts=\(host.layoutCount - layouts)")
            return
        }
        pump(0.45)
        guard let target, let output else { throw PluginLabError.invalid("Scene did not present a view") }
        if #available(macOS 10.14, *) { target.window?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua) }
        try capture(target, output: output)
    }
    if output != nil {
        try LoomView.withSoftwareSnapshot(presentScene)
    } else {
        try presentScene()
    }
}

private func run(_ args: [String]) throws {
    guard let command = args.first else { throw PluginLabError.usage }
    switch command {
    case "check" where args.count == 2:
        let input = try load(args[1])
        print(input.manifest.id, input.manifest.version, input.digest)
        for (docID, summary) in input.budgetSummary.sorted(by: { $0.key < $1.key }) {
            print("  \(docID): \(summary)")
        }
    case "pack" where args.count == 3:
        try pack(args[1], args[2])
    case "compile-screen" where args.count == 2 || args.count == 3:
        let telegram = args.contains("--telegram")
        let url = URL(fileURLWithPath: args[1])
        let source = try String(contentsOf: url, encoding: .utf8)
        let doc = try LoomCompiler.compile(source, prelude: telegram ? LoomPrelude.telegram : nil,
                                            libraries: telegram ? LoomTelegramLibraries.registry() : nil, trust: .app)
        try doc.encoded().write(to: url.deletingPathExtension().appendingPathExtension("loomb"), options: .atomic)
    case "run" where args.count >= 3:
        let options = try LabOptions.parse(args.dropFirst(3))
        try render(load(args[1]), entryID: args[2], dark: false, output: nil, options: options)
    case "shot" where args.count >= 5 && ["day", "night"].contains(args[3]):
        let options = try LabOptions.parse(args.dropFirst(5))
        try render(load(args[1]), entryID: args[2], dark: args[3] == "night", output: args[4], options: options)
    case "panel-shot" where args.count >= 6 && ["floating", "docked"].contains(args[3]) && ["day", "night"].contains(args[4]):
        let options = try LabOptions.parse(args.dropFirst(6))
        try runScene(.panel(args[2], docked: args[3] == "docked"), package: load(args[1]), dark: args[4] == "night", output: args[5], options: options)
    case "settings-shot" where args.count == 4 && ["day", "night"].contains(args[2]):
        try runScene(.settings, package: load(args[1]), dark: args[2] == "night", output: args[3], options: LabOptions())
    case "consent-shot" where args.count == 4 && ["day", "night"].contains(args[2]):
        try runScene(.consent, package: load(args[1]), dark: args[2] == "night", output: args[3], options: LabOptions())
    case "drag-bench" where args.count == 3:
        try runScene(.drag(args[2]), package: load(args[1]), dark: false, output: nil, options: LabOptions())
    default:
        throw PluginLabError.usage
    }
}

do { try run(Array(CommandLine.arguments.dropFirst())) }
catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}

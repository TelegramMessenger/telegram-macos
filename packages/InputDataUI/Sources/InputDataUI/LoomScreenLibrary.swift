import Foundation
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore

public protocol LoomScreenLibrary: AnyObject {
    func bind(_ screen: inout LoomScreenConfiguration)
    func attach(_ screen: LoomScreenController)
    func finish(_ result: Value)
    func close()
}

public extension LoomScreenLibrary {
    func bind(_ screen: inout LoomScreenConfiguration) {}
    func attach(_ screen: LoomScreenController) {}
    func finish(_ result: Value) {}
    func close() {}
}

public protocol LoomBoundLibrary: LoomScreenLibrary {
    init?(_ arguments: LoomScreenArguments)
}

public extension LoomCall {
    func host<T: AnyObject>(_: T.Type = T.self) -> T? { ownerScreen?.host() ?? ownerScreen?.pageHost?.screen.host() }
}

private extension Mirror {
    var isMissing: Bool { displayStyle == .optional && children.isEmpty }
}

extension LoomScreenConfiguration {
    public static var layerSources: [String: LoomHostedLayerFactory] = [:]
    public static var missingLibrary: (String) -> Void = { assertionFailure($0) }
    public static var missingScreen: (String) -> Void = { _ in }

    public mutating func adopt(_ other: LoomScreenConfiguration) {
        let opened = self
        self = other
        (state, hosts) = (other.state.merging(opened.state) { $1 }, opened.hosts)
    }

    init?(_ header: LoomScreenHeader, _ document: Document, _ arguments: LoomScreenArguments) {
        var state = arguments.native.compactMapValues { ($0 as? LoomValueConvertible)?.loomValue }.merging(arguments.state) { $1 }
        for case let (name, .int(id)?) in document.state.lazy.filter({ $0.initial.asString != nil }).map({ ($0.name, state[$0.name]) }) { state[name] = .string(String(id)) }
        for name in header.requires where state[name] == nil && arguments.native[name].map({ !Mirror(reflecting: $0).isMissing }) == true { state[name] = true }
        guard header.isSatisfied(hasAccount: arguments.context != nil, state: state) else { return nil }
        self.init(environment: arguments.environment, title: arguments.native("title"), state: state, stickers: arguments.native("stickers") ?? [], libraries: arguments.native("libraries"),
                  media: arguments.native("media"), mediaMeasure: arguments.native("mediaMeasure"), layers: arguments.native("layers") ?? document.meta["layers"]?.asString.flatMap { Self.layerSources[$0] }, images: arguments.native("images"), hostTextRegistry: arguments.native("hostText"))
        let given = arguments.native.sorted { $0.key < $1.key }.compactMap { $0.key == "parent" ? nil : $0.value as? LoomScreenLibrary }
        var opening = LoomScreenArguments(environment: arguments.environment, account: arguments.account, state: state, native: arguments.native)
        opening.id = header.id
        for name in header.libraries.map({ LoomTelegramLibraries.binding($0) ?? $0 }) + [document.meta["host"]?.asString].compactMap({ $0 }) {
            guard let type = NSClassFromString(name) as? LoomBoundLibrary.Type else {
                Self.missingLibrary("\(header.id) is bound to \(name), which is not a LoomBoundLibrary")
                return nil
            }
            guard !given.contains(where: { Swift.type(of: $0) == type }) else { continue }
            guard let library = type.init(opening) else { return nil }
            hosts.append(library)
        }
        hosts += given
        if let context = arguments.context, document.meta["avatarFont"] != nil || arguments.native["avatarPeers"] != nil {
            let fonts = document.meta["avatarFont"]?.asList ?? [document.meta["avatarFont"] ?? .null]
            let avatars = LoomPeerAvatars.make(account: context.account, fallback: images ?? (context as? LoomUIContextProviding)?.loomImages) { size in
                (size.width >= 60 ? fonts.last : fonts.first)?.asDouble.map { .avatar(CGFloat($0)) } ?? .avatar(.text)
            }
            avatars.update(arguments.native("avatarPeers") ?? [])
            images = avatars
        }
        for host in hosts { host.bind(&self) }
    }
}

enum LoomScreenIndex {
    static let folder = Bundle.module.bundleURL.deletingLastPathComponent()
    private static let bundled = load(in: folder)

    static var added: [String: LoomScreenEntry] = [:]

    static func entry(_ id: String) -> LoomScreenEntry? {
        if let entry = added[id] { return entry }
        return bundledEntry(id)
    }
    static func bundledEntry(_ id: String) -> LoomScreenEntry? {
        guard let found = bundled[id], let bundle = Bundle(url: found.bundle) else { return nil }
        return LoomScreenEntry(source: .bundled(id: id, bundle: bundle), header: found.header)
    }

    static func load(in root: URL) -> [String: (bundle: URL, header: LoomScreenHeader)] {
        let bundles = LoomScreenCatalog.bundles(in: root), lock = NSLock()
        var parsed = [[LoomScreenHeader]](repeating: [], count: bundles.count), out: [String: (bundle: URL, header: LoomScreenHeader)] = [:]
        DispatchQueue.concurrentPerform(iterations: bundles.count) { index in
            let manifest = ["/Loom/", "/Contents/Resources/Loom/"].lazy.compactMap { FileManager.default.contents(atPath: bundles[index].path + $0 + LoomScreenHeader.manifestName) }.first
            guard let headers = manifest.flatMap({ try? LoomScreenHeader.headers(manifest: $0) }) else { return }
            lock.withLock { parsed[index] = headers }
        }
        for (bundle, headers) in zip(bundles, parsed) { for header in headers { out[header.id] = (bundle, header) } }
        return out
    }
}

import ChatModeTypes
import Foundation
import InputDataUI
import Localization
import LoomCore
import LoomUI
import LoomUpdates
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class AppScreenUpdates {
    public struct Source {
        public static let channel = "loom_macos"
        public let configuration: LoomUpdateStore.Configuration, channel: String, sources: URL

        public init?(_ stamp: AppStamp, folder: URL, channel: String = Source.channel, profile: String = "", bundles: URL? = Bundle.main.resourceURL) {
            guard let flavour = stamp.flavour, let abi = stamp.abi, let build = stamp.build, let key = stamp.publicKey,
                  let configuration = LoomUpdateStore.Configuration(flavour: flavour, appBuild: build, abi: abi, publicKey: key, directory: folder.appendingPathComponent("Telegram Loom Updates" + profile, isDirectory: true), bundles: bundles) else {
                return nil
            }
            (self.configuration, self.channel, sources) = (configuration, channel, folder.appendingPathComponent("Telegram Loom Sources" + profile, isDirectory: true))
        }
    }

    public typealias Context = () -> (any AccountContextProtocol)?

    public let store: LoomUpdateStore?
    public private(set) lazy var baseline = source.map { LoomBaselineSources(configuration: $0.configuration, directory: $0.sources, channel: channel, verify: verify) }
    public private(set) lazy var versions = AppScreenVersions(resolver: resolver, stamp: stamp, store: store, bundles: bundles) { [unowned self] in baseline }
    public private(set) lazy var prelude = AppUserPrelude(resolver: resolver, stamp: stamp, bundles: bundles) { [unowned self] in baseline }
    lazy var channel: any LoomUpdateChannel = AppUpdateChannel(username: source?.channel ?? "", context: context)
    let watch = AppUpdateWatch()
    let resolver: LoomScreenResolver, stamp: AppStamp, verify: LoomUpdateStore.Verify
    private let source: Source?, context: Context
    private var bundles: URL? { source?.configuration.bundles ?? Bundle.main.resourceURL }

    public init(resolver: LoomScreenResolver, stamp: AppStamp, source: Source?, verify: @escaping LoomUpdateStore.Verify, context: @escaping Context) {
        (self.resolver, self.stamp, self.source, self.verify, self.context) = (resolver, stamp, source, verify, context)
        store = source.map { LoomUpdateStore(configuration: $0.configuration, verify: verify) }
    }

    public func install(connect: (LoomUpdateStore) -> Void = { _ in }) {
        versions.install()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.versions.reconcile() }
        guard let store else { return }
        store.onProblem = { NSLog("%@", $0) }
        store.onChange = { [weak self] ids in
            DispatchQueue.main.async {
                LoomDownloadedScreens.didChange(ids)
                self?.versions.reconcile(ids)
                self?.prelude.revisionChanged()
            }
        }
        store.onStrings = { DispatchQueue.main.async { LoomDownloadedScreens.didChangeStrings() } }
        LoomDownloadedScreens.provider = { store.binary(id: $0) }
        LoomDownloadedScreens.report = { store.report(id: $0, problem: $1) }
        LoomDownloadedScreens.added = { store.isAdded(id: $0) }
        connect(store)
        store.activate()
        LoomUpdater.install(LoomUpdater(store: store, channel: channel))
    }

    public func accountReady() {
        if let source, LoomUpdater.shared != nil, let context = context() { watch.start(source.channel, context: context) }
        LoomUpdater.shared?.accountReady()
        versions.reconcile()
        prelude.accountReady()
    }

    public static func string(_ key: String) -> String? {
        guard let downloaded = LoomUpdater.shared?.store.string(key), _NSLocalizedString(key) == NativeLocalization(key) else { return nil }
        return downloaded
    }

    public static func localized(_ key: String) -> String { string(key) ?? _NSLocalizedString(key) }
}

private final class AppUpdateChannel: LoomUpdateChannel {
    private let username: String, context: AppScreenUpdates.Context

    init(username: String, context: @escaping AppScreenUpdates.Context) { (self.username, self.context) = (username, context) }

    private func request<Result>(_ completion: @escaping (Result?) -> Void, start: @escaping (any AccountContextProtocol, String) -> Disposable) -> () -> Void {
        let disposable = MetaDisposable()
        DispatchQueue.main.async { [username, context] in
            guard let context = context() else { return completion(nil) }
            disposable.set(start(context, username))
        }
        return { disposable.dispose() }
    }

    func documents(matching query: String, limit: Int, _ completion: @escaping ([LoomChannelDocument]?) -> Void) -> () -> Void {
        request(completion) { context, username in
            let engine = context.engine
            let documents = namedPeer(username, context: context) |> take(1)
                |> mapToSignal { peer -> Signal<[LoomChannelDocument]?, NoError> in
                    guard let peer, case .channel = peer else { return .single(nil) }
                    let location: SearchMessagesLocation = .peer(peerId: peer.id, fromId: nil, tags: .file, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                    return engine.messages.searchMessages(location: location, query: query, state: nil, limit: Int32(limit))
                        |> take(1)
                        |> map { Self.documents($0.0.messages.map(EngineMessage.init), channel: peer.id) }
                }
                |> timeout(60.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
            return documents.start(next: completion)
        }
    }

    func fetchArchive(message: Int32, _ completion: @escaping (URL?) -> Void) -> () -> Void {
        request(completion) { context, username in
            let signal = downloadAppUpdate(account: context.account, source: username, messageId: message)
                |> timeout(600.0, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.archiveLoad))
            return signal.start(next: { result in
                if case let .finished(path) = result { completion(URL(fileURLWithPath: path)) }
            }, error: { _ in completion(nil) })
        }
    }

    private static func documents(_ messages: [EngineMessage], channel: EnginePeer.Id) -> [LoomChannelDocument] {
        messages.compactMap { message in
            guard message.id.peerId == channel, let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile,
                  let name = file.fileName, let size = file.size, size > 0 else { return nil }
            return LoomChannelDocument(message: message.id.id, name: name, size: Int(clamping: size))
        }
    }
}

final class AppUpdateWatch {
    var settle: TimeInterval = 10

    private let polling = MetaDisposable(), posts = MetaDisposable()
    private var pending: DispatchWorkItem?, top: Int32?, primed = false

    func start(_ channel: String, context: any AccountContextProtocol) {
        primed = false
        let account = context.account, engine = context.engine
        posts.set((namedPeer(channel, context: context) |> take(1) |> mapToSignal { [polling] peer -> Signal<Int32?, NoError> in
            guard let peer, case .channel = peer else { return .complete() }
            polling.set(account.viewTracker.polledChannel(peerId: peer.id).start())
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TopMessage(id: peer.id)) |> map { $0?.id.id }
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] in self?.observed($0) }))
    }

    private func observed(_ id: Int32?) {
        defer { (top, primed) = (id, true) }
        guard primed, id != top else { return }
        posted()
    }

    private func posted() {
        pending?.cancel()
        let check = DispatchWorkItem { [weak self] in
            LoomUpdater.shared?.check { outcome in
                guard outcome == .busy else { return }
                DispatchQueue.main.async { self?.posted() }
            }
        }
        pending = check
        DispatchQueue.main.asyncAfter(deadline: .now() + settle, execute: check)
    }
}

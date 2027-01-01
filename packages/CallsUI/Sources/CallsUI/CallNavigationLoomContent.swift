import Foundation
import InputDataUI
import PlatformServices
import LoomApp
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramCallsCore
import TelegramUtils
import FoundationUtils

public final class CallNavigationLoomContent {
    private weak var navigation: LoomNavigationHost?
    private var session: Any?

    public struct Binding {
        let facts: Signal<LoomRecord, NoError>
        let audioLevel: Signal<Float, NoError>
        let canBeRemoved: Signal<Bool, NoError>
        let isFlat: Bool
        let open, mute, leave: () -> Void

        public init(facts: Signal<LoomRecord, NoError>, audioLevel: Signal<Float, NoError>, canBeRemoved: Signal<Bool, NoError>, isFlat: Bool, open: @escaping () -> Void, mute: @escaping () -> Void, leave: @escaping () -> Void) {
            (self.facts, self.audioLevel, self.canBeRemoved, self.isFlat, self.open, self.mute, self.leave) = (facts, audioLevel, canBeRemoved, isFlat, open, mute, leave)
        }
    }

    private let screen: LoomEmbeddedScreen
    private let sessionSubscriptions = MetaDisposable()
    private let audioLevelSubscription = MetaDisposable()
    private var binding: Binding?
    private var observationGeneration = 0
    private var facts: LoomRecord?
    private var contentSize: CGSize?
    private var hostHeight: CGFloat = 47
    private var cancelFrameObserver: (() -> Void)?
    private var skinObserver: NSObjectProtocol?

    private init?(_ navigation: LoomNavigationHost, environment: LoomUIEnvironment) {
        guard let screen = LoomEmbeddedScreen(.bundled(id: "calls.navigationbar", bundle: .module), environment: environment, account: nil, frame: .zero, prefetchImages: false, rendersInitially: false) else { return nil }
        self.screen = screen
        self.navigation = navigation
        screen.onEvent = { [weak self] event, _ in self?.perform(event) }
        screen.platformView.onWindowChange = { [weak self] change in
            if case let .attachment(window) = change { self?.windowChanged(attached: window != nil) }
        }
        screen.platformView.autoresizingMask = [.width]
        screen.platformView.layer?.masksToBounds = false
        cancelFrameObserver = Hosts.current.observeFrame(of: screen.platformView) { [weak self] in self?.viewFrameChanged() }
        skinObserver = NotificationCenter.default.addObserver(forName: LoomSkinHost.changed, object: nil, queue: nil) { [weak self] _ in
            if let facts = self?.facts { self?.apply(facts) }
        }
    }

    deinit {
        sessionSubscriptions.dispose()
        audioLevelSubscription.dispose()
        cancelFrameObserver?()
        if let skinObserver { NotificationCenter.default.removeObserver(skinObserver) }
    }

    public static func show(in navigation: LoomNavigationHost, environment: LoomUIEnvironment, session: Any, binding: Binding) {
        guard let content = navigation.headerOwners[.call] as? CallNavigationLoomContent ?? CallNavigationLoomContent(navigation, environment: environment) else { return }
        navigation.headerOwners[.call] = content
        content.session = session
        content.stopObserving()
        content.binding = binding
        content.observeState(binding)
    }

    public static func binding(for session: PCallSession) -> Binding {
        let account = session.account
        let engine = TelegramEngine(account: account)
        let peer = Signal<EnginePeer?, NoError>.single(session.peer.map(EnginePeer.init))
            |> then(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: session.peerId)) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue)
        let accountCount = session.sharedContext.activeAccounts |> map { $0.accounts.count } |> distinctUntilChanged
        let accountPeer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> filter { $0 != nil } |> take(1)
        let facts = combineLatest(queue: .mainQueue(), session.state, peer, accountPeer, accountCount) |> map {
            callBarFacts($0, title: $1?._asPeer().displayTitle, accountName: $2?._asPeer().compactDisplayTitle, accountUsername: $2?._asPeer().addressName, accountCount: $3)
        }
        return Binding(
            facts: facts, audioLevel: session.audioLevel, canBeRemoved: session.canBeRemoved, isFlat: session.sharedContext.isLite(.blur),
            open: { [weak session] in if let session { showCallWindow(session) } },
            mute: { [weak session] in session?.toggleMute() },
            leave: { [weak session] in session?.hangUpCurrentCall() }
        )
    }

    private func windowChanged(attached: Bool) {
        guard attached, let binding else { stopObserving(); return }
        if facts == nil { observeState(binding) } else { startEffects(binding) }
    }

    private func hide() {
        stopObserving()
        binding = nil
        session = nil
        navigation?.hideHeader(.call, animated: true)
    }

    private func observeState(_ binding: Binding) {
        let subscriptions = DisposableSet()
        sessionSubscriptions.set(subscriptions)
        let generation = observationGeneration
        var removed = false
        subscriptions.add((binding.canBeRemoved |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
            removed = true
            DispatchQueue.main.async { [weak self] in
                if let self, observationGeneration == generation { hide() }
            }
        }))
        subscriptions.add((binding.facts |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] facts in
            guard let self, !removed, observationGeneration == generation else { return }
            let firstState = self.facts == nil
            apply(facts)
            if firstState {
                if screen.platformView.window != nil, let binding = self.binding { startEffects(binding) }
                navigation?.showHeader(.call, view: screen.platformView, height: 47, realHeight: hostHeight)
            }
        }))
    }

    private func startEffects(_ binding: Binding) {
        guard facts != nil else { return }
        audioLevelSubscription.set((binding.audioLevel |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] in self?.screen.handle("audio", [.double(Double($0))]) }))
        screen.handle("callVisibility", [.bool(true)])
    }

    private func stopObserving() {
        observationGeneration += 1
        sessionSubscriptions.set(nil)
        audioLevelSubscription.set(nil)
        screen.handle("callVisibility", [.bool(false)])
        facts = nil
        screen.handle("audio", [.double(0)])
    }

    private func perform(_ event: String) {
        guard let binding, facts != nil, session != nil else { return }
        switch event {
        case "open": binding.open()
        case "mute": binding.mute()
        case "leave": binding.leave()
        default: break
        }
    }

    private func apply(_ facts: LoomRecord) {
        self.facts = facts
        let arguments: [Value] = [.record(facts), .bool(binding?.isFlat ?? false), .double(Date().timeIntervalSince1970)]
        screen.platformView.dispatch("skin", [LoomSkinHost.chat?.tokens ?? .record(LoomRecord())])
        if screen.platformView.bounds.width > 0 { screen.handle("call", arguments) } else { screen.platformView.dispatch("call", arguments) }
        updateHostHeight()
    }

    private func updateHostHeight() {
        guard let measured = screen.platformView.value(of: "hostHeight")?.asDouble, CGFloat(measured) != hostHeight else { return }
        hostHeight = CGFloat(measured)
        if let navigation, navigation.hasHeader(.call), navigation.headerOwners[.call] === self {
            navigation.showHeader(.call, view: screen.platformView, height: 47, realHeight: hostHeight)
        }
    }

    private func viewFrameChanged() {
        let size = screen.platformView.bounds.size
        guard contentSize != size else { return }
        contentSize = size
        screen.platformView.dispatch("resize", [.double(size.width), .double(size.height)])
    }
}

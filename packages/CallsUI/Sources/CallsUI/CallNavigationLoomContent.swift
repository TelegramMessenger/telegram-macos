import AppKit
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils

public final class CallNavigationLoomContent: NSObject, AppearanceViewProtocol {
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

    private init?(_ navigation: LoomNavigationHost, environment: LoomUIEnvironment) {
        let embeddedScreen = CallNavigationWindowObserver.makeScreen {
            LoomEmbeddedScreen(.bundled(id: "calls.navigationbar", bundle: .module), environment: environment, account: nil, frame: .zero, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false)
        }
        guard let screen = embeddedScreen else { return nil }
        self.screen = screen
        self.navigation = navigation
        super.init()
        screen.onEvent = { [weak self] event, _ in self?.perform(event) }
        CallNavigationWindowObserver.contents.setObject(self, forKey: screen.view)
        screen.view.autoresizingMask = [.width]
        screen.view.layer?.masksToBounds = false
        screen.view.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewFrameChanged(_:)), name: NSView.frameDidChangeNotification, object: screen.view)
        NotificationCenter.default.addObserver(self, selector: #selector(skinChanged), name: LoomSkinHost.changed, object: nil)
    }

    @objc private func skinChanged() {
        if let facts { apply(facts) }
    }

    deinit {
        sessionSubscriptions.dispose()
        audioLevelSubscription.dispose()
        NotificationCenter.default.removeObserver(self)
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
        let peer = Signal<Peer?, NoError>.single(session.peer)
            |> then(account.postbox.loadedPeerWithId(session.peerId) |> map(Optional.init) |> deliverOnMainQueue)
        let accountCount = session.sharedContext.activeAccounts |> map { $0.accounts.count } |> distinctUntilChanged
        let accountPeer = account.postbox.loadedPeerWithId(account.peerId) |> map(Optional.init)
        let facts = combineLatest(queue: .mainQueue(), session.state, peer, accountPeer, accountCount) |> map { callFacts($0, peer: $1, account: $2, accountCount: $3) }
        return Binding(
            facts: facts, audioLevel: session.audioLevel, canBeRemoved: session.canBeRemoved, isFlat: session.sharedContext.isLite(.blur),
            open: { [weak session] in if let session { showCallWindow(session) } },
            mute: { [weak session] in session?.toggleMute() },
            leave: { [weak session] in session?.hangUpCurrentCall() }
        )
    }

    static func callFacts(_ state: CallState, peer: Peer?, account: Peer?, accountCount: Int) -> LoomRecord {
        var facts: LoomRecord = [
            "chatTitle": peer.map { .string($0.displayTitle) } ?? .null,
            "accountCount": .int(accountCount),
            "accountUsername": account?.addressName.map(Value.string) ?? .null,
            "accountName": account.map { .string($0.compactDisplayTitle) } ?? .null,
            "muted": .bool(state.isMuted),
        ]
        switch state.state {
        case .waiting: facts["phase"] = "waiting"
        case .ringing: facts["phase"] = "ringing"
        case let .requesting(reached): (facts["phase"], facts["reached"]) = ("requesting", .bool(reached))
        case .connecting: facts["phase"] = "connecting"
        case let .active(start, _, _): (facts["phase"], facts["start"]) = ("active", .double(start + kCFAbsoluteTimeIntervalSince1970))
        case .reconnecting: facts["phase"] = "reconnecting"
        case .terminating: facts["phase"] = "terminating"
        case let .terminated(_, reason, _):
            facts["phase"] = "terminated"
            facts["canRecall"] = .bool(reason?.recall == true)
            if case .ended(.busy)? = reason { facts["reason"] = "busy" }
            if case .error? = reason { facts["reason"] = "error" }
        }
        return facts
    }

    fileprivate func windowChanged(_ window: NSWindow?) {
        guard window != nil, let binding else { stopObserving(); return }
        if facts == nil { observeState(binding) } else { startEffects(binding) }
    }

    private func hide() {
        stopObserving()
        binding = nil
        session = nil
        navigation?.hideHeader(.call)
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
                if screen.view.window != nil, let binding = self.binding { startEffects(binding) }
                navigation?.showHeader(.call, view: screen.view, height: 47, realHeight: hostHeight)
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
        screen.view.runtime.handle("skin", [LoomSkinHost.chat?.tokens ?? .record(LoomRecord())])
        screen.performPresentationUpdate(appearance: appAppearance) { _ in
            if screen.view.bounds.width > 0 { screen.handle("call", arguments) } else { screen.view.runtime.handle("call", arguments) }
        }
        updateHostHeight()
    }

    private func updateHostHeight() {
        guard let measured = screen.view.runtime.value(of: "hostHeight")?.asDouble, CGFloat(measured) != hostHeight else { return }
        hostHeight = CGFloat(measured)
        if let navigation, navigation.hasHeader(.call), navigation.headerOwners[.call] === self {
            navigation.showHeader(.call, view: screen.view, height: 47, realHeight: hostHeight)
        }
    }

    @objc private func viewFrameChanged(_: Notification) {
        let size = screen.view.bounds.size
        guard contentSize != size else { return }
        contentSize = size
        screen.view.runtime.handle("resize", [.double(size.width), .double(size.height)])
    }

    public func updateLocalizationAndTheme(theme _: PresentationTheme) { skinChanged() }
}

private final class CallNavigationWindowObserver: LoomViewPlugin {
    static let contents = NSMapTable<LoomView, CallNavigationLoomContent>.weakToWeakObjects()

    private static var constructingContent = false

    private static let register: Void = LoomPlugins.register { view, _ in
        guard constructingContent || contents.object(forKey: view) != nil else { return nil }
        constructingContent = false
        return CallNavigationWindowObserver()
    }

    static func makeScreen(_ create: () -> LoomEmbeddedScreen?) -> LoomEmbeddedScreen? {
        _ = register
        constructingContent = true
        defer { constructingContent = false }
        return create()
    }

    func didRender(_ view: LoomView) {}
    func transform(for element: Element) -> CATransform3D? { nil }
    func mouseDown(_ view: LoomView, at point: CGPoint, event: NSEvent) -> Bool { false }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func detach(_ view: LoomView) {}
    func windowChanged(_ view: LoomView) { Self.contents.object(forKey: view)?.windowChanged(view.window) }
    var blocksScrollFastPath: Bool { false }
}

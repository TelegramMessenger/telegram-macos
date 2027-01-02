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

    private struct Binding {
        let facts: Signal<LoomRecord, NoError>
        let audioLevel: Signal<Float, NoError>
        let canBeRemoved: Signal<Bool, NoError>
        let isFlat: Bool
        let open, mute, leave: () -> Void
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

    private static func show(in navigation: LoomNavigationHost, environment: LoomUIEnvironment, binding: Binding) {
        guard let content = navigation.headerOwners[.call] as? CallNavigationLoomContent ?? CallNavigationLoomContent(navigation, environment: environment) else { return }
        navigation.headerOwners[.call] = content
        content.stopObserving()
        content.binding = binding
        content.observeState(binding)
    }

    public static func show(in navigation: LoomNavigationHost, environment: LoomUIEnvironment, call session: PCallSession) {
        let account = session.account
        let engine = TelegramEngine(account: account)
        let peer = Signal<EnginePeer?, NoError>.single(session.peer.map(EnginePeer.init))
            |> then(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: session.peerId)) |> filter { $0 != nil } |> take(1) |> deliverOnMainQueue)
        let accountCount = session.sharedContext.activeAccounts |> map { $0.accounts.count } |> distinctUntilChanged
        let accountPeer = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId)) |> filter { $0 != nil } |> take(1)
        let facts = combineLatest(queue: .mainQueue(), session.state, peer, accountPeer, accountCount) |> map {
            callBarFacts($0, title: $1?._asPeer().displayTitle, accountName: $2?._asPeer().compactDisplayTitle, accountUsername: $2?._asPeer().addressName, accountCount: $3)
        }
        show(in: navigation, environment: environment, binding: Binding(
            facts: facts, audioLevel: session.audioLevel, canBeRemoved: session.canBeRemoved, isFlat: session.sharedContext.isLite(.blur),
            open: { showCallWindow(session) },
            mute: session.toggleMute,
            leave: { _ = session.hangUpCurrentCall() }
        ))
    }

    public static func show(in navigation: LoomNavigationHost, environment: LoomUIEnvironment, call group: GroupCallContext) {
        show(in: navigation, environment: environment, binding: Binding(
            facts: group.call.barFacts, audioLevel: group.call.barLevel(isVisible: group.window.unoccluded),
            canBeRemoved: group.call.canBeRemoved, isFlat: group.call.sharedContext.isLite(.blur),
            open: { group.present() },
            mute: group.call.toggleIsMuted,
            leave: group.leave
        ))
    }

    private func windowChanged(attached: Bool) {
        guard attached, let binding else { stopObserving(); return }
        if facts == nil { observeState(binding) } else { startEffects(binding) }
    }

    private func hide() {
        stopObserving()
        binding = nil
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
        guard let binding, facts != nil else { return }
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

func callBarFacts(_ state: CallState, title: String?, accountName: String?, accountUsername: String?, accountCount: Int) -> LoomRecord {
    var facts: LoomRecord = [
        "chatTitle": title.map(Value.string) ?? .null,
        "accountCount": .int(accountCount),
        "accountUsername": accountUsername.map(Value.string) ?? .null,
        "accountName": accountName.map(Value.string) ?? .null,
        "muted": .bool(state.isMuted),
    ]
    switch state.state {
    case .waiting: facts["phase"] = "waiting"
    case .ringing: facts["phase"] = "ringing"
    case let .requesting(reached): (facts["phase"], facts["reached"]) = ("requesting", .bool(reached))
    case .connecting: facts["phase"] = "connecting"
    case let .active(start, _, _): (facts["phase"], facts["start"]) = ("active", .double(start + Date.timeIntervalBetween1970AndReferenceDate))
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

private extension GroupCallSession {
    var barFacts: Signal<LoomRecord, NoError> {
        let summary = summaryState |> filter { $0 != nil } |> map { $0! }
        return combineLatest(queue: .mainQueue(), state, isMuted, summary, members) |> map { [peer] state, isMuted, summary, members -> LoomRecord in
            let top: [Value] = summary.topParticipants.compactMap(\.peer).map { peer in
                .record(["name": .string(peer._asPeer().compactDisplayTitle), "speaking": .bool(members?.speakingParticipants.contains(peer.id) ?? false)])
            }
            return [
                "group": true,
                "callTitle": state.title.map(Value.string) ?? .null,
                "chatTitle": peer.map { .string($0.displayTitle) } ?? .null,
                "connected": .bool(state.networkState == .connected),
                "schedule": state.scheduleTimestamp.map { .int(Int($0)) } ?? .null,
                "top": .list(top),
                "count": .int(summary.participantCount),
                "isStream": .bool(state.isStream),
                "muted": .bool(isMuted),
                "canUnmute": .bool(state.muteState?.canUnmute ?? true),
            ]
        }
    }

    func barLevel(isVisible: Signal<Bool, NoError>) -> Signal<Float, NoError> {
        combineLatest(isVisible, .single([]) |> then(audioLevels))
            |> map { isVisible, audioLevels -> Float in
                guard isVisible, !audioLevels.isEmpty else { return 0 }
                let level = audioLevels.reduce(0) { $0 + $1.2 } / Float(audioLevels.count)
                return (level * 50).rounded() / 50
            }
            |> distinctUntilChanged
    }
}

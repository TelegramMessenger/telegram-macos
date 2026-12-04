import AppKit
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import InAppSettings

public final class CallNavigationLoomView: NavigationHeaderView {
    public struct State: Equatable {
        public let title: String
        public let status: CallControllerStatusValue
        public let isMuted: Bool
        public let isSpeaking: Bool
        public let isConnected: Bool
        public let canUnmute: Bool
        public let enabled: Bool

        public init(title: String, status: CallControllerStatusValue, isMuted: Bool, isSpeaking: Bool, isConnected: Bool, canUnmute: Bool, enabled: Bool = true) {
            self.title = title
            self.status = status
            self.isMuted = isMuted
            self.isSpeaking = isSpeaking
            self.isConnected = isConnected
            self.canUnmute = canUnmute
            self.enabled = enabled
        }
    }

    public struct Binding {
        let state: Signal<State, NoError>
        let audioLevel: Signal<Float, NoError>
        let canBeRemoved: Signal<Bool, NoError>
        let isFlat: Bool
        let endLabel: () -> String
        let open: () -> Void
        let mute: () -> Void
        let leave: () -> Void

        public init(state: Signal<State, NoError>, audioLevel: Signal<Float, NoError>, canBeRemoved: Signal<Bool, NoError>, isFlat: Bool, endLabel: @escaping () -> String, open: @escaping () -> Void, mute: @escaping () -> Void, leave: @escaping () -> Void) {
            self.state = state
            self.audioLevel = audioLevel
            self.canBeRemoved = canBeRemoved
            self.isFlat = isFlat
            self.endLabel = endLabel
            self.open = open
            self.mute = mute
            self.leave = leave
        }
    }

    private let screen: LoomEmbeddedScreen
    private let images: CallNavigationImages
    private let waves = CallStatusBarBackgroundView()
    private let hostText: LoomHostText
    private let sessionSubscriptions = MetaDisposable()
    private let audioLevelSubscription = MetaDisposable()
    private var binding: Binding?
    private var observationGeneration = 0
    private var state: State?
    private var timer: Foundation.Timer?
    private var statusText = ""
    private var contentWidth: CGFloat?

    public init?(_ header: NavigationHeader, environment: LoomUIEnvironment) {
        let images = CallNavigationImages()
        let hostText = LoomHostText(limit: 2, keepsTextForRegistration: true)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "calls.navigationbar", bundle: .module), environment: environment, account: nil, frame: .zero, images: images, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false, hostTextRegistry: hostText) else {
            return nil
        }
        self.screen = screen
        self.images = images
        self.hostText = hostText
        super.init(header)
        waves.isEventLess = true
        backgroundColor = .clear
        addSubview(waves)
        addSubview(screen.view)
        screen.onEvent = { [weak self] event, _ in self?.perform(event) }
    }

    public required init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        sessionSubscriptions.dispose()
        audioLevelSubscription.dispose()
        timer?.invalidate()
    }

    public func update(with contextObject: Any, binding: Binding) {
        super.update(with: contextObject)
        stopObserving()
        self.binding = binding
        observeState(binding)
    }

    public static func binding(for session: PCallSession) -> Binding {
        let account = session.account
        let peer = Signal<Peer?, NoError>.single(session.peer)
            |> then(account.postbox.loadedPeerWithId(session.peerId) |> map(Optional.init) |> deliverOnMainQueue)
        let accountPeer: Signal<Peer?, NoError> = session.sharedContext.activeAccounts |> mapToSignal { accounts in
            if accounts.accounts.count == 1 { return .single(nil) }
            return account.postbox.loadedPeerWithId(account.peerId) |> map(Optional.init)
        }
        let state = combineLatest(queue: .mainQueue(), session.state, peer, accountPeer) |> map { state, peer, accountPeer in
            let connected: Bool
            let enabled: Bool
            switch state.state {
            case .active:
                connected = true
                enabled = true
            case let .terminated(_, reason, _):
                connected = false
                enabled = reason?.recall == true
            default:
                connected = false
                enabled = true
            }
            return State(title: peer?.displayTitle ?? "", status: state.state.statusText(accountPeer, state.videoState), isMuted: state.isMuted, isSpeaking: connected && !state.isMuted, isConnected: connected, canUnmute: true, enabled: enabled)
        }
        return Binding(state: state, audioLevel: session.audioLevel, canBeRemoved: session.canBeRemoved, isFlat: session.sharedContext.isLite(.blur), endLabel: { L.voiceOver.commonEndCall }, open: { [weak session] in
            if let session { showCallWindow(session) }
        }, mute: { [weak session] in session?.toggleMute() }, leave: { [weak session] in session?.hangUpCurrentCall() })
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, let binding {
            if state == nil {
                observeState(binding)
            } else {
                startEffects(binding)
            }
        } else {
            stopObserving()
        }
    }

    public override func destroy() {
        stopObserving()
        binding = nil
        super.destroy()
    }

    private func observeState(_ binding: Binding) {
        waves.isFlat = binding.isFlat
        let subscriptions = DisposableSet()
        sessionSubscriptions.set(subscriptions)
        let generation = observationGeneration
        var removed = false
        subscriptions.add((binding.canBeRemoved |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
            removed = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.observationGeneration == generation else { return }
                self.hide(true)
            }
        }))
        subscriptions.add((binding.state |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self, !removed, self.observationGeneration == generation else { return }
            let firstState = self.state == nil
            self.apply(state)
            if firstState {
                if self.window != nil, let binding = self.binding { self.startEffects(binding) }
                self.ready.set(.single(true))
            }
        }))
    }

    private func startEffects(_ binding: Binding) {
        guard state != nil else { return }
        audioLevelSubscription.set((binding.audioLevel |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] level in self?.waves.audioLevel = level }))
        updateStatus()
        updateTimer()
    }

    private func stopObserving() {
        observationGeneration += 1
        sessionSubscriptions.set(nil)
        audioLevelSubscription.set(nil)
        timer?.invalidate()
        timer = nil
        state = nil
        waves.audioLevel = 0
    }

    private func perform(_ event: String) {
        guard let binding, let state, header?.contextObject != nil else { return }
        switch event {
        case "open": binding.open()
        case "mute" where state.enabled: binding.mute()
        case "leave" where state.enabled: binding.leave()
        default: break
        }
    }

    private func apply(_ state: State) {
        if self.state?.status != state.status {
            timer?.invalidate()
            timer = nil
        }
        self.state = state
        waves.speaking = (state.isSpeaking, state.isConnected, state.canUnmute)
        statusText = callNavigationStatusText(state.status)
        updateChrome(state)
        updateTimer()
    }

    private func updateTimer() {
        guard window != nil, state?.status.hasTimer == true else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Foundation.Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.updateStatus() }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func updateStatus() {
        guard let state else { return }
        let text = callNavigationStatusText(state.status)
        guard text != statusText else { return }
        statusText = text
        let label = statusLabel(palette: screen.view.theme)
        screen.handle("status", [.string(text), .double(label.size.width), .double(label.size.height), label.spans])
    }

    private func statusLabel(palette: LoomTheme) -> (size: CGSize, spans: Value) {
        label(statusText, font: .normal(13), alignment: .natural, registration: "status", palette: palette)
    }

    private func label(_ text: String, font: NSFont, alignment: TextSystem.AttributedTextAlignment, lineLimit: Int? = nil, registration: String, palette: LoomTheme) -> (size: CGSize, spans: Value) {
        let attributed = NSAttributedString.initialize(string: text, color: .white, font: font)
        guard let layout = TextSystem.shapeAttributedText(attributed, maxWidth: .greatestFiniteMagnitude, alignment: alignment, lineLimit: lineLimit) else {
            hostText.unregister(registration)
            return (.zero, .list(text.isEmpty ? [] : [.record(["text": .string(text)])]))
        }
        let generation = hostText.register(registration, layout.withPaletteIdentity(palette.identity))
        let span: Value = .record(["text": .string(text), "host": .string(registration), "gen": .int(Int(generation))])
        return (layout.size, .list([span]))
    }

    private func updateChrome(_ state: State) {
        let mic = state.isMuted ? theme.icons.callInlineMuted : theme.icons.callInlineUnmuted
        let end = theme.icons.callInlineDecline
        images.muted = theme.icons.callInlineMuted
        images.unmuted = theme.icons.callInlineUnmuted
        images.end = end
        screen.performPresentationUpdate(appearance: appAppearance) { palette in
            let title = label(state.title, font: .medium(.text), alignment: .center, lineLimit: 1, registration: "title", palette: palette)
            let status = statusLabel(palette: palette)
            let chrome: Value = .record([
                "title": .string(state.title), "status": .string(statusText),
                "titleWidth": .double(title.size.width), "titleSpans": title.spans,
                "statusWidth": .double(status.size.width), "statusHeight": .double(status.size.height), "statusSpans": status.spans,
                "enabled": .bool(state.enabled), "muted": .bool(state.isMuted),
                "micImage": .string(state.isMuted ? "callbar:muted" : "callbar:unmuted"),
                "micWidth": .double(mic.backingSize.width), "micHeight": .double(mic.backingSize.height),
                "endImage": .string("callbar:end"), "endWidth": .double(end.backingSize.width + 10),
                "endHeight": .double(end.backingSize.height + 10), "endLabel": .string(binding?.endLabel() ?? ""),
            ])
            if bounds.width > 0 {
                screen.handle("chrome", [chrome])
            } else {
                screen.view.runtime.handle("chrome", [chrome])
            }
        }
    }

    public override func layout() {
        super.layout()
        let width = max(0, bounds.width - 24)
        waves.frame = NSRect(x: 12, y: 12, width: width, height: max(0, bounds.height - 10))
        screen.view.performPresentationUpdate {
            screen.view.frame = bounds
            if contentWidth != width {
                contentWidth = width
                screen.handle("resize", [.double(width)])
            }
        }
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if let state { updateChrome(state) }
    }
}

private final class CallNavigationImages: LoomImageSource {
    var muted: CGImage?
    var unmuted: CGImage?
    var end: CGImage?

    func handles(_ name: String) -> Bool { name.hasPrefix("callbar:") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        switch name {
        case "callbar:muted": update(muted, false)
        case "callbar:unmuted": update(unmuted, false)
        case "callbar:end": update(end, false)
        default: update(nil, false)
        }
        return nil
    }
}

import FoundationUtils
import InAppSettings
import Foundation; import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramMedia

public struct InlineAudioPlayer {
    public let controller: APController, context: any AccountContextProtocol
    let attachVisible: ((APController) -> Void)?
    public init(controller: APController, context: any AccountContextProtocol, attachVisible: ((APController) -> Void)? = nil) {
        (self.controller, self.context, self.attachVisible) = (controller, context, attachVisible)
    }
    public func show(in navigation: LoomNavigationHost) {
        if let library = navigation.headerOwners[.audio] as? AudioPlayerLoomLibrary { return library.play(self) }
        navigation.headerOwners[.audio] = AudioPlayerLoomLibrary(self, navigation)
    }
}

func audioPlayerLibraries(_ player: @escaping () -> APController?) -> LoomLibraries {
    let libraries = LoomLibraries([LoomTelegramLibraries.library("audioPlayer")]), bind = libraries.bind
    bind.audioPlayer.play { _ in _ = player()?.playOrPause() }
    bind.audioPlayer.previous { _ in player()?.prev() }
    bind.audioPlayer.next { _ in player()?.next() }
    bind.audioPlayer.close { _ in player()?.complete() }
    bind.audioPlayer.seek { progress, _ in player()?.set(trackProgress: Float(progress)) }
    bind.audioPlayer.cycleRepeat { oneFirst, _ in player()?.nextRepeatState(oneFirst: oneFirst) }
    bind.audioPlayer.setOrder { order, _ in APController.State.OrderState(rawValue: order).map { player()?.setOrder($0) } }
    bind.audioPlayer.setRate { rate, _ in player().map { setPlayingRate(rate, for: $0) } }
    bind.audioPlayer.boost { rate, _ in player().map { $0.baseRate = rate ?? effectivePlayingRate(for: $0) } }
    bind.audioPlayer.setVolume { volume, _ in
        FastSettings.setVolumeRate(Float(volume))
        player()?.volume = FastSettings.volumeRate
    }
    return libraries
}

private struct AudioHostFacts: LoomEncodableRecord { let width, scale: Double, x, y: Double?, active: Bool }

final class AudioPlayerLoomLibrary {
    private var player: InlineAudioPlayer, screen: LoomEmbeddedScreen?, observer: AudioPlaybackObserver?
    private weak var navigation: LoomNavigationHost?
    private weak var heldWindow: PlatformWindow?
    private var publishFacts, publishHost: LoomEmit?
    private var popovers: [String: LoomPopoverHandle] = [:]
    private let readiness = MetaDisposable()
    private var resignKey: NSObjectProtocol?

    init(_ player: InlineAudioPlayer, _ navigation: LoomNavigationHost) {
        (self.player, self.navigation) = (player, navigation)
        guard let environment = (player.context as? LoomUIContextProviding)?.loomUI else { return }
        let libraries = audioPlayerLibraries { [weak self] in self?.player.controller }
        bind(libraries.bind)
        screen = LoomEmbeddedScreen(.bundled(id: "audio.playerbar", bundle: .module), environment: environment, account: player.context, frame: .zero, libraries: libraries, prefetchImages: false, rendersInitially: false)
        guard let view = screen?.view else { return }
        view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) { view.clipsToBounds = false }
        view.keepsLayoutOnResize = true
        view.autoresizingMask = [.width]
        view.tracksPointerDuringDrag = true
        view.onHostPointerMove = { [weak self] _ in self?.sampleHost() }
        view.onFrameSizeChange = { [weak self, weak view] _, size in
            view?.pointerTrackingRects = [NSMakeRect(-6, -6, size.width + 12, 78)]
            self?.sampleHost()
        }
        view.onWindowWillChange = { [weak self] _ in self?.hold(nil) }
        resignKey = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidResignKey), object: nil, queue: .main) { [weak self] _ in self?.sampleHost() }
        view.onWindowChange = { [weak self] in if case .attachment = $0 { self?.windowChanged() } else { self?.sampleHost() } }
        play(player)
    }

    deinit {
        readiness.dispose()
        resignKey.map(NotificationCenter.default.removeObserver)
        heldWindow?.isMovable = true
    }

    func play(_ next: InlineAudioPlayer) {
        let controller = next.controller, replaced = observer?.player !== controller
        (player, observer) = (next, nil)
        guard let screen else { return }
        if replaced { screen.handle("playerChanged") }
        controller.baseRate = effectivePlayingRate(for: controller)
        observer = AudioPlaybackObserver(controller, peerId: next.context.peerId, update: { [weak self] in self?.publishFacts?($0) }, completed: { [weak self] animated in
            guard let self, AudioPlayerUIHooks.shared.getAudioPlayer(self.player.context) === self.player.controller else { return }
            self.observer = nil
            self.screen?.handle("completed", [.bool(animated)])
        })
        next.attachVisible?(controller)
        readiness.set((controller.ready.get() |> filter { $0 } |> take(1)).start(next: { [weak self] _ in self?.screen?.handle("ready") }))
    }

    private func bind(_ bind: LoomBind) {
        bind.audioPlayer.playback { [weak self] emit in
            self?.publishFacts = emit
            self?.observer?.publish(animated: false)
            return {}
        }
        bind.audioPlayer.host { [weak self] emit in
            self?.publishHost = emit
            return {}
        }
        bind.audioPlayer.end { [weak self] animated, _ in AudioPlayerUIHooks.shared.endInlinePlayer(self?.player.context, animated) }
        bind.audioPlayer.openMessage { [weak self] _ in
            guard let player = self?.player, case let .song(message)? = player.controller.currentSong?.entry, player.context.peerId == player.controller.context.peerId else { return }
            player.context.openChat(.peer(message.id.peerId), focus: .init(messageId: message.id), reuse: .focus(.center(id: 0, innerId: nil, animated: true, focus: .init(focus: false), inset: 0)))
        }
        bind.audioPlayer.present { [weak self] id, anchor, state, _ in self?.present(id, anchor, state) }
        bind.audioPlayer.dismiss { [weak self] anchor, animated, _ in self?.popovers[anchor]?.close(animated: animated) }
        bind.audioPlayer.sync { [weak self] anchor, value, _ in _ = (self?.popovers[anchor]?.controller as? LoomScreenController)?.handle("sync", [.double(value)]) }
        bind.audioPlayer.setHeight { [weak self] height, realHeight, _ in self?.screen.map { self?.navigation?.showHeader(.audio, view: $0.view, height: height, realHeight: realHeight) } }
        bind.audioPlayer.holdWindow { [weak self] held, _ in self?.hold(held ? self?.screen?.view.hostWindow : nil) }
    }

    private func present(_ id: String, _ anchor: String?, _ state: LoomRecord) {
        guard let view = screen?.view, let window = view.hostWindow else { return }
        let controller = player.controller, native = ["player": controller]
        guard let anchor else {
            LoomScreens.present(id, context: controller.context, state: state.dictionary, native: native, window: window)
            return
        }
        guard popovers[anchor]?.isActive != true, let panel = LoomScreens.controller(id, context: controller.context, state: state.dictionary, native: native) as? LoomScreenController else { return }
        panel.loadViewIfNeeded(.zero)
        guard case let .record(place)? = panel.loomView?.runtime.value(of: "placement") else { return }
        panel.afterDisappear = { [weak self] in
            if self?.popovers[anchor]?.isActive != true { self?.screen?.handle("popoverVisibility", [.string(anchor), .bool(false)]) }
        }
        panel.onEvent = { [weak self, weak controller] in if let self, self.player.controller === controller { self.screen?.handle($0, $1) } }
        popovers[anchor] = LoomPopovers.show(panel, in: view, element: anchor, edge: .maxY, inset: NSMakePoint(place["x"]?.asDouble ?? 0, place["y"]?.asDouble ?? 0),
                                             animation: place["animation"]?.asString == "bottomRight" ? .bottomRight : .classic)
        screen?.handle("popoverVisibility", [.string(anchor), .bool(popovers[anchor]?.isActive == true)])
    }

    private func sampleHost() {
        guard let view = screen?.view else { return }
        let window = view.hostWindow, point = window.map { view.convert($0.pointerLocation, from: nil) }
        let facts = AudioHostFacts(width: view.bounds.width, scale: Double(window?.backingScaleFactor ?? System.backingScale), x: point.map { Double($0.x) }, y: point.map { Double($0.y) }, active: window?.isKeyWindow == true)
        view.performPresentationUpdate { publishHost?(facts) }
    }

    private func hold(_ window: PlatformWindow?) {
        heldWindow?.isMovable = true
        heldWindow = window?.isMovable == true ? window : nil
        heldWindow?.isMovable = false
    }

    private func windowChanged() {
        sampleHost()
        if screen?.view.window != nil { return observer == nil ? play(player) : () }
        observer = nil
        popovers.values.forEach { $0.close() }
    }
}

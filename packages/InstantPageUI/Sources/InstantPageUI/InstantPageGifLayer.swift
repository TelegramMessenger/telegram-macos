import Foundation
import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme
final class InstantPageGifLayer: LoomSlotLayer {
    let nativeContent: LoomHostLayer = SimpleLayer()
    let playsMedia = true
    private let surface = GIFPlayerSurface()
    private let dataDisposable = MetaDisposable()
    private var data: AVGifData?
    private var playable = false
    private weak var host: PlatformHost?
    private lazy var windowWatch = PlatformWindowWatch([.focus]) { [weak self] _ in self?.refresh() }

    private(set) var playing: AVGifData? { didSet { surface.set(data: playing) } }

    convenience init(engine: TelegramEngine, file: TelegramMediaFile) {
        self.init(data: engine.resources.data(resource: EngineMediaResource(file.resource))
            |> deliverOnResourceQueue
            |> map { data in data.isComplete ? AVGifData.dataFrom(data.storagePath) : nil }
            |> deliverOnMainQueue)
    }

    init(data: Signal<AVGifData?, NoError>) {
        layer.addSublayer(surface.layer)
        dataDisposable.set(data.start(next: { [weak self] data in
            self?.data = data
            self?.refresh()
        }))
    }

    deinit {
        dataDisposable.dispose()
    }

    func attached(to view: LoomHost?) {
        host = view as? PlatformHost
        refresh()
    }

    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        let bounds = CGRect(origin: .zero, size: size)
        if surface.layer.frame != bounds { surface.layer.frame = bounds }
        observeWindow()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        refresh()
    }

    private func observeWindow() {
        let window = host?.hostWindow
        if let window, window !== windowWatch.window { surface.allowImmediateRetry() }
        windowWatch.watch(window)
    }

    private func refresh() {
        observeWindow()
        playing = playable && windowWatch.state.isKey ? data : nil
    }
}

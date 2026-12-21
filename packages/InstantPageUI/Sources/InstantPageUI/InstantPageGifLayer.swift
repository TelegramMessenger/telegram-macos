import Cocoa
import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramTheme

final class InstantPageGifLayer: LoomHostedLayer {
    let layer = CALayer()
    let playsMedia = true
    private let surface = GIFPlayerSurface()
    private let dataDisposable = MetaDisposable()
    private var data: AVGifData?
    private var playable = false
    private weak var host: NSView?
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

    func hosted(in view: NSView?) {
        host = view
        refresh()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let bounds = CGRect(origin: .zero, size: size)
        if surface.layer.frame != bounds {
            surface.layer.frame = bounds
        }
        observeWindow()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        refresh()
    }

    private func observeWindow() {
        let window = host?.window
        if let window, window !== windowWatch.window { surface.allowImmediateRetry() }
        windowWatch.watch(window)
    }

    private func refresh() {
        observeWindow()
        playing = playable && windowWatch.state.isKey ? data : nil
    }
}

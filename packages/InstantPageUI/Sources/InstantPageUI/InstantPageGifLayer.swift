import Cocoa
import FoundationUtils
import LoomCore
import LoomUI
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
    private weak var observedWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []

    init(engine: TelegramEngine, file: TelegramMediaFile) {
        layer.addSublayer(surface.layer)
        let signal: Signal<AVGifData?, NoError> = engine.resources.data(resource: EngineMediaResource(file.resource))
            |> deliverOnResourceQueue
            |> map { data in data.isComplete ? AVGifData.dataFrom(data.storagePath) : nil }
            |> deliverOnMainQueue
        dataDisposable.set(signal.start(next: { [weak self] data in
            self?.data = data
            self?.refresh()
        }))
    }

    deinit {
        dataDisposable.dispose()
        removeObservers()
    }

    func hosted(in view: NSView?) {
        host = view
        observeWindow()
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
        observeWindow()
        refresh()
    }

    private func observeWindow() {
        let window = host?.window
        guard window !== observedWindow else { return }
        removeObservers()
        observedWindow = window
        guard let window else { return }
        surface.allowImmediateRetry()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    private func refresh() {
        let accepts = playable && host?.window?.isKeyWindow == true
        surface.set(data: accepts ? data : nil)
    }
}

import ColorPalette
import LoomCore
import LoomUI
import SwiftSignalKit

public final class ThemedImages {
    private var colors = theme.colors
    private var draws: [Int: () -> Void] = [:]
    private var last = 0
    private var subscription: Disposable?

    public init() {
        subscription = themeSignal.start(next: { [weak self] in self?.show($0.colors) })
    }

    deinit { subscription?.dispose() }

    public func keep(_ draw: @escaping () -> Void) -> LoomImageRequest {
        last += 1
        let id = last
        draws[id] = draw
        draw()
        return LoomImageRequest { [weak self] in self?.draws[id] = nil }
    }

    public func keep(_ image: @escaping () -> Signal<(LoomPixelImage?, Bool), NoError>, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest {
        let load = MetaDisposable(), drawing = keep { load.set((image() |> deliverOnMainQueue).start(next: { update($0, $1) })) }
        return LoomImageRequest { drawing.cancel(); load.dispose() }
    }

    private func show(_ colors: ColorPalette) {
        guard self.colors != colors else { return }
        self.colors = colors
        for id in draws.keys.sorted() { draws[id]?() }
    }
}

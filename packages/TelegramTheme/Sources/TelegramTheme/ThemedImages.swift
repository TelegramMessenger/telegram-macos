import LoomUI
import SwiftSignalKit

public final class ThemedImages {
    private var colors = theme.colors, filter = theme.contentFilter
    private var draws: [Int: () -> Void] = [:]
    private var last = 0
    private var subscription: Disposable?

    public init() {
        subscription = themeSignal.start(next: { [weak self] in self?.show($0) })
    }

    deinit { subscription?.dispose() }

    public func keep(_ draw: @escaping () -> Void) -> LoomImageRequest {
        last += 1
        let id = last
        draws[id] = draw
        draw()
        return LoomImageRequest { [weak self] in self?.draws[id] = nil }
    }

    private func show(_ theme: TelegramPresentationTheme) {
        guard colors != theme.colors || filter != theme.contentFilter else { return }
        (colors, filter) = (theme.colors, theme.contentFilter)
        for id in draws.keys.sorted() { draws[id]?() }
    }
}

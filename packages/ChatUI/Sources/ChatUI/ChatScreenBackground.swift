import Cocoa
import LoomAppKit; import Colors; import ColorEquality
import TelegramTheme

extension ChatControllerView {
    func mountEdges(_ screen: ChatScreenLoomLayout.Frames, transition: ContainedViewLayoutTransition) {
        guard let chrome = screenNavigationChrome else { return }
        let style = screen.edges
        let color = cachedEdgeColor ?? (chatTheme ?? theme).colors.chatBackground
        let topBlur = System.blurEnabled ? style.topBlur.map { ChatScreenEdge.Blur(rect: screen.edgeTopBlur, edgeSize: $0) } : nil
        let bottomBlur = style.bottomBlur.map { ChatScreenEdge.Blur(rect: screen.edgeBottomBlur, edgeSize: $0) }
        var edges = [ChatScreenEdge.facts(id: "top", color: color, alpha: style.opacity, edgeSize: style.top, rect: screen.edgeTop, blur: topBlur, horizontalFade: 0)]
        if showsInput {
            edges.append(ChatScreenEdge.facts(id: "bottom", color: color, alpha: style.opacity, edgeSize: style.bottom, rect: screen.edgeBottom, blur: bottomBlur, horizontalFade: style.fade))
        }
        chrome.update(edges: edges, selecting: chatInteraction.presentation.state == .selecting, motion: .init(transition))
    }

    func prepareEdgeColor() {
        let mode = self.backgroundMode ?? self.chatTheme?.controllerBackgroundMode ?? theme.controllerBackgroundMode
        guard cachedEdgeColorMode != mode || cachedEdgeColor == nil else { return }
        cachedEdgeColor = ChatControllerView.computeEdgeColor(for: mode, theme: chatTheme ?? theme)
        cachedEdgeColorMode = mode
    }

    static func averageColor(_ colors: [NSColor]) -> NSColor {
        guard !colors.isEmpty else { return .clear }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        for c in colors {
            var cr: CGFloat = 0, cg: CGFloat = 0, cb: CGFloat = 0, ca: CGFloat = 0
            (c.usingColorSpace(.deviceRGB) ?? c).getRed(&cr, green: &cg, blue: &cb, alpha: &ca)
            r += cr
            g += cg
            b += cb
            a += ca
        }
        let n = CGFloat(colors.count)
        return NSColor(deviceRed: r / n, green: g / n, blue: b / n, alpha: a / n)
    }

    static func sampleAverageColor(from image: NSImage) -> NSColor? {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32),
              let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let context = graphics.cgContext
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let color = bitmap.colorAt(x: 0, y: 0) else { return nil }
        let alpha = color.alphaComponent
        return NSColor(deviceRed: color.redComponent * alpha, green: color.greenComponent * alpha, blue: color.blueComponent * alpha, alpha: 1)
    }

    func updateBackground(_ mode: TableBackgroundMode) {
        if self.backgroundMode != mode {
            self.cachedEdgeColor = nil
            self.cachedEdgeColorMode = nil
            self.view.needsLayout = true
        }
        self.backgroundMode = mode
        prepareEdgeColor()

        screenHost.updateWallpaper(mode)
    }

    static func computeEdgeColor(for mode: TableBackgroundMode, theme: TelegramPresentationTheme) -> NSColor {

        switch mode {
        case .plain:
            return theme.colors.chatBackground
        case let .color(color):
            return color
        case let .gradient(colors, _):
            if colors.isEmpty {
                return theme.colors.chatBackground
            }
            return averageColor(colors)
        case let .background(image, _, colors, _):
            if let colors, !colors.isEmpty {
                if theme.colors.isDark {
                    return NSColor(0x000000)
                }
                return averageColor(colors.map { $0.withAlphaComponent(1.0) })
            }
            return sampleAverageColor(from: image) ?? theme.colors.chatBackground
        case let .tiled(image):
            return sampleAverageColor(from: image) ?? theme.colors.chatBackground
        }
    }
}

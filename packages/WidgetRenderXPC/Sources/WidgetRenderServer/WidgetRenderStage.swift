import Foundation
import PlatformServices
import WidgetRenderCore
import WidgetRenderXPC

final class WidgetRenderStage {
    static let origin = CGPoint(x: -30000, y: -30000)
    static let step: CGFloat = CGFloat(WidgetRenderStageLayout.step)
    static var margin: CGFloat = CGFloat(WidgetRenderStageLayout.defaultMargin)

    private let native: PlatformWidgetStage
    private var layout: WidgetRenderStageLayout

    var window: PlatformWindow {
        return native.window
    }

    var content: PlatformHost {
        return native.content
    }

    var root: AnyObject? {
        return native.rootLayer
    }

    var size: CGSize {
        return CGSize(width: layout.width, height: layout.height)
    }

    var canvas: CGSize {
        return CGSize(width: layout.canvasWidth, height: layout.canvasHeight)
    }

    var scale: CGFloat {
        return CGFloat(layout.scale)
    }

    var top: CGFloat {
        return CGFloat(layout.top)
    }

    static func canvasHeight(for height: CGFloat) -> CGFloat {
        return CGFloat(WidgetRenderStageLayout.canvasHeight(for: Double(height)))
    }

    init?(content: AnyObject, size: CGSize, scale: CGFloat) {
        let layout = WidgetRenderStageLayout(width: Double(size.width), height: Double(size.height), scale: Double(scale), windowThreshold: WidgetRenderXPCInterface.windowThreshold, margin: Double(WidgetRenderStage.margin))
        guard let native = Platform.current.makeWidgetStage(content: content, origin: WidgetRenderStage.origin, canvasSize: CGSize(width: layout.canvasWidth, height: layout.canvasHeight), scale: CGFloat(layout.scale)) else {
            return nil
        }
        self.native = native
        self.layout = layout
        _ = applyLayout(regrow: true)
    }

    var pixelSize: (width: Int, height: Int) {
        return layout.pixelSize
    }

    var windowed: Bool {
        return layout.isWindowed(threshold: WidgetRenderXPCInterface.windowThreshold)
    }

    func resize(_ size: CGSize, scale: CGFloat) -> Bool {
        let previousTop = layout.top
        let previousSize = self.size
        let regrow = layout.resize(width: Double(size.width), height: Double(size.height), scale: Double(scale), windowThreshold: WidgetRenderXPCInterface.windowThreshold, margin: Double(WidgetRenderStage.margin))
        guard regrow || layout.top != previousTop || self.size != previousSize else {
            return false
        }
        return applyLayout(regrow: regrow)
    }

    func setViewport(top: CGFloat, height: CGFloat) -> Bool {
        let previousTop = layout.top
        let regrow = layout.setViewport(top: Double(top), height: Double(height), windowThreshold: WidgetRenderXPCInterface.windowThreshold, margin: Double(WidgetRenderStage.margin))
        guard regrow || layout.top != previousTop else {
            return false
        }
        return applyLayout(regrow: regrow)
    }

    private func applyLayout(regrow: Bool) -> Bool {
        let currentSize = size
        let currentCanvas = canvas
        if regrow {
            native.applyCanvas(size: currentCanvas, scale: scale)
        }
        let placed = CGRect(x: 0, y: currentCanvas.height + top - currentSize.height, width: currentSize.width, height: currentSize.height)
        if regrow || native.contentFrame != placed {
            native.setContentFrame(placed)
            Platform.current.compositor.flush()
        }
        return regrow
    }

    func windowPoint(_ point: CGPoint) -> CGPoint {
        return native.windowPoint(point)
    }

    func hit(_ windowPoint: CGPoint) -> PlatformHost? {
        return native.hit(windowPoint)
    }

    func close() {
        native.close()
    }
}

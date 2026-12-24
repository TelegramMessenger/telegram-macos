#if !canImport(CoreText)
import Foundation
import LoomCore
import LoomUI

final class QRCodeInk: LoomInkBackend, LoomPathSink {
    private var edges: [(from: CGPoint, to: CGPoint)] = []
    private var start = CGPoint.zero
    private var end = CGPoint.zero

    func pathMove(_ point: CGPoint) {
        pathClose()
        (start, end) = (point, point)
    }

    func pathLine(_ point: CGPoint) {
        edges.append((end, point))
        end = point
    }

    func pathCurve(_ point: CGPoint, control1: CGPoint, control2: CGPoint) {
        let points = [end, control1, control2, point]
        for step in 1 ... 8 {
            let t = CGFloat(step) / 8, s = 1 - t
            let weights = [s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t]
            pathLine(zip(points, weights).reduce(.zero) { CGPoint(x: $0.x + $1.0.x * $1.1, y: $0.y + $1.0.y * $1.1) })
        }
    }

    func pathQuad(_ point: CGPoint, control: CGPoint) { pathLine(point) }
    func pathClose() { pathLine(start) }

    func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
    func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }

    func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let scale = CGFloat(width) / scene.frame.width
        scene.root.forEachDescendant { element in
            edges = []
            guard element.frame.size == scene.frame.size, LoomPathData.parse(element.style.pathData, into: self),
                  let ink = scene.theme.colorOrNil(element.style.background ?? element.style.foreground)?.components, ink.count == 4 else { return }
            let color = [ink[2], ink[1], ink[0], ink[3]].map { UInt8(($0 * 255).rounded()) }
            var crossings = [[(x: Int, turn: Int)]](repeating: [], count: height)
            for edge in edges {
                let (top, bottom, turn) = edge.from.y < edge.to.y ? (edge.from, edge.to, 1) : (edge.to, edge.from, -1)
                for row in Int((top.y * scale).rounded()) ..< Int((bottom.y * scale).rounded()) {
                    let part = ((CGFloat(row) + 0.5) / scale - top.y) / (bottom.y - top.y)
                    crossings[row].append((Int(((top.x + (bottom.x - top.x) * part) * scale).rounded()), turn))
                }
            }
            for (row, points) in crossings.enumerated() {
                let points = points.sorted { $0.x < $1.x }
                var winding = 0
                for (left, right) in zip(points, points.dropFirst()) {
                    winding += left.turn
                    guard winding != 0 else { continue }
                    for x in left.x ..< right.x { pixels.replaceSubrange((row * width + x) * 4 ..< (row * width + x + 1) * 4, with: color) }
                }
            }
        }
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)
    }
}
#endif

import Foundation
import LoomUI; import LoomCore

private func qrStudioMeshWeights(_ t: Double) -> (Double, Double, Double) {
    let scaled = min(max(t, 0.0), 1.0) * 2.0
    let isSecond = scaled >= 1.0
    let u = isSecond ? scaled - 1.0 : scaled
    let u2 = u * u, u3 = u2 * u
    let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
    let h10 = u3 - 2.0 * u2 + u
    let h01 = -2.0 * u3 + 3.0 * u2
    let h11 = u3 - u2
    return isSecond ? (-h10 * 0.5, h00 - h11, h10 * 0.5 + h01 + h11) : (h00 - h10 - h11 * 0.5, h10 + h01, h11 * 0.5)
}

private func qrStudioMeshSurface(_ values: [Double], stride: Int, component: Int, _ ws: (Double, Double, Double), _ wt: (Double, Double, Double)) -> Double {
    func row(_ r: Int) -> Double {
        let base = r * 3 * stride + component
        return values[base] * ws.0 + values[base + stride] * ws.1 + values[base + 2 * stride] * ws.2
    }
    return row(0) * wt.0 + row(1) * wt.1 + row(2) * wt.2
}

private func qrStudioMeshPoint(_ points: [Double], _ s: Double, _ t: Double) -> (x: Double, y: Double) {
    let ws = qrStudioMeshWeights(s), wt = qrStudioMeshWeights(t)
    return (qrStudioMeshSurface(points, stride: 2, component: 0, ws, wt), qrStudioMeshSurface(points, stride: 2, component: 1, ws, wt))
}

private func qrStudioMeshInverse(_ points: [Double], _ x: Double, _ y: Double) -> (s: Double, t: Double) {
    var s = x, t = y
    let h = 1e-4
    for _ in 0 ..< 8 {
        let p = qrStudioMeshPoint(points, s, t)
        let ex = p.x - x, ey = p.y - y
        if abs(ex) < 1e-5 && abs(ey) < 1e-5 { break }
        let s0 = max(0.0, s - h), s1 = min(1.0, s + h)
        let t0 = max(0.0, t - h), t1 = min(1.0, t + h)
        let ps1 = qrStudioMeshPoint(points, s1, t), ps0 = qrStudioMeshPoint(points, s0, t)
        let pt1 = qrStudioMeshPoint(points, s, t1), pt0 = qrStudioMeshPoint(points, s, t0)
        let dsx = (ps1.x - ps0.x) / (s1 - s0), dsy = (ps1.y - ps0.y) / (s1 - s0)
        let dtx = (pt1.x - pt0.x) / (t1 - t0), dty = (pt1.y - pt0.y) / (t1 - t0)
        let det = dsx * dty - dtx * dsy
        guard abs(det) > 1e-9 else { break }
        s = min(max(s - (dty * ex - dtx * ey) / det, 0.0), 1.0)
        t = min(max(t - (-dsy * ex + dsx * ey) / det, 0.0), 1.0)
    }
    return (s, t)
}

private func qrStudioMeshBackdropImage(colors: [QrStudioColor], points: [SIMD2<Float>], width: Int, height: Int, overscan: Double) -> LoomPixelImage? {
    guard colors.count == 9, points.count == 9, width > 1, height > 1 else { return nil }
    let lab = colors.flatMap { let (l, a, b) = $0.oklab; return [Double(l), Double(a), Double(b)] }
    let mesh = points.flatMap { [Double($0.x), Double($0.y)] }
    let span = 1.0 + overscan * 2.0
    let gridX = 17, gridY = max(17, min(48, Int(ceil(17.0 * Double(height) / Double(width)))))
    var gridS = [Double](repeating: 0.0, count: gridX * gridY)
    var gridT = [Double](repeating: 0.0, count: gridX * gridY)
    for j in 0 ..< gridY {
        for i in 0 ..< gridX {
            let st = qrStudioMeshInverse(mesh, Double(i) / Double(gridX - 1), Double(j) / Double(gridY - 1))
            gridS[j * gridX + i] = st.s
            gridT[j * gridX + i] = st.t
        }
    }
    func sample(_ grid: [Double], _ i0: Int, _ j0: Int, _ fx: Double, _ fy: Double) -> Double {
        let top = grid[j0 * gridX + i0] + (grid[j0 * gridX + i0 + 1] - grid[j0 * gridX + i0]) * fx
        let bottom = grid[(j0 + 1) * gridX + i0] + (grid[(j0 + 1) * gridX + i0 + 1] - grid[(j0 + 1) * gridX + i0]) * fx
        return top + (bottom - top) * fy
    }
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0 ..< height {
        let gy = min(max(-overscan + (Double(y) + 0.5) / Double(height) * span, 0.0), 1.0) * Double(gridY - 1)
        let j0 = min(Int(gy), gridY - 2), fy = gy - Double(j0)
        for x in 0 ..< width {
            let gx = min(max(-overscan + (Double(x) + 0.5) / Double(width) * span, 0.0), 1.0) * Double(gridX - 1)
            let i0 = min(Int(gx), gridX - 2), fx = gx - Double(i0)
            let ws = qrStudioMeshWeights(sample(gridS, i0, j0, fx, fy))
            let wt = qrStudioMeshWeights(sample(gridT, i0, j0, fx, fy))
            let c = QrStudioColor(oklab: CGFloat(qrStudioMeshSurface(lab, stride: 3, component: 0, ws, wt)), CGFloat(qrStudioMeshSurface(lab, stride: 3, component: 1, ws, wt)), CGFloat(qrStudioMeshSurface(lab, stride: 3, component: 2, ws, wt)))
            let i = (y * width + x) * 4
            pixels[i] = UInt8(min(max(c.r * 255.0, 0.0), 255.0))
            pixels[i + 1] = UInt8(min(max(c.g * 255.0, 0.0), 255.0))
            pixels[i + 2] = UInt8(min(max(c.b * 255.0, 0.0), 255.0))
        }
    }
    return qrStudioPixelsImage(pixels, width: width, height: height, premultipliedAlpha: false)
}

final class QrStudioMeshBackgroundView: QrStudioBackgroundContent {
    private static let overscan: Double = 0.12
    private static let pixelWidth: Int = 64
    private static let morphTime: Double = 9.0
    private static let morphPeriod: Double = 18.0

    let layer = qrStudioMakeRootLayer(masksToBounds: false)
    let wantsFullFrameRate = false

    private let palette: QrStudioPalette
    private let meshContainer = SimpleLayer()
    private let meshLayer = SimpleLayer()
    private let morphLayer = SimpleLayer()
    private var size = CGSize.zero
    private var renderedSize = CGSize.zero
    private var isVisible = true

    init(palette: QrStudioPalette) {
        self.palette = palette
        let base = palette.colors.count > 4 ? palette.colors[4] : (palette.colors.first ?? QrStudioColor(1.0, 1.0, 1.0))
        self.layer.backgroundColor = base.cgColor
        for plane in [self.meshLayer, self.morphLayer] {
            plane.contentsGravity = .resize
            plane.magnificationFilter = .linear
            plane.minificationFilter = .linear
            self.meshContainer.addSublayer(plane)
        }
        self.morphLayer.opacity = 0.0
        self.layer.addSublayer(self.meshContainer)
    }

    func update(size: CGSize, revealCenter: CGPoint) {
        guard self.size != size else { return }
        self.size = size
        guard size.width > 0.0, size.height > 0.0 else { return }
        let overscan = CGFloat(Self.overscan)
        let frame = CGRect(origin: .zero, size: size)
        let meshFrame = frame.insetBy(dx: -size.width * overscan, dy: -size.height * overscan)
        qrStudioNoActions {
            self.meshContainer.frame = frame
            self.meshLayer.frame = meshFrame
            self.morphLayer.frame = meshFrame
        }
        let aspect = size.height / size.width
        if abs(aspect - self.renderedSize.height / max(self.renderedSize.width, 1.0)) > 0.02 || self.renderedSize == .zero {
            self.renderedSize = size
            self.render()
        }
    }

    private func render() {
        guard self.palette.colors.count == 9, self.size.width > 0.0, self.size.height > 0.0 else { return }
        let span = 1.0 + Self.overscan * 2.0
        let width = max(2, Int(Double(Self.pixelWidth) * span))
        let height = max(2, min(320, Int(Double(Self.pixelWidth) * Double(self.size.height / self.size.width) * span)))
        let zero = SIMD2<Double>(0.0, 0.0)
        let base = qrStudioMeshBackdropImage(colors: self.palette.colors, points: QrStudioMesh.points(at: 0.0, pull: zero), width: width, height: height, overscan: Self.overscan)
        let morph = qrStudioMeshBackdropImage(colors: self.palette.colors, points: QrStudioMesh.points(at: Self.morphTime, pull: zero), width: width, height: height, overscan: Self.overscan)
        qrStudioNoActions {
            self.meshLayer.contents = base
            self.morphLayer.contents = morph
        }
    }

    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>) {
        guard self.isVisible, self.size.width > 0.0, self.size.height > 0.0 else { return }
        let size = self.size
        let limitX = size.width * CGFloat(Self.overscan) * 0.9
        let limitY = size.height * CGFloat(Self.overscan) * 0.9
        let stretch = pan.stretch(at: time)
        let heading = QrStudioDrift.heading(time * 4.0)
        let dx = min(max(size.width * 0.03 * CGFloat(sin(time * 0.19 + heading) + tilt.x) + stretch.width * 0.3, -limitX), limitX)
        let dy = min(max(size.height * 0.02 * CGFloat(cos(time * 0.15 + heading * 0.5)) - CGFloat(tilt.y) * size.height * 0.03 + stretch.height * 0.3, -limitY), limitY)
        let morph = 0.5 - 0.5 * cos(2.0 * Double.pi * time / Self.morphPeriod)
        qrStudioNoActions {
            self.meshContainer.setAffineTransform(CGAffineTransform(translationX: dx, y: dy))
            self.morphLayer.opacity = Float(morph)
        }
    }

    func setVisible(_ isVisible: Bool) {
        self.isVisible = isVisible
    }
}

import Foundation
import LoomUI; import LoomCore
import TelegramRust

private let qrStudioMeshOverscan: Double = 0.12

func qrStudioMeshImage(colors: [QrStudioColor], size: CGSize, time: Double = 0.0) -> LoomPixelImage? {
    guard colors.count == 9, size.width > 0.0, size.height > 0.0 else { return nil }
    let span = 1.0 + qrStudioMeshOverscan * 2.0
    let width = Int(64.0 * span), height = Int(max(2, min(320, 64.0 * Double(size.height / size.width) * span)))
    let mesh = colors.flatMap { [Double($0.r), Double($0.g), Double($0.b)] } + [time]
    var bgra = [UInt8](repeating: 0, count: width * height * 4)
    let length = bgra.count
    guard telegram_qr_mesh_background(UInt64(height), mesh, mesh.count * 8, &bgra, length) == TELEGRAM_RUST_DONE else { return nil }
    return LoomBitmap.image(bgra, width: width, height: height, bytesPerRow: width * 4, space: qrStudioSRGB)
}

final class QrStudioMeshBackgroundView: QrStudioBackgroundContent {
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
        let frame = QrStudioPage().frame(at: 0.0, in: size)
        qrStudioNoActions {
            self.meshContainer.frame = frame
            for plane in [self.meshLayer, self.morphLayer] { plane.frame = CGRect(origin: .zero, size: frame.size) }
        }
        let aspect = size.height / size.width
        if abs(aspect - self.renderedSize.height / max(self.renderedSize.width, 1.0)) > 0.02 || self.renderedSize == .zero {
            self.renderedSize = size
            self.render()
        }
    }

    private func render() {
        let base = qrStudioMeshImage(colors: self.palette.colors, size: self.size)
        let morph = qrStudioMeshImage(colors: self.palette.colors, size: self.size, time: Self.morphTime)
        qrStudioNoActions {
            self.meshLayer.contents = base
            self.morphLayer.contents = morph
        }
    }

    func tick(time: Double, page: QrStudioPage) {
        guard self.isVisible, self.size.width > 0.0, self.size.height > 0.0 else { return }
        let morph = 0.5 - 0.5 * cos(2.0 * Double.pi * time / Self.morphPeriod)
        qrStudioNoActions {
            self.meshContainer.frame.origin = page.mesh.origin
            self.morphLayer.opacity = Float(morph)
        }
    }

    func setVisible(_ isVisible: Bool) {
        self.isVisible = isVisible
    }
}

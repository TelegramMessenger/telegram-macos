import Cocoa
import FoundationUtils; import Colors
import LoomUI
import LoomCore
import TelegramTheme

private func qrStudioCodeMask(_ code: QrStudioCode) -> LoomLayerHost? {
    LoomArtwork.document("qr.code", bundle: .module).map {
        LoomArtwork.host("qr.code", document: $0, state: ["shape": code.shape, "side": .double(QrStudioCardMetrics.codeSide)], size: QrStudioCodeView.size, scale: System.backingScale)
    }
}

private final class QrStudioCodeInk {
    let layer = SimpleLayer()
    let ink = SimpleLayer()
    private var shape: LoomLayerHost?

    init() { self.layer.addSublayer(self.ink) }

    func update(code: QrStudioCode?, isChanged: Bool, color: CGColor) {
        let frame = CGRect(origin: .zero, size: QrStudioCodeView.size)
        self.layer.frame = frame
        self.ink.frame = frame
        self.ink.backgroundColor = color
        self.ink.isHidden = code == nil
        guard isChanged else { return }
        self.shape = code.flatMap(qrStudioCodeMask)
        self.ink.mask = self.shape?.layer
    }
}

private final class QrStudioCodeSweep {
    let codeMask: LoomLayerHost
    let fillMask: LoomLayerHost
    let overlays: [LoomLayerHost]
    let ash: LoomLayerHost
    let masks: [LoomLayerHost]
    let lifetime: Double

    init?(old: QrStudioCode, new: QrStudioCode, ink: QrStudioColor) {
        let oldMatrix = old.matrix, side = QrStudioCardMetrics.codeSide
        guard oldMatrix.size > 0,
              let wipe = LoomArtwork.document("qr.sweep", bundle: .module),
              let particles = LoomArtwork.document("qr.ash", bundle: .module) else { return nil }
        let plan = qrStudioMotion("sweep", .double(side), .int(oldMatrix.size))
        guard let lifetime = plan["lifetime"]?.asDouble, let births = plan["births"] else { return nil }
        self.lifetime = lifetime
        let size = CGSize(width: side, height: side)
        let palette: [String: Value] = ["side": .double(side), "ink": .string(qrStudioHex(ink)), "pastel": .string(qrStudioHex(ink.pastel))]
        var masks: [LoomLayerHost] = []
        func surface(_ part: String, mask: QrStudioCode? = nil) -> LoomLayerHost {
            var state = palette
            state["part"] = .string(part)
            state["plan"] = .record(plan)
            let host = LoomArtwork.host("qr.sweep", document: wipe, state: state, size: size, scale: System.backingScale)
            if let shape = mask.flatMap(qrStudioCodeMask) {
                masks.append(shape)
                host.layer.mask = shape.layer
            }
            return host
        }
        codeMask = surface("new")
        fillMask = surface("new")
        overlays = [surface("hot", mask: new), surface("old", mask: old), surface("ember", mask: old), surface("line")]
        self.masks = masks
        var cells: [Value] = []
        for y in 0 ..< oldMatrix.size {
            for x in 0 ..< oldMatrix.size where oldMatrix[x, y] {
                cells.append([.int(x), .int(y)])
            }
        }
        var state = palette
        state["modules"] = .int(oldMatrix.size)
        state["cells"] = .list(cells)
        state["births"] = births
        state["lifetime"] = .double(lifetime)
        ash = LoomArtwork.host("qr.ash", document: particles, state: state, size: size, scale: System.backingScale)
    }
}

private final class QrStudioCodeFill {
    let colors: [QrStudioColor]
    let layer = LoomEffects.gradientLayer(scale: System.backingScale)

    init(colors: [QrStudioColor]) {
        self.colors = colors
        self.layer.colors = qrStudioCardGradientColors(colors).map(\.cgColor)
        self.layer.startPoint = .zero
        self.layer.endPoint = CGPoint(x: 1.0, y: 1.0)
    }
}

final class QrStudioCodeView {
    static let size = CGSize(width: QrStudioCardMetrics.codeSide, height: QrStudioCardMetrics.codeSide)

    let layer = qrStudioMakeRootLayer(masksToBounds: false)
    let fillHost = SimpleLayer()

    private let codeLayer = QrStudioCodeInk()
    private let logoBackgroundLayer = SimpleLayer()
    private let planeLayer = QrStudioPlaneLayer()
    private let fillMask = SimpleLayer()
    private let fillShapes = QrStudioCodeInk()
    private let fillLogo = SimpleLayer()

    private var appliedLink: String?
    private var fills: [QrStudioCodeFill] = []
    private var isRemovingFill = false
    private(set) var code: QrStudioCode?
    private var ink: QrStudioColor?
    private var sweep: QrStudioCodeSweep?
    var playsLogoDip: (([CALayer]) -> Void)?

    var planeImage: CGImage? { self.planeLayer.sticker?.frames.first }

    init() {
        self.fillLogo.backgroundColor = PlatformColor.black.cgColor
        self.fillMask.addSublayer(self.fillShapes.layer)
        self.fillMask.addSublayer(self.fillLogo)
        self.fillHost.mask = self.fillMask
        self.fillHost.isHidden = true
        for sublayer in [self.codeLayer.layer, self.logoBackgroundLayer, self.fillHost, self.planeLayer] as [CALayer] {
            self.layer.addSublayer(sublayer)
        }
    }

    private func endSweep() {
        guard let sweep else { return }
        codeLayer.layer.mask = nil
        fillShapes.layer.mask = nil
        for host in sweep.overlays { host.layer.removeFromSuperlayer() }
        sweep.ash.layer.removeFromSuperlayer()
        self.sweep = nil
    }

    private func startSweep(old: QrStudioCode, new: QrStudioCode, ink: QrStudioColor) {
        endSweep()
        guard let sweep = QrStudioCodeSweep(old: old, new: new, ink: ink) else { return }
        self.sweep = sweep
        codeLayer.layer.mask = sweep.codeMask.layer
        fillShapes.layer.mask = sweep.fillMask.layer
        var anchor: CALayer = codeLayer.layer
        for host in sweep.overlays {
            layer.insertSublayer(host.layer, above: anchor)
            anchor = host.layer
        }
        layer.addSublayer(sweep.ash.layer)
        playsLogoDip?([logoBackgroundLayer, fillLogo, planeLayer])
        DispatchQueue.main.asyncAfter(deadline: .now() + sweep.lifetime) { [weak self, weak sweep] in
            guard let self, self.sweep === sweep else { return }
            qrStudioNoActions { self.endSweep() }
        }
    }

    func exportPlanePixelSide(scale: CGFloat) -> Int? {
        guard let code else { return nil }
        let side = Int(ceil((code.logoDiameter + 8.0) * scale))
        return side > 0 ? side : nil
    }

    private func layoutFills(cardSize: CGSize) {
        let origin = QrStudioCardMetrics.codeOrigin
        let frame = CGRect(origin: CGPoint(x: -origin.x, y: -origin.y), size: cardSize)
        qrStudioNoActions { for fill in self.fills { fill.layer.frame = frame } }
        self.fillHost.isHidden = self.fills.isEmpty
    }

    private func updateFill(colors: [QrStudioColor]?, cardSize: CGSize, animated: Bool) {
        let fadeTransition: ContainedViewLayoutTransition = .animated(duration: 0.5, curve: .easeInEaseOut)
        if let colors, !colors.isEmpty {
            let wasRemoving = self.isRemovingFill
            self.isRemovingFill = false
            if self.fills.last?.colors != colors {
                let fill = QrStudioCodeFill(colors: colors)
                self.fillHost.addSublayer(fill.layer)
                self.fills.append(fill)
                self.layoutFills(cardSize: cardSize)
                if animated {
                    fill.layer.opacity = 0.0
                    fadeTransition.updateAlpha(layer: fill.layer, alpha: 1.0, completion: { [weak self, weak fill] _ in
                        guard let self, let fill, let index = self.fills.firstIndex(where: { $0 === fill }) else { return }
                        for previous in self.fills[..<index] { previous.layer.removeFromSuperlayer() }
                        self.fills.removeFirst(index)
                    })
                } else {
                    for previous in self.fills.dropLast() { previous.layer.removeFromSuperlayer() }
                    self.fills = [fill]
                }
            } else if wasRemoving, let fill = self.fills.last {
                (animated ? fadeTransition : .immediate).updateAlpha(layer: fill.layer, alpha: 1.0)
            }
        } else if !self.fills.isEmpty, !self.isRemovingFill {
            if animated {
                self.isRemovingFill = true
                let lastIndex = self.fills.count - 1
                for (index, fill) in self.fills.enumerated() {
                    fadeTransition.updateAlpha(layer: fill.layer, alpha: 0.0, completion: index == lastIndex ? { [weak self] _ in
                        if let self, self.isRemovingFill { self.removeFills() }
                    } : nil)
                }
            } else {
                self.removeFills()
            }
        }
        self.layoutFills(cardSize: cardSize)
    }

    private func removeFills() {
        for fill in self.fills { fill.layer.removeFromSuperlayer() }
        self.fills = []
        self.isRemovingFill = false
        self.fillHost.isHidden = true
    }

    func apply(link: String, ink: QrStudioColor, fillColors: [QrStudioColor]?, cardSize: CGSize, transition: ContainedViewLayoutTransition) {
        let animated = self.appliedLink != nil && transition.isAnimated
        let size = Self.size
        let previousCode = self.code
        if self.appliedLink != link {
            self.appliedLink = link
            if !link.isEmpty, let matrix = qrCodeMatrix(string: link, ecl: "Q"), matrix != previousCode?.matrix {
                self.code = QrStudioCode(matrix: matrix)
            }
        }
        self.updateFill(colors: fillColors, cardSize: cardSize, animated: animated)
        let previousInk = self.ink
        self.ink = ink
        let hasCode = self.code != nil, isChanged = self.code?.matrix != previousCode?.matrix
        let logoDiameter = self.code?.logoDiameter ?? 0.0
        let planeSide = logoDiameter + 8.0

        qrStudioNoActions {
            let inkColor = ink.cgColor
            if let previousInk, previousInk != ink, animated {
                let motion = Value.record(qrStudioMotion("ink"))
                for layer in [self.codeLayer.ink, self.logoBackgroundLayer] {
                    LoomHostedKeyframes.run(motion, on: layer, key: "ink", color: { QrStudioColor.mixLab(previousInk, ink, $0).cgColor })
                }
            }
            self.codeLayer.update(code: self.code, isChanged: isChanged, color: inkColor)
            self.fillShapes.update(code: self.code, isChanged: isChanged, color: PlatformColor.black.cgColor)
            self.fillHost.frame = CGRect(origin: .zero, size: size)
            self.fillMask.frame = CGRect(origin: .zero, size: size)

            for logoLayer in [self.logoBackgroundLayer, self.fillLogo] {
                logoLayer.bounds = CGRect(x: 0.0, y: 0.0, width: logoDiameter, height: logoDiameter)
                logoLayer.position = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                logoLayer.cornerRadius = logoDiameter * 0.5
                logoLayer.isHidden = !hasCode
            }
            self.logoBackgroundLayer.backgroundColor = inkColor

            if isChanged, let previousCode, let code {
                self.startSweep(old: previousCode, new: code, ink: ink)
            }

            self.planeLayer.bounds = CGRect(x: 0.0, y: 0.0, width: planeSide, height: planeSide)
            self.planeLayer.position = CGPoint(x: size.width * 0.5, y: size.height * 0.5 - 1.0)
            self.planeLayer.isHidden = !hasCode
        }
        self.planeLayer.update(pointSize: CGSize(width: planeSide, height: planeSide))
    }
}

func qrStudioClosedPath(_ points: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points)
    path.closeSubpath()
    return path
}

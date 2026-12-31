import Foundation
import FoundationUtils; import Colors
import LoomApp; import LoomUI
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

    func update(code: QrStudioCode?, isChanged: Bool, color: LoomColor) {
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
        let palette: [String: Value] = ["side": .double(side), "ink": .string(ink.hex), "pastel": .string(ink.pastel.hex)]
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

final class QrStudioCodeView {
    static let size = CGSize(width: QrStudioCardMetrics.codeSide, height: QrStudioCardMetrics.codeSide)

    let layer = qrStudioMakeRootLayer(masksToBounds: false)

    private let codeLayer = QrStudioCodeInk()
    private let logoBackgroundLayer = SimpleLayer()
    private let planeLayer = QrStudioPlaneLayer()

    private var appliedLink: String?
    private(set) var code: QrStudioCode?
    private var ink: QrStudioColor?
    private var sweep: QrStudioCodeSweep?
    var playsLogoDip: (([SimpleLayer]) -> Void)?

    var planeImage: LoomPixelImage? { self.planeLayer.sticker?.frames.first }

    init() {
        for sublayer in [self.codeLayer.layer, self.logoBackgroundLayer, self.planeLayer] {
            self.layer.addSublayer(sublayer)
        }
    }

    private func endSweep() {
        guard let sweep else { return }
        codeLayer.layer.mask = nil
        for host in sweep.overlays { host.layer.removeFromSuperlayer() }
        sweep.ash.layer.removeFromSuperlayer()
        self.sweep = nil
    }

    private func startSweep(old: QrStudioCode, new: QrStudioCode, ink: QrStudioColor) {
        endSweep()
        guard let sweep = QrStudioCodeSweep(old: old, new: new, ink: ink) else { return }
        self.sweep = sweep
        codeLayer.layer.mask = sweep.codeMask.layer
        for host in sweep.overlays.reversed() { layer.insertSublayer(host.layer, above: codeLayer.layer) }
        layer.addSublayer(sweep.ash.layer)
        playsLogoDip?([logoBackgroundLayer, planeLayer])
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

    func apply(link: String, ink: QrStudioColor, animates: Bool) {
        let animated = self.appliedLink != nil && animates
        let size = Self.size
        let previousCode = self.code
        if self.appliedLink != link {
            self.appliedLink = link
            if !link.isEmpty, let matrix = qrCodeMatrix(string: link, ecl: "Q"), matrix != previousCode?.matrix {
                self.code = QrStudioCode(matrix: matrix)
            }
        }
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

            self.logoBackgroundLayer.bounds = CGRect(x: 0.0, y: 0.0, width: logoDiameter, height: logoDiameter)
            self.logoBackgroundLayer.position = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            self.logoBackgroundLayer.cornerRadius = logoDiameter * 0.5
            self.logoBackgroundLayer.isHidden = !hasCode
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

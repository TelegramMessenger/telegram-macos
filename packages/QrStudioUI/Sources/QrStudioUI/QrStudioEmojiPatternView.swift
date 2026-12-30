import Foundation; import Colors
import TelegramCore
import TelegramContext

private final class QrStudioPatternNode {
    let layer = qrStudioSpriteLayer(side: 38.0)
    var fileId: Int64?
    var group = 0
    var isUsed = false
    var isTemplate = false
}

final class QrStudioEmojiPatternView: QrStudioBackgroundContent {
    private static let lattice = QrStudioLattice(dx: 86.0, dy: 70.0, velocity: SIMD2(-3.5, -5.5), lag: 0.04 ... 0.26, orbit: 3.0 ... 10.0)
    private static let nodeSide: CGFloat = 38.0

    let layer = qrStudioMakeRootLayer(masksToBounds: false)
    let wantsFullFrameRate = true

    private let context: any AccountContextProtocol
    private let meshView: QrStudioMeshBackgroundView
    private let nodesLayer = qrStudioMakeRootLayer(masksToBounds: false)
    private var files: [TelegramMediaFile]
    private var chain: [(files: [TelegramMediaFile], at: Double)] = []
    private var phasedAnimations: [Int64: QrStudioPhasedAnimation] = [:]
    private var nodes: [Int64: QrStudioPatternNode] = [:]
    private var reusableNodes: [QrStudioPatternNode] = []

    private var size = CGSize.zero
    private var revealCenter = CGPoint.zero
    private var bornAt: Double = -10.0
    private var isVisible = true

    var templateTintColor: PlatformColor? {
        didSet {
            if qrStudioTintKey(self.templateTintColor) != qrStudioTintKey(oldValue) { self.retintTemplates() }
        }
    }

    private static func pose(_ cell: QrStudioLattice.Cell, time: Double) -> (point: CGPoint, side: CGFloat, degrees: Double) {
        let phase = cell.hash * 2.0 * .pi
        return (
            CGPoint(x: cell.point.x, y: cell.point.y + CGFloat(3.0 * sin(time * 0.45 + phase))),
            CGFloat((cell.r.isMultiple(of: 2) ? 1.3 : 0.9) * (0.92 + 0.16 * cell.hash)),
            (cell.hash - 0.5) * 26.0 + 4.0 * sin(time * 0.3 + phase)
        )
    }

    static func canonicalExportItems(size: CGSize, fileCount: Int) -> [QrStudioExportPatternItem] {
        let squeeze = QrStudioEdgeSqueeze(size: size)
        return lattice.cells(in: size, at: 0.0, offset: .zero, margin: squeeze.margin, drift: QrStudioDrift(), tilt: SIMD2(0.0, 0.0)).map { cell in
            let pose = pose(cell, time: 0.0)
            return QrStudioExportPatternItem(
                content: .sticker(qrStudioEmojiIndex(r: cell.r, c: cell.c, count: fileCount)),
                point: pose.point,
                side: pose.side * nodeSide,
                degrees: pose.degrees,
                hash: cell.hash
            )
        }
    }

    init(context: any AccountContextProtocol, files: [TelegramMediaFile], palette: QrStudioPalette) {
        self.context = context
        self.files = files
        self.meshView = QrStudioMeshBackgroundView(palette: palette)
        self.layer.addSublayer(self.meshView.layer)
        self.nodesLayer.zPosition = 1.0
        self.layer.addSublayer(self.nodesLayer)
    }

    func update(size: CGSize, revealCenter: CGPoint) {
        self.size = size
        self.revealCenter = revealCenter
        let frame = CGRect(origin: .zero, size: size)
        qrStudioNoActions {
            self.meshView.layer.frame = frame
            self.nodesLayer.frame = frame
        }
        self.meshView.update(size: size, revealCenter: revealCenter)
    }

    func beginReveal(at time: Double) { self.bornAt = time }

    func setVisible(_ isVisible: Bool) {
        self.isVisible = isVisible
        self.meshView.setVisible(isVisible)
        for animation in self.phasedAnimations.values { animation.setPaused(!isVisible) }
    }

    func updateFiles(_ files: [TelegramMediaFile], at time: Double) {
        guard files.map(\.fileId) != self.files.map(\.fileId) else { return }
        if self.chain.isEmpty { self.chain = [(self.files, -10.0)] }
        self.chain.append((files, time))
        while self.chain.count > 1, self.chain[1].at < time - 0.8 { self.chain.removeFirst() }
        self.files = files
        for file in files { _ = self.animation(for: file) }
    }

    private func animation(for file: TelegramMediaFile, showsPlaceholder: Bool = true) -> QrStudioPhasedAnimation {
        if let current = self.phasedAnimations[file.fileId.id] { return current }
        let isTemplate = file.isCustomTemplateEmoji
        let tint = isTemplate ? self.templateTintColor : nil
        let placeholderColor: PlatformColor? = !showsPlaceholder ? nil : (isTemplate ? (tint ?? .white).withAlphaComponent(0.3) : PlatformColor(white: 1.0, alpha: 0.12))
        let animation = QrStudioPhasedAnimation(context: self.context, file: file, pointSize: CGSize(width: Self.nodeSide * 1.4, height: Self.nodeSide * 1.4), tint: tint, placeholderColor: placeholderColor)
        animation.setPaused(!self.isVisible)
        self.phasedAnimations[file.fileId.id] = animation
        return animation
    }

    private func retintTemplates() {
        var known: [Int64: TelegramMediaFile] = [:]
        for file in self.chain.flatMap(\.files) + self.files { known[file.fileId.id] = file }
        let stale = self.phasedAnimations.filter(\.value.file.isCustomTemplateEmoji)
        guard !stale.isEmpty else { return }
        for (fileId, animation) in stale {
            for node in self.nodes.values where node.fileId == fileId { animation.detach(node.layer) }
            self.phasedAnimations.removeValue(forKey: fileId)
        }
        for node in self.nodes.values where node.isTemplate {
            guard let fileId = node.fileId, stale[fileId] != nil, let file = known[fileId] else { continue }
            self.animation(for: file, showsPlaceholder: false).attach(node.layer, group: node.group)
        }
    }

    func tick(time: Double, pan: QrStudioPan, drift: QrStudioDrift, tilt: SIMD2<Double>) {
        if self.isVisible { self.meshView.tick(time: time, pan: pan, drift: drift, tilt: tilt) }
        guard self.isVisible, !self.files.isEmpty, self.size.width > 0.0, self.size.height > 0.0 else { return }

        if let last = self.chain.last, time - last.at > 1.0 {
            self.chain = []
            let currentIds = Set(self.files.map(\.fileId.id))
            for node in self.nodes.values where node.fileId.map({ !currentIds.contains($0) }) ?? false {
                self.detach(node)
                node.fileId = nil
            }
            self.phasedAnimations = self.phasedAnimations.filter { currentIds.contains($0.key) }
        }

        let squeeze = QrStudioEdgeSqueeze(size: self.size)
        let cells = Self.lattice.cells(in: self.size, at: time, offset: pan.offset(at: time), margin: squeeze.margin, drift: drift, tilt: tilt)
        let since = time - self.bornAt
        let steps = self.chain.isEmpty ? [(files: self.files, at: -10.0)] : self.chain

        qrStudioNoActions {
            for node in self.nodes.values { node.isUsed = false }

            for cell in cells {
                let resting = Self.pose(cell, time: time)
                let (point, k) = squeeze.apply(resting.point)
                let alpha = squeeze.alpha(k), enter = QrStudioReveal.entrance(point, center: self.revealCenter, since: since)
                guard alpha > 0.0, enter > 0.01 else { continue }

                func pick(_ files: [TelegramMediaFile]) -> TelegramMediaFile? {
                    files.isEmpty ? nil : files[qrStudioEmojiIndex(r: cell.r, c: cell.c, count: files.count)]
                }
                var shown = pick(steps[0].files), grow = 1.0
                var shrinking: (file: TelegramMediaFile?, pop: Double)?
                for step in steps.dropFirst() {
                    let next = pick(step.files)
                    guard next?.fileId != shown?.fileId else { continue }
                    let local = QrStudioCurve.clamp01((time - step.at - cell.hash * 0.3) / 0.45)
                    let shrink = grow * max(0.0, 1.0 - local / 0.4)
                    shrinking = shrink > 0.01 ? (shown, shrink) : nil
                    shown = next
                    grow = local < 0.3 ? 0.0 : QrStudioCurve.backOut((local - 0.3) / 0.7)
                }
                let (file, pop) = grow <= 0.01 ? (shrinking.map { $0.file } ?? shown, shrinking?.pop ?? grow) : (shown, grow)

                let node = self.nodes[cell.key] ?? {
                    let n = self.reusableNodes.popLast() ?? QrStudioPatternNode()
                    self.nodesLayer.addSublayer(n.layer)
                    self.nodes[cell.key] = n
                    return n
                }()
                node.isUsed = true

                if node.fileId != file?.fileId.id {
                    self.detach(node)
                    node.fileId = file?.fileId.id
                    if let file {
                        node.group = qrStudioPhaseGroup(hash: cell.hash)
                        node.isTemplate = file.isCustomTemplateEmoji
                        self.animation(for: file).attach(node.layer, group: node.group)
                    }
                }
                let scale = resting.side * CGFloat(Double(k) * enter * pop)
                node.layer.position = point
                node.layer.opacity = Float(alpha)
                node.layer.setAffineTransform(qrStudioSpriteTransform(scale: scale, degrees: resting.degrees))
            }

            for (key, node) in self.nodes where !node.isUsed {
                self.detach(node)
                node.fileId = nil
                node.isTemplate = false
                node.layer.contents = nil
                node.layer.removeFromSuperlayer()
                self.reusableNodes.append(node)
                self.nodes.removeValue(forKey: key)
            }
        }
    }

    private func detach(_ node: QrStudioPatternNode) {
        for animation in self.phasedAnimations.values { animation.detach(node.layer) }
    }
}

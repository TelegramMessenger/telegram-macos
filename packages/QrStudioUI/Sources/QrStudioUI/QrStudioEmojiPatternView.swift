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

    func tick(time: Double, page: QrStudioPage) {
        if self.isVisible { self.meshView.tick(time: time, page: page) }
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

        let steps = self.chain.isEmpty ? [(files: self.files, at: -10.0)] : self.chain
        guard let sprites = page.sprites(size: self.size, revealCenter: self.revealCenter, time: time, bornAt: self.bornAt, sets: steps.map { ($0.at, $0.files.map(\.fileId.id)) }) else { return }

        qrStudioNoActions {
            for node in self.nodes.values { node.isUsed = false }

            for sprite in sprites {
                let file = sprite.kind == 2 ? steps[Int(sprite.set)].files[Int(sprite.index)] : nil
                let node = self.nodes[sprite.key] ?? {
                    let n = self.reusableNodes.popLast() ?? QrStudioPatternNode()
                    self.nodesLayer.addSublayer(n.layer)
                    self.nodes[sprite.key] = n
                    return n
                }()
                node.isUsed = true

                if node.fileId != file?.fileId.id {
                    self.detach(node)
                    node.fileId = file?.fileId.id
                    if let file {
                        node.group = Int(sprite.group)
                        node.isTemplate = file.isCustomTemplateEmoji
                        self.animation(for: file).attach(node.layer, group: node.group)
                    }
                }
                node.layer.position = CGPoint(x: sprite.x, y: sprite.y)
                node.layer.opacity = sprite.opacity
                node.layer.setAffineTransform(qrStudioSpriteTransform(scale: sprite.scale, degrees: sprite.degrees))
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

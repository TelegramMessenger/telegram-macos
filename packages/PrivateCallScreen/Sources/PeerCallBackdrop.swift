import AppKit
import CallVideoLayer
import MetalEngine
import LoomCore
import LoomUI
import TGUIKit

let colorSets_fallback = [
    [
        NSColor(0x568FD6),
        NSColor(0x626ED5),
        NSColor(0xA667D5),
        NSColor(0x7664DA)
    ],
    [
        NSColor(0xACBD65),
        NSColor(0x459F8D),
        NSColor(0x53A4D1),
        NSColor(0x3E917A)
    ],
    [
        NSColor(0xC0508D),
        NSColor(0xF09536),
        NSColor(0xCE5081),
        NSColor(0xFC7C4C)
    ],
    [
        NSColor(0x18222C),
        NSColor(0x1D2935),
        NSColor(0x22303E),
        NSColor(0x263646)
    ]
]

enum PeerCallBackdropMedia {
    static let background = "peerCall:background"
    static let blob = "peerCall:blob"

    static var isAvailable: Bool {
    #if arch(arm64)
        return true
    #else
        return false
    #endif
    }
}

#if arch(arm64)
final class PeerCallBackdrop {
    let background = CallBackgroundLayer()
    let blob = CallBlobsLayer()
    private let blobMask = CALayer()
    private weak var attachedBlob: PeerCallBlobHostedLayer?
    private var size: CGSize = .zero
    private var active = true
    private var blobVisible = true

    init() {
        let blobBounds = CGRect(origin: .zero, size: PeerCallBlobHostedLayer.blobSize)
        blob.masksToBounds = false
        blob.frame = blobBounds
        blobMask.frame = blobBounds
        blobMask.addSublayer(blob)
        background.blurredLayer.mask = blobMask
    }

    var hasBlob: Bool {
        blobVisible && attachedBlob != nil
    }

    func setBlobVisible(_ visible: Bool) {
        guard blobVisible != visible else { return }
        blobVisible = visible
        reapplyActive()
    }

    func update(stateIndex: Int, size: CGSize, animated: Bool) {
        background.update(stateIndex: stateIndex, isEnergySavingEnabled: false, transition: animated ? .animated(duration: 0.2, curve: .spring) : .immediate)
        guard self.size != size else {
            return
        }
        self.size = size
        background.renderSpec = RenderLayerSpec(size: RenderSize(width: Int(size.width), height: Int(size.height)), edgeInset: 0)
        background.blurredLayer.frame = CGRect(origin: .zero, size: size)
    }

    func setActive(_ active: Bool) {
        self.active = active
        reapplyActive()
    }

    func reapplyActive() {
        if background.isInHierarchy != active {
            background.isInHierarchy = active
        }
        let blobActive = active && hasBlob
        if blob.isInHierarchy != blobActive {
            blob.isInHierarchy = blobActive
        }
    }

    func setBlobScale(_ scale: CGFloat) {
        blob.transform = CATransform3DMakeScale(scale, scale, 1.0)
    }

    func backgroundHostedLayer() -> LoomHostedLayer {
        PeerCallBackgroundHostedLayer(backdrop: self)
    }

    func blobHostedLayer() -> LoomHostedLayer {
        let layer = PeerCallBlobHostedLayer(backdrop: self)
        attachedBlob = layer
        reapplyActive()
        return layer
    }

    fileprivate func detach(_ layer: PeerCallBlobHostedLayer) {
        if attachedBlob === layer {
            attachedBlob = nil
            reapplyActive()
        }
    }
}

final class PeerCallBackgroundHostedLayer: LoomHostedLayer {
    private let backdrop: PeerCallBackdrop

    init(backdrop: PeerCallBackdrop) {
        self.backdrop = backdrop
    }

    var layer: CALayer {
        backdrop.background
    }

    func hosted(in view: NSView?) {
        backdrop.reapplyActive()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        backdrop.reapplyActive()
    }
}

final class PeerCallBlobHostedLayer: LoomHostedLayer {
    static let blobSize = CGSize(width: 170, height: 170)

    private weak var backdrop: PeerCallBackdrop?
    let layer = CALayer()
    private let holder = CALayer()

    init(backdrop: PeerCallBackdrop) {
        self.backdrop = backdrop
        layer.masksToBounds = false
        holder.masksToBounds = false
        holder.addSublayer(backdrop.background.blurredLayer)
        layer.addSublayer(holder)
    }

    func hosted(in view: NSView?) {
        backdrop?.reapplyActive()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let blob = PeerCallBlobHostedLayer.blobSize
        holder.frame = CGRect(x: (size.width - blob.width) / 2, y: (size.height - blob.height) / 2, width: blob.width, height: blob.height)
    }

    deinit {
        backdrop?.detach(self)
    }
}
#endif

final class PeerCallAudioLevel {
    private var target: Float = 0
    private var level: Float = 0
    private var link: SharedDisplayLinkDriver.Link?
    private var isActive = true
    private var isBlobVisible = true
    private let drivesNativeBlob: () -> Bool
    private let setNativeScale: (CGFloat) -> Void
    private let setDrawnLevel: (Double) -> Void

    init(drivesNativeBlob: @escaping () -> Bool, setNativeScale: @escaping (CGFloat) -> Void, setDrawnLevel: @escaping (Double) -> Void) {
        self.drivesNativeBlob = drivesNativeBlob
        self.setNativeScale = setNativeScale
        self.setDrawnLevel = setDrawnLevel
    }

    func setActive(_ active: Bool) {
        isActive = active
        refreshLink()
    }

    func update(_ value: Float) {
        target = max(0, min(1, value))
        pushDrawnLevel()
        refreshLink()
    }

    func setBlobVisible(_ visible: Bool) {
        guard isBlobVisible != visible else { return }
        isBlobVisible = visible
        pushDrawnLevel()
    }

    private func pushDrawnLevel() {
        if isActive, isBlobVisible, !PeerCallBackdropMedia.isAvailable {
            setDrawnLevel(Double(target))
        }
    }

    func stop() {
        link = nil
    }

    func refresh() {
        refreshLink()
    }

    private func refreshLink() {
        let needsLink = isActive && drivesNativeBlob() && (target > 0.01 || level > 0.0)
        if needsLink {
            if link == nil {
                link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max) { [weak self] duration in
                    self?.step(duration)
                }
            }
        } else {
            link = nil
        }
    }

    private func step(_ duration: CGFloat) {
        let decay = Float(FrameStep.decay(0.8, duration))
        level = level * decay + target * (1 - decay)
        if level <= 0.01 {
            level = 0.0
        }
        let additionalScale = CGFloat(max(0.0, min(level, 5.0)) * 0.05)
        let amplification: CGFloat = 2.0
        setNativeScale(1.0 + additionalScale * amplification)
        if level == 0.0 && target <= 0.01 {
            link = nil
        }
    }
}

import Foundation
import PlatformServices
import TelegramCore

enum QrStudioBackdrop: Equatable {
    case color(QrStudioPalette)
    case emoji([TelegramMediaFile], palette: QrStudioPalette)
    case gift(QrStudioGift)

    var key: String {
        switch self {
        case let .color(palette): return "color-\(palette.name)"
        case let .emoji(_, palette): return "emoji-\(palette.name)"
        case let .gift(gift): return "gift-\(gift.id)"
        }
    }

    var signature: String {
        if case let .emoji(files, palette) = self {
            return "emoji-\(palette.name)-" + files.map { "\($0.fileId.id)" }.joined(separator: ",")
        }
        return self.key
    }

    static func ==(lhs: QrStudioBackdrop, rhs: QrStudioBackdrop) -> Bool { lhs.signature == rhs.signature }
}

let qrStudioRevealDiscImage = qrStudioInkImage("qr.reveal-disc", state: [:], size: CGSize(width: 128, height: 128))

final class QrStudioBackgroundStage {
    let layer = qrStudioMakeRootLayer(masksToBounds: true)
    private let compositor: () -> PlatformCompositor

    var makeContent: ((QrStudioBackdrop) -> QrStudioBackgroundContent)?
    var updateContent: ((QrStudioBackgroundContent, QrStudioBackdrop) -> Void)?

    private var stack = QrStudioStageStack<QrStudioBackgroundContent>()
    private var currentBackdrop: QrStudioBackdrop?
    private(set) var activeReveals = 0
    private var isVisible = true
    private var size = CGSize.zero

    var isRevealing: Bool { self.activeReveals > 0 }
    var wantsFullFrameRate: Bool { self.stack.layers.last?.item.wantsFullFrameRate ?? false }

    init(compositor: @escaping () -> PlatformCompositor = { Platform.current.compositor }) {
        self.compositor = compositor
    }

    func update(backdrop: QrStudioBackdrop, size: CGSize, revealCenter: CGPoint, animated: Bool) {
        self.size = size
        let compositor = self.compositor()
        let frame = CGRect(origin: CGPoint(x: 0, y: 0), size: size)
        compositor.batch(animated: false) {
            for entry in self.stack.layers { entry.item.layer.frame = frame }
        }
        for entry in self.stack.layers { entry.item.update(size: size, revealCenter: revealCenter) }

        guard let makeContent = self.makeContent else { return }
        if let currentBackdrop = self.currentBackdrop {
            if currentBackdrop.signature == backdrop.signature { return }
            if currentBackdrop.key == backdrop.key, let top = self.stack.layers.last {
                self.currentBackdrop = backdrop
                self.updateContent?(top.item, backdrop)
                return
            }
        }
        let isFirst = self.currentBackdrop == nil
        self.currentBackdrop = backdrop

        let content = makeContent(backdrop)
        compositor.batch(animated: false) {
            content.layer.frame = frame
            self.layer.addSublayer(content.layer)
        }
        content.update(size: size, revealCenter: revealCenter)
        content.setVisible(self.isVisible)
        let id = self.stack.push(content)

        if isFirst || !animated || size.width <= 0.0 || size.height <= 0.0 {
            self.revealCompleted(id: id)
            return
        }
        let reveal = QrStudioAppearanceReveal(center: revealCenter, size: size, startTime: QrStudioClock.uptime)
        content.beginReveal(at: QrStudioClock.now)
        self.runReveal(on: content, id: id, reveal: reveal, using: compositor)
    }

    func tick(time: Double, page: QrStudioPage) {
        page.frame(at: time, in: self.size)
        for entry in self.stack.layers { entry.item.tick(time: time, page: page) }
    }

    func forEachContent(_ f: (QrStudioBackgroundContent) -> Void) {
        for entry in self.stack.layers { f(entry.item) }
    }

    func setVisible(_ isVisible: Bool) {
        self.isVisible = isVisible
        for entry in self.stack.layers { entry.item.setVisible(isVisible) }
    }

    private func revealCompleted(id: Int) {
        for content in self.stack.revealCompleted(id: id) {
            content.setVisible(false)
            content.layer.removeFromSuperlayer()
        }
    }

    private func runReveal(on content: QrStudioBackgroundContent, id: Int, reveal: QrStudioAppearanceReveal, using compositor: PlatformCompositor) {
        self.activeReveals += 1
        qrStudioInstallTransition(using: compositor, install: {
            reveal.install(over: content)
        }, completion: { [weak self, weak viewLayer = content.layer, weak ring = reveal.ring] in
            viewLayer?.mask = nil
            ring?.removeFromSuperlayer()
            guard let self else { return }
            self.activeReveals -= 1
            self.revealCompleted(id: id)
        })
    }
}

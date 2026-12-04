import Cocoa
import Foundation
import InlineStickerLayer
import LoomCore
import LoomUI
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils
import TGUIKit

enum StickersCarouselGeometry {
    static let itemSize = CGSize(width: 220.0, height: 220.0)

    struct Item {
        let frame: CGRect
        let scale: CGFloat
        let opacity: Float
    }

    static func index(position: CGFloat, count: Int) -> Int {
        guard count > 0 else {
            return 0
        }
        let delta = 1.0 / CGFloat(count)
        return max(0, Int(round(position / delta)) % count)
    }

    static func item(at index: Int, count: Int, position: CGFloat, size: CGSize) -> Item {
        let delta = 1.0 / CGFloat(max(1, count))
        let areaSize = CGSize(width: floor(size.width * 4.0), height: size.height * 2.2)
        var angle = CGFloat(index) * delta * CGFloat.pi * 2.0 - position * CGFloat.pi * 2.0
        if angle < 0.0 {
            angle = CGFloat.pi * 2.0 + angle
        }
        if angle > CGFloat.pi * 2.0 {
            angle = angle - CGFloat.pi * 2.0
        }
        let relativeAngle = angle > CGFloat.pi ? (2.0 * CGFloat.pi - angle) * -1.0 : angle
        let distance = abs(relativeAngle)
        let origin = CGPoint(x: -size.width - 0.5 * itemSize.width - 30.0 + cos(angle) * areaSize.width * 0.5 - itemSize.width * 0.5, y: size.height * 0.5 + sin(angle) * areaSize.height * 0.5 - itemSize.height * 0.5)
        return Item(frame: CGRect(origin: origin, size: itemSize), scale: 1.0 - distance * 0.75, opacity: Float(1.0 - distance * 0.6))
    }
}

final class StickersCarouselLayer: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let stickers: [TelegramMediaFile]
    private weak var view: NSView?
    private var entries: [Int: (container: CALayer, sticker: InlineStickerItemLayer)] = [:]
    private var playable = false

    var playsMedia: Bool { true }

    init(account: Account, stickers: [TelegramMediaFile]) {
        self.account = account
        self.stickers = stickers
        layer.masksToBounds = true
    }

    func hosted(in view: NSView?) {
        self.view = view
        for entry in entries.values {
            entry.sticker.superview = view
        }
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        for entry in entries.values {
            entry.sticker.isPlayable = playable
        }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0 else {
            return
        }
        let area = CGRect(origin: .zero, size: size)
        let position = CGFloat(element.style.value)
        for i in 0 ..< stickers.count {
            let item = StickersCarouselGeometry.item(at: i, count: stickers.count, position: position, size: size)
            guard item.frame.intersects(area) else {
                if let entry = entries[i] {
                    entry.container.removeFromSuperlayer()
                    entries[i] = nil
                }
                continue
            }
            let entry: (container: CALayer, sticker: InlineStickerItemLayer)
            if let current = entries[i] {
                entry = current
            } else {
                let container = CALayer()
                container.bounds = CGRect(origin: .zero, size: StickersCarouselGeometry.itemSize)
                let sticker = InlineStickerItemLayer(account: account, file: stickers[i], size: StickersCarouselGeometry.itemSize, playPolicy: .loop, shimmerColor: .init(color: .clear, circle: false))
                sticker.superview = view
                sticker.isPlayable = playable
                sticker.frame = CGRect(origin: .zero, size: StickersCarouselGeometry.itemSize)
                container.addSublayer(sticker)
                layer.addSublayer(container)
                entry = (container, sticker)
                entries[i] = entry
            }
            entry.container.position = CGPoint(x: item.frame.midX, y: item.frame.midY)
            entry.container.transform = CATransform3DMakeScale(item.scale, item.scale, 1.0)
            entry.container.opacity = item.opacity
        }
    }
}

final class StickersCarouselEffectsControl: LoomNativeControl {
    private let effects: StickersCarouselEffectsView

    var view: NSView { effects }
    var followsAncestorMotion: Bool { true }

    init(context: any AccountContextProtocol, stickers: [TelegramMediaFile]) {
        effects = StickersCarouselEffectsView(context: context, stickers: stickers)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        effects.update(position: CGFloat(element.style.value))
    }
}

private final class StickersCarouselEffectsView: NSView {
    private let context: any AccountContextProtocol
    private let stickers: [TelegramMediaFile]
    private var position: CGFloat = 0.0
    private var currentIndex: Int = 0
    private var started = false
    private var fetches: [Int: MetaDisposable] = [:]

    init(context: any AccountContextProtocol, stickers: [TelegramMediaFile]) {
        self.context = context
        self.stickers = stickers
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        for fetch in fetches.values {
            fetch.dispose()
        }
    }

    override var isFlipped: Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func isAccessibilityElement() -> Bool {
        return false
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        startIfNeeded()
    }

    override func layout() {
        super.layout()
        startIfNeeded()
        updateLayout()
    }

    func update(position: CGFloat) {
        self.position = position
        guard started else {
            startIfNeeded()
            return
        }
        let index = StickersCarouselGeometry.index(position: position, count: stickers.count)
        if index != currentIndex {
            currentIndex = index
            addEffect(to: index)
        }
        updateLayout()
    }

    private func startIfNeeded() {
        guard !started, window != nil, !stickers.isEmpty, bounds.width > 0, bounds.height > 0 else {
            return
        }
        started = true
        currentIndex = StickersCarouselGeometry.index(position: position, count: stickers.count)
        addEffect(to: currentIndex)
    }

    private func addEffect(to index: Int) {
        let file = stickers[index]
        guard let effect = file.premiumEffect else {
            return
        }
        let animationSize = NSMakeSize(StickersCarouselGeometry.itemSize.width * 1.3, StickersCarouselGeometry.itemSize.height * 1.3)
        let signal: Signal<LottieAnimation?, NoError> = context.account.postbox.mediaBox.resourceData(effect.resource) |> filter { $0.complete } |> take(1) |> map { data in
            if data.complete, let data = data.read() {
                return LottieAnimation(compressed: data, key: .init(key: .bundle("_prem_effect_\(file.fileId.id)"), size: animationSize, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd)
            } else {
                return nil
            }
        }
        |> deliverOnMainQueue
        fetches[index]?.dispose()
        let fetch = MetaDisposable()
        fetches[index] = fetch
        fetch.set(signal.start(next: { [weak self] animation in
            self?.fetches[index] = nil
            if let animation = animation {
                self?.addAnimationEffect(animation, index: index)
            }
        }))
    }

    private func addAnimationEffect(_ animation: LottieAnimation, index: Int) {
        let animationSize = NSMakeSize(StickersCarouselGeometry.itemSize.width * 1.3, StickersCarouselGeometry.itemSize.height * 1.3)
        animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak self] in
            self?.removeAnimationEffects(for: index)
        }, {})
        let view = EmojiAnimationEffectView(animation: .builtin(animation), animationSize: animationSize, animationPoint: .zero, frameRect: bounds)
        view.index = index
        addSubview(view)
        updateLayout()
    }

    private func removeAnimationEffects(for index: Int) {
        for view in subviews {
            if let view = view as? EmojiAnimationEffectView, view.index == index {
                view.removeFromSuperview()
            }
        }
    }

    private func updateLayout() {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else {
            return
        }
        let effects = subviews.compactMap { $0 as? EmojiAnimationEffectView }
        guard !effects.isEmpty else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        let area = CGRect(origin: .zero, size: size)
        for view in effects {
            guard let index = view.index, index < stickers.count else {
                continue
            }
            let item = StickersCarouselGeometry.item(at: index, count: stickers.count, position: position, size: size)
            guard item.frame.intersects(area) else {
                fetches[index]?.dispose()
                fetches[index] = nil
                removeAnimationEffects(for: index)
                continue
            }
            view.frame = NSMakeRect(item.frame.midX - view.frame.width / 2, item.frame.midY - view.frame.height / 2, view.frame.width, view.frame.height)
            var transform = CATransform3DIdentity
            transform = CATransform3DTranslate(transform, view.frame.width / 2, view.frame.height / 2, 0)
            transform = CATransform3DScale(transform, item.scale, item.scale, 1)
            transform = CATransform3DTranslate(transform, -(view.frame.width / 2), -(view.frame.height / 2), 0)
            view.layer?.transform = transform
        }
    }
}

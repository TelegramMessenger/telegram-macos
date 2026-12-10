import AppKit
import LoomCore
import LoomUI
import SceneEffects
import TelegramContext
import TelegramTheme
import LoomNative
import TGUIKit

private protocol StarsSceneStar: AnyObject {
    func showStar()
    func hideStar()
}

extension GoldenStarSceneView: StarsSceneStar {}
extension PremiumStarSceneView: StarsSceneStar {}

final class StarsSceneView: NSView, LoomNativeControl {
    enum Scene {
        case goldenStar
        case premiumStar
        case diamond
    }

    enum Star {
        case shown
        case hidden
        case byValue
    }

    enum Background {
        case clear
        case list
        case token(String)
    }

    enum Placement {
        case fit
        case stretch
        case anchored(CGSize)
        case centered(CGSize)
    }

    private let kind: Scene
    private let star: Star
    private let sceneBackground: Background
    private let placement: Placement
    private let interactive: Bool
    private weak var fallbackContext: (any AccountContextProtocol)?
    private var scene: NSView?
    private var setSceneBackground: ((NSColor) -> Void)?
    private var appliedStar: Bool?
    private var appliedBackground: NSColor?
    private var lastTheme: LoomTheme?
    private var lastValue: Bool?

    var view: NSView { self }

    override var isFlipped: Bool { true }

    init(
        scene kind: Scene,
        star: Star = .shown,
        background: Background,
        placement: Placement,
        interactive: Bool,
        size: CGSize,
        fallbackContext: (any AccountContextProtocol)? = nil
    ) {
        self.kind = kind
        self.star = star
        self.sceneBackground = background
        self.placement = placement
        self.interactive = interactive
        self.fallbackContext = fallbackContext
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.isOpaque = false
        mountScene()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        interactive ? super.hitTest(point) : nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeScene()
    }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        isHidden = element.style.opacity == 0
        lastTheme = loomTheme
        lastValue = element.style.value > 0
        applyBackground(loomTheme)
        applyConfiguredStar()
    }

    private func sceneFrame() -> CGRect? {
        switch placement {
        case .fit:
            guard bounds.width > 0, bounds.height > 0 else { return nil }
            return bounds
        case .stretch:
            return bounds
        case let .anchored(size):
            return CGRect(origin: .zero, size: size)
        case let .centered(size):
            return CGRect(origin: centeredOrigin(for: size), size: size)
        }
    }

    private func centeredOrigin(for size: CGSize) -> CGPoint {
        CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded())
    }

    private func mountScene() {
        guard let frame = sceneFrame() else { return }
        scene?.removeFromSuperview()
        scene = nil
        setSceneBackground = nil
        appliedStar = nil
        appliedBackground = nil
        let origin = CGRect(origin: .zero, size: frame.size)
        let mounted: NSView
        let applyBg: (NSColor) -> Void
        let updateLayout: (CGSize, ContainedViewLayoutTransition) -> Void
        switch kind {
        case .goldenStar:
            let view = GoldenStarSceneView(frame: origin)
            mounted = view
            applyBg = { [weak view] in view?.sceneBackground = $0 }
            updateLayout = { [weak view] in view?.updateLayout(size: $0, transition: $1) }
        case .premiumStar:
            let view = PremiumStarSceneView(frame: origin)
            mounted = view
            applyBg = { [weak view] in view?.sceneBackground = $0 }
            updateLayout = { [weak view] in view?.updateLayout(size: $0, transition: $1) }
        case .diamond:
            guard let built = StarsHooks.installed?.makePremiumDiamondSceneView(origin, fallbackContext) else { return }
            mounted = built.view
            applyBg = built.setBackground
            updateLayout = built.updateLayout
        }
        if case .centered = placement {
            updateLayout(frame.size, .immediate)
        }
        mounted.layer?.isOpaque = false
        mounted.setFrameOrigin(frame.origin)
        addSubview(mounted)
        scene = mounted
        setSceneBackground = applyBg
        applyConfiguredStar()
        applyBackground(lastTheme)
    }

    private func applyConfiguredStar() {
        switch star {
        case .shown:
            applyStar(true)
        case .hidden:
            applyStar(false)
        case .byValue:
            if let lastValue {
                applyStar(lastValue)
            }
        }
    }

    private func placeScene() {
        guard let frame = sceneFrame() else { return }
        switch placement {
        case .fit:
            if scene?.frame.size != frame.size {
                mountScene()
            }
        case .stretch:
            scene?.frame = frame
        case .anchored:
            break
        case let .centered(size):
            scene?.setFrameOrigin(centeredOrigin(for: size))
        }
    }

    private func applyStar(_ shown: Bool) {
        guard shown != appliedStar, let toggle = scene as? StarsSceneStar else { return }
        appliedStar = shown
        if shown {
            toggle.showStar()
        } else {
            toggle.hideStar()
        }
    }

    private func applyBackground(_ loomTheme: LoomTheme?) {
        let color: NSColor
        switch sceneBackground {
        case .clear:
            return
        case .list:
            color = theme.colors.listBackground
        case let .token(name):
            guard let resolved = loomTheme?.colors[name].flatMap(NSColor.init(cgColor:)) else { return }
            color = resolved
        }
        guard let setSceneBackground, appliedBackground != color else { return }
        appliedBackground = color
        setSceneBackground(color)
    }
}

extension StarsSceneView {
    static func hiddenStar(size: CGSize) -> StarsSceneView {
        StarsSceneView(scene: .goldenStar, star: .hidden, background: .list, placement: .fit, interactive: false, size: size)
    }

    static func giftStar(size: CGSize) -> StarsSceneView {
        StarsSceneView(scene: .goldenStar, star: .hidden, background: .list, placement: .centered(CGSize(width: 340, height: 180)), interactive: false, size: size)
    }

    static func premiumGift(size: CGSize) -> StarsSceneView {
        StarsSceneView(scene: .premiumStar, star: .byValue, background: .clear, placement: .centered(CGSize(width: 340, height: 180)), interactive: false, size: size)
    }
}

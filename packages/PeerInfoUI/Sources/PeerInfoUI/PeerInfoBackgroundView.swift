import Cocoa
import TGUIKit

public final class PeerInfoBackgroundView: View {
    private let backgroundGradientLayer: SimpleGradientLayer = SimpleGradientLayer()
    public let avatarBackgroundGradientLayer: SimpleGradientLayer = SimpleGradientLayer()

    public var offset: CGFloat = 0
    public var usesProfileGradient = false {
        didSet {
            if usesProfileGradient != oldValue {
                updateGradient()
                needsLayout = true
            }
        }
    }
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.backgroundGradientLayer.anchorPoint = .zero
        self.avatarBackgroundGradientLayer.anchorPoint = .zero
        self.layer?.addSublayer(backgroundGradientLayer)
        self.layer?.addSublayer(avatarBackgroundGradientLayer)

        let baseAvatarGradientAlpha: CGFloat = 0.2
        let numSteps = 6
        self.avatarBackgroundGradientLayer.colors = (0 ..< numSteps).map { i in
            let step: CGFloat = 1.0 - CGFloat(i) / CGFloat(numSteps - 1)
            return NSColor.white.withAlphaComponent(baseAvatarGradientAlpha * pow(step, 2.0)).cgColor
        }
        self.avatarBackgroundGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.avatarBackgroundGradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.avatarBackgroundGradientLayer.type = .radial

        self.backgroundGradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
        self.backgroundGradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        self.backgroundGradientLayer.type = .radial

    }

    public override var isFlipped: Bool {
        return false
    }

    public var gradient: [NSColor] = [] {
        didSet {
            updateGradient()
        }
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var profileStops: (top: NSColor, middle: NSColor, edge: NSColor) {
        let clear = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
        let center = gradient.first?.usingColorSpace(.sRGB) ?? clear
        let edge = gradient.last?.usingColorSpace(.sRGB) ?? center
        let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: center.alphaComponent)
        let top = center.interpolateTo(black, fraction: 0.085) ?? center
        let middle = top.interpolateTo(edge, fraction: 0.75) ?? edge
        return (top, middle, edge)
    }

    public func profileGradientColor(at y: CGFloat) -> NSColor {
        let stops = profileStops
        if y <= 306 {
            return stops.top.interpolateTo(stops.middle, fraction: max(0, y) / 306) ?? stops.top
        }
        return stops.middle.interpolateTo(stops.edge, fraction: min(1, (y - 306) / 131)) ?? stops.edge
    }

    private func updateGradient() {
        if usesProfileGradient {
            let stops = profileStops
            backgroundGradientLayer.colors = [stops.top.cgColor, stops.middle.cgColor, stops.edge.cgColor]
            backgroundGradientLayer.locations = [0, NSNumber(value: 306.0 / 437.0), 1]
            backgroundGradientLayer.type = .axial
            avatarBackgroundGradientLayer.isHidden = true
            self.backgroundColor = stops.edge
        } else {
            backgroundGradientLayer.colors = gradient.map { $0.cgColor }
            backgroundGradientLayer.locations = nil
            backgroundGradientLayer.type = .radial
            avatarBackgroundGradientLayer.isHidden = (gradient.first?.alphaComponent ?? 0) == 0
            self.backgroundColor = .clear
        }
    }

    public override func layout() {
        super.layout()
        self.updateLayout(size: frame.size, transition: .immediate)
    }
    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(layer: avatarBackgroundGradientLayer, frame: size.bounds.focus(NSMakeSize(300, 300)).offsetBy(dx: 0, dy: offset))
        let frame = usesProfileGradient ? CGRect(x: 0, y: size.height - 437, width: size.width, height: 437) : size.bounds
        transition.updateFrame(layer: backgroundGradientLayer, frame: frame)
    }
}

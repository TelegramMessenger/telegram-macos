import QuartzCore
import LoomAppKit; import FoundationUtils
import LoomCore

public struct ChatInputDocumentMotion: Equatable {
    public var duration: Double
    public var curve: String

    public var isAnimated: Bool { duration > 0 }

    public static let immediate = ChatInputDocumentMotion(duration: 0, curve: "easeOut")
    static let fieldSpring = ChatInputDocumentMotion(duration: 0.5, curve: "cubic-bezier(0.35, 1.35, 0.5, 1)")

    public init(duration: Double, curve: String) {
        self.duration = duration
        self.curve = curve
    }

    public init(_ transition: ContainedViewLayoutTransition) {
        switch transition {
        case .immediate: self = .immediate
        case let .animated(duration, curve):
            self.init(duration: duration, curve: curve == .spring ? "cubic-bezier(0.5, 1.133333, 1, 1)" : curve.loomMotionCurve)
        }
    }

    var record: Value { ["duration": .double(duration), "curve": .string(curve)] }
}

enum ChatInputDocumentGeometry {
    static func dropStaleMoves(_ layer: CALayer) {
        if let move = layer.animation(forKey: "position") as? CABasicAnimation, !move.isAdditive,
           let to = (move.toValue as? NSValue)?.pointValue, to != layer.position {
            layer.removeAnimation(forKey: "position")
        }
        if let resize = layer.animation(forKey: "bounds") as? CABasicAnimation, !resize.isAdditive,
           let to = (resize.toValue as? NSValue)?.rectValue, to.size != layer.bounds.size {
            layer.removeAnimation(forKey: "bounds")
        }
        if let resize = layer.animation(forKey: "bounds.size.height") as? CABasicAnimation, !resize.isAdditive,
           let to = resize.toValue as? NSNumber, CGFloat(to.doubleValue) != layer.bounds.height {
            layer.removeAnimation(forKey: "bounds.size.height")
        }
    }
}

struct ChatInputDocumentPlacement: Equatable {
    let frame: NSRect
    var fields: LoomRecord
    var hidden: Bool { fields["hidden"]?.isTruthy == true }
    var radius: CGFloat { fields["radius"]?.asDouble ?? 0 }
    var start: NSRect? {
        get { ChatInputRootPlanner.rect(fields["start"]) }
        set { fields["start"] = newValue.map(ChatInputRootPlanner.rectValue) ?? .null }
    }

    init?(_ value: Value) {
        guard case let .record(fields) = value, let frame = ChatInputRootPlanner.rect(fields["frame"]) else { return nil }
        self.frame = frame
        self.fields = fields
    }

    init(frame: NSRect, style: LoomRecord = [:]) {
        self.frame = frame
        fields = style.merging(["frame": ChatInputRootPlanner.rectValue(frame)])
    }
}

enum ChatInputDocumentLayout {
    static func container(_ rect: NSRect, height: CGFloat) -> NSRect {
        NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}

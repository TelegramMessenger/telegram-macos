import AppKit

public protocol GlassEffectContainer: AnyObject {
    var spacing: CGFloat { get set }
    var contentView: NSView? { get set }
}

public class GlassContentView: NSView {
    var flip = true
    public override var isFlipped: Bool { flip }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    public required init?(coder: NSCoder) { fatalError() }
}

@available(macOS 26.0, *)
extension NSGlassEffectContainerView: GlassEffectContainer {}

@available(macOS 26.0, *)
final class FlippedGlassEffectContainerView: NSGlassEffectContainerView {

    private let _flipped: Bool

    init(frame frameRect: NSRect, flipped: Bool = true) {
        self._flipped = flipped
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.spacing = 5
        GlassLayoutEngineHost.hostOwnEngine(self)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        return _flipped
    }

    override func layout() {
        updateConstraintsForSubtreeIfNeeded()
        super.layout()
    }
}

final class LegacyGlassEffectContainerView: GlassContentView, GlassEffectContainer {

    var spacing: CGFloat = 0

    var contentView: NSView? {
        didSet {
            if oldValue !== contentView {
                oldValue?.removeFromSuperview()
            }
            if let cv = contentView, cv.superview !== self {
                addSubview(cv)
            }
        }
    }

    init(frame frameRect: NSRect, flipped: Bool) {
        super.init(frame: frameRect)
        self.flip = flipped
        self.layer?.masksToBounds = false
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
}

func makeGlassEffectContainer(enabled: Bool, frame: NSRect, flipped: Bool = true, spacing: CGFloat = 5) -> NSView & GlassEffectContainer {
    let container: NSView & GlassEffectContainer
    if #available(macOS 26.0, *), enabled {
        container = FlippedGlassEffectContainerView(frame: frame, flipped: flipped)
    } else {
        container = LegacyGlassEffectContainerView(frame: frame, flipped: flipped)
    }
    container.spacing = spacing
    return container
}

import AppKit

public let morphAllCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

public protocol MorphCornerProviding: AnyObject {
    var morphCornerRadius: CGFloat { get }
    var morphCorners: CACornerMask { get }
}

public extension MorphCornerProviding {
    var morphCorners: CACornerMask {
        return morphAllCorners
    }
}

public protocol MorphHoldObserving: AnyObject {
    func morphHoldDidChange(_ isHeld: Bool)
}

public protocol MorphLiveLandingSource: AnyObject {
    var morphLandingLayer: CALayer? { get }
}

// The control's effective visual corner radius and rounded-corner set for the morph: the largest corner
// radius on the control or any control-sized descendant (a circular glass background, a masked row
// container, …), clamped to a full circle, with the corner mask from that same source. A genuinely square
// control reads 0 with all four corners, so every all-four source keeps the uniform-radius morph path.
public func morphControlShape(_ view: NSView) -> (radius: CGFloat, corners: CACornerMask) {
    let circle = min(view.bounds.width, view.bounds.height) / 2
    guard circle > 0 else {
        return (0, morphAllCorners)
    }
    let threshold = min(view.bounds.width, view.bounds.height) * 0.7
    func scan(_ v: NSView) -> (CGFloat, CACornerMask) {
        if let glass = v as? LiquidGlassView {
            return (max(0, min(glass.cornerRadius, min(glass.bounds.width, glass.bounds.height) / 2)), morphAllCorners)
        }
        if let provider = v as? MorphCornerProviding {
            return (provider.morphCornerRadius, provider.morphCorners)
        }
        var radius = v.layer?.cornerRadius ?? 0
        var corners = morphAllCorners
        for sub in v.subviews where min(sub.bounds.width, sub.bounds.height) >= threshold {
            let hit = scan(sub)
            if hit.0 > radius {
                radius = hit.0
                corners = hit.1
            }
        }
        return (radius, corners)
    }
    let hit = scan(view)
    return (min(circle, hit.0), hit.1)
}

// A one-shot source for morphing a modal out of the context-menu item that triggered it. A menu item has no
// persistent control (the menu dismisses before/with the modal), so `LoomAppMenu.onPick` registers the
// clicked item's on-screen snapshot + rect just before running its action; a modal opened right after (no
// explicit morphSource) consumes it for an OPEN-ONLY morph, then closes normally (nothing to morph back to).
public enum ModalMorphContextSource {
    public struct Snapshot {
        public let image: CGImage
        public let screenRect: CGRect
    }

    public private(set) static var current: (() -> NSView?)?

    public static func withSource<Result>(_ source: (() -> NSView?)?, perform action: () throws -> Result) rethrows -> Result {
        let previous = current
        current = source
        defer { current = previous }
        return try action()
    }

    private static var pendingImage: CGImage?
    private static var pendingScreenRect: CGRect = .zero
    private static var pendingTime: CFAbsoluteTime = 0
    private static var generation: Int = 0
    // The modal must open in the same run of events as the click; a stale source is never used.
    private static let maxAge: CFAbsoluteTime = 0.4

    public static func register(image: CGImage, screenRect: CGRect) {
        pendingImage = image
        pendingScreenRect = screenRect
        pendingTime = CFAbsoluteTimeGetCurrent()
        generation += 1
        let gen = generation
        // Don't keep the snapshot in memory past its window: if nothing consumes it, drop it. A newer
        // register (generation bump) or a consume (nils the image) makes this a harmless no-op.
        DispatchQueue.main.asyncAfter(deadline: .now() + maxAge + 0.05) {
            if generation == gen {
                pendingImage = nil
            }
        }
    }
    public static func clear() {
        pendingImage = nil
    }

    public static func captureSnapshot() -> Snapshot? {
        guard let pending = consume() else {
            return nil
        }
        return Snapshot(image: pending.image, screenRect: pending.screenRect)
    }

    public static func consume() -> (image: CGImage, screenRect: CGRect)? {
        defer { pendingImage = nil }
        guard let image = pendingImage, CFAbsoluteTimeGetCurrent() - pendingTime < maxAge, pendingScreenRect.width >= 1, pendingScreenRect.height >= 1 else {
            return nil
        }
        return (image, pendingScreenRect)
    }

    // The persistent control a context menu is anchored to (a glass/action button, e.g. the "…" more
    // button in a modal header). A modal opened from one of that menu's items morphs FROM this button and
    // back to it — a LIVE source (open + close), unlike the transient menu-item snapshot above. Registered
    // when the menu opens, cleared when it closes, consumed by the first `showModal` that has no explicit
    // morphSource (the menu's item handler).
    private static weak var pendingOwner: NSView?
    private static var pendingOwnerTime: CFAbsoluteTime = 0
    private static let ownerMaxAge: CFAbsoluteTime = 60

    public static func registerOwner(_ view: NSView) {
        guard view is Control, !viewIsInsideTableRow(view) else {
            pendingOwner = nil
            return
        }
        pendingOwner = view
        pendingOwnerTime = CFAbsoluteTimeGetCurrent()
    }
    private static func viewIsInsideTableRow(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current {
            if candidate is NativeAccessibilityRow {
                return true
            }
            current = candidate.superview
        }
        return false
    }
    public static func clearOwner(_ view: NSView) {
        if pendingOwner === view {
            pendingOwner = nil
        }
    }
    public static func consumeOwner() -> NSView? {
        defer { pendingOwner = nil }
        guard let view = pendingOwner, CFAbsoluteTimeGetCurrent() - pendingOwnerTime < ownerMaxAge,
              view.window != nil, view.bounds.width >= 1, view.bounds.height >= 1 else {
            return nil
        }
        return view
    }
}

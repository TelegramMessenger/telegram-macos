import AppKit
import ColorPalette
import LoomUI
import TGUIKit

final class LabHostedGlass: LoomHostedGlass {
    let glass: LiquidGlassView
    private weak var appliedTheme: PresentationTheme?
    var view: NSView { glass }

    init(_ spec: LoomGlassSpec) {
        let force: LiquidGlassAppearance? = spec.appearance == "dark" ? .forceDark : spec.appearance == "light" ? .forceLight : nil
        glass = LiquidGlassView(frame: .zero, cornerRadius: spec.radius, hasShadow: spec.shadow, hasBorder: spec.border, tintAlpha: spec.tintAlpha, forceAppearance: force, customTint: spec.tint.flatMap { NSColor(cgColor: $0) })
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
        update(spec, size: size, transition: transition, layout: .standalone)
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
        glass.cornerRadius = spec.radius
        glass.hasShadow = spec.shadow
        glass.hasBorder = spec.border
        glass.tintAlpha = spec.tintAlpha
        glass.customTint = spec.tint.flatMap { NSColor(cgColor: $0) }
        if appliedTheme !== presentation {
            appliedTheme = presentation
            glass.updateLocalizationAndTheme(theme: presentation)
        }
        guard layout != .deferred else { return }
        if layout == .grouped {
            glass.updateLayout(size: size, transition: .immediate)
            return
        }
        let frame = CGRect(origin: .zero, size: size)
        guard let transition else {
            glass.frame = frame
            glass.updateLayout(size: size, transition: .immediate)
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = transition.duration
            ctx.timingFunction = transition.timingFunction
            ctx.allowsImplicitAnimation = true
            glass.frame = frame
            glass.updateLayout(size: size, transition: .immediate)
        }
    }
}

final class LabGlassGroup: LoomHostedGlassGroup {
    private let container: GlassContainerView
    var view: NSView { container }

    init(spacing: CGFloat) {
        container = GlassContainerView(frame: .zero, flipped: true, spacing: spacing)
    }

    func add(_ glass: LoomHostedGlass) {
        guard let member = glass as? LabHostedGlass else { return }
        container.addGhost(member.glass)
    }

    func remove(_ glass: LoomHostedGlass) {
        guard let member = glass as? LabHostedGlass else { return }
        container.removeGhost(member.glass)
        let effect: NSView = member.glass.effectView
        if effect.superview !== member.glass { member.glass.addSubview(effect, positioned: .below, relativeTo: nil) }
        effect.frame = member.glass.bounds
    }

    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
        guard let members = glasses as? [LabHostedGlass] else { return false }
        return container.setGhostOrder(members.map(\.glass))
    }

    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
        guard let member = glass as? LabHostedGlass else { return [] }
        container.setGhostFrame(member.glass, frame: frame, duration: transition?.duration ?? 0, timingFunction: transition?.timingFunction)
        let effect: NSView = member.glass.effectView
        return [(effect.superview === member.glass ? member.glass : effect).layer].compactMap { $0 }
    }

    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
        guard let member = glass as? LabHostedGlass else { return }
        container.setGhostTransform(member.glass, transform: transform, spring: spring.map {
            GlassTouchEffect.SpringParameters(mass: $0.mass, stiffness: $0.stiffness, damping: $0.damping, initialVelocity: 0)
        })
    }

    func layout(size: CGSize) {
        container.updateLayout(size: size, transition: .immediate)
    }
}

enum LabGlass {
    static func theme(_ env: LabEnv) -> PresentationTheme {
        let t = PresentationTheme(colors: env.palette, search: presentation.search, inputTheme: presentation.inputTheme)
        updateTheme(t)
        return t
    }

    static var cloned: Bool { getenv("LAB_CLONED_GLASS") != nil }

    static func install(_ context: inout LoomUIContext, env: LabEnv) {
        guard !cloned else { return }
        context.makeGlass = { spec in
            if presentation.colors !== env.palette { _ = theme(env) }
            return LabHostedGlass(spec)
        }
        context.makeGlassGroup = { LabGlassGroup(spacing: $0) }
    }
}

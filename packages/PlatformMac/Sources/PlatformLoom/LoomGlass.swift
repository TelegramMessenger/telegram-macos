import AppKit
import LoomGlassHosting
import PlatformMac

public protocol PlatformSurfacePalette: AnyObject {
    var background: NSColor { get }
    var appearance: NSAppearance { get }
    var isDark: Bool { get }
    var lightBackground: NSColor { get }
    var darkBackground: NSColor { get }
    var usesPlainMaterial: Bool { get }
}

public extension PlatformGlassFactory {
    func loomSurface(_ spec: LoomGlassSpec, palette: @escaping () -> PlatformSurfacePalette) -> LoomHostedGlass? {
        LoomLiquidGlass(self, spec: spec, palette: palette)
    }

    func loomGroup(spacing: CGFloat) -> LoomHostedGlassGroup? {
        LoomLiquidGlassGroup(self, spacing: spacing)
    }

    func surface(palette: PlatformSurfacePalette, frame: CGRect, cornerRadius: CGFloat = 16, hasShadow: Bool = true,
                 hasBorder: Bool = true, tintAlpha: CGFloat = 0.3, forceAppearance: PlatformGlassAppearance? = nil,
                 customTint: NSColor? = nil, forceBlur: Bool = false) -> MacGlassSurface {
        let style = PlatformGlassStyle(palette, cornerRadius, hasShadow, hasBorder, tintAlpha, forceAppearance, customTint?.cgColor, forceBlur)
        guard let surface = makeSurface(style) as? MacGlassSurface else { preconditionFailure("Missing macOS surface provider") }
        surface.frame = frame
        surface.updateLayout(size: frame.size, transition: .immediate)
        return surface
    }

    func group(frame: CGRect, flipped: Bool = true, spacing: CGFloat = 5) -> MacGlassGroup {
        guard let group = makeGroup(flipped: flipped, spacing: spacing) as? MacGlassGroup else { preconditionFailure("Missing macOS group provider") }
        group.frame = frame
        group.layout(size: frame.size)
        return group
    }
}

private extension PlatformGlassStyle {
    init(_ palette: PlatformSurfacePalette, _ radius: CGFloat, _ shadow: Bool, _ border: Bool, _ alpha: CGFloat,
         _ force: PlatformGlassAppearance?, _ tint: CGColor?, _ blur: Bool) {
        let background = force == .forceDark ? palette.darkBackground : force == .forceLight ? palette.lightBackground : palette.background
        self.init(cornerRadius: radius, hasShadow: shadow, hasBorder: border, tintAlpha: alpha,
                  forceAppearance: force, customTint: tint.flatMap(PlatformGlassColor.init), forceBlur: blur, background: PlatformGlassColor(background.cgColor) ?? PlatformGlassColor(red: 0, green: 0, blue: 0, alpha: 0),
                  dark: palette.appearance.glassAppearance == .forceDark, darkBorder: palette.isDark)
    }

    init(_ spec: LoomGlassSpec, palette: PlatformSurfacePalette) {
        let force: PlatformGlassAppearance? = spec.appearance == "dark" ? .forceDark : spec.appearance == "light" ? .forceLight : nil
        self.init(palette, spec.radius, spec.shadow, spec.border, spec.tintAlpha, force, spec.tint, spec.forceBlur)
    }
}

public extension MacGlassSurface {
    func applyPalette(_ palette: PlatformSurfacePalette) {
        update(PlatformGlassStyle(palette, cornerRadius, hasShadow, hasBorder, tintAlpha, nil, customTint?.cgColor, forceBlur))
    }
}

private final class LoomLiquidGlass: LoomHostedGlass {
    let glass: MacGlassSurface
    let providesHost = true
    private let palette: () -> PlatformSurfacePalette
    private var observer: NSObjectProtocol?
    private var appliedStyle: PlatformGlassStyle
    private var appliedSpec: LoomGlassSpec
    var view: NSView { glass }

    init?(_ factory: PlatformGlassFactory, spec: LoomGlassSpec, palette: @escaping () -> PlatformSurfacePalette) {
        (self.palette, appliedSpec) = (palette, spec)
        appliedStyle = PlatformGlassStyle(spec, palette: palette())
        guard let surface = factory.makeSurface(appliedStyle) as? MacGlassSurface else { return nil }
        (glass, surface.isEventLess) = (surface, true)
        if !spec.forceBlur {
            observer = NotificationCenter.default.addObserver(forName: systemLiquidGlassDidChange, object: nil, queue: .main) { [weak self] _ in self?.sync(refresh: true) }
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func sync(refresh: Bool = false) {
        let style = PlatformGlassStyle(appliedSpec, palette: palette())
        if style != appliedStyle { appliedStyle = style; glass.update(style) }
        else if refresh || glass.needsEffectRebuild { glass.refresh() }
    }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) { update(spec, size: size, transition: transition, layout: .standalone) }

    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?, layout: LoomHostedGlassLayout) {
        appliedSpec = spec
        sync()
        guard layout != .deferred else { return }
        if layout == .grouped { glass.updateLayout(size: size, transition: .immediate); return }
        let frame = CGRect(origin: .zero, size: size)
        guard let transition, glass.frame != frame else { glass.frame = frame; glass.updateLayout(size: size, transition: .immediate); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = transition.duration
            context.timingFunction = transition.timingFunction
            context.allowsImplicitAnimation = true
            glass.frame = frame
            glass.updateLayout(size: size, transition: .immediate)
        }
    }
}

private final class LoomLiquidGlassGroup: LoomHostedGlassGroup {
    private let container: MacGlassGroup
    private var placed: [ObjectIdentifier: CGRect] = [:]
    var view: NSView { container }

    init?(_ factory: PlatformGlassFactory, spacing: CGFloat) {
        guard let group = factory.makeGroup(flipped: true, spacing: spacing) as? MacGlassGroup else { return nil }
        container = group
    }

    func add(_ glass: LoomHostedGlass) {
        guard let member = glass as? LoomLiquidGlass else { return }
        placed[ObjectIdentifier(member.glass)] = nil
        container.addGhost(member.glass)
    }

    func remove(_ glass: LoomHostedGlass) {
        guard let member = glass as? LoomLiquidGlass else { return }
        container.removeGhost(member.glass)
        placed[ObjectIdentifier(member.glass)] = nil
        guard let effect = member.glass.effectView else { return }
        if effect.superview !== member.glass { member.glass.addSubview(effect, positioned: .below, relativeTo: nil) }
        effect.frame = member.glass.bounds
    }

    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
        guard let members = glasses as? [LoomLiquidGlass] else { return false }
        return container.setGhostOrder(members.map(\.glass))
    }

    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
        guard let member = glass as? LoomLiquidGlass else { return [] }
        let key = ObjectIdentifier(member.glass)
        if placed[key] != frame || transition == nil {
            placed[key] = frame
            container.setGhostFrame(member.glass, frame: frame, duration: transition?.duration ?? 0, timingFunction: transition?.timingFunction)
        }
        guard let effect = member.glass.effectView else { return [] }
        return [(effect.superview === member.glass ? member.glass : effect).layer].compactMap { $0 }
    }

    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
        guard let member = glass as? LoomLiquidGlass else { return }
        container.setGhostTransform(member.glass, transform: transform, spring: spring.map {
            MacGlassPress.SpringParameters(mass: $0.mass, stiffness: $0.stiffness, damping: $0.damping, initialVelocity: 0)
        })
    }

    func layout(size: CGSize) {
        container.layout(size: size)
    }
}

public extension PlatformSurfacePalette {
    var glassTintColor: NSColor? {
        if usesPlainMaterial {
            return nil
        }
        return background.withAlphaComponent(0.4)
    }
    func backdropColor(nativeGlass: Bool, blur: Bool) -> NSColor {
        if nativeGlass && usesPlainMaterial {
            return .clear
        }
        if nativeGlass || (blur && isDark) {
            return background.withAlphaComponent(0.35)
        }
        return blur ? NSColor.white.withAlphaComponent(0.45) : background
    }
}

extension System: PlatformVisualSettings {}

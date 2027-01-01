import Colors
import Foundation
import LoomApp; import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices

extension System: PlatformVisualSettings {}

public extension PlatformSurfacePalette {
    var glassTintColor: PlatformColor? { usesPlainMaterial ? nil : background.withAlphaComponent(0.4) }
    func backdropColor(nativeGlass: Bool, blur: Bool) -> PlatformColor {
        if nativeGlass && usesPlainMaterial { return .clear }
        if nativeGlass || (blur && isDark) { return background.withAlphaComponent(0.35) }
        return blur ? PlatformColor.white.withAlphaComponent(0.45) : background
    }
}

public extension PlatformHost {
    func native<Native>() -> Native { self as! Native }
    var morphLayer: LoomHostLayer? { Hosts.current.morphLayer(of: self) }
    var morphImage: LoomPixelImage? { Hosts.current.morphImage(of: self) }
    var visibleFraction: CGFloat { Hosts.current.visibleFraction(of: self) }
}

public extension PlatformInputEvent {
    func native<Native>() -> Native? { self as? Native }
    #if os(macOS) && !LOOM_PORTABLE
    var loomEvent: LoomInputEvent? { self as? LoomInputEvent }
    #else
    var loomEvent: LoomInputEvent? { self as? LoomInputEvent ?? HostInput(self) }
    #endif
}

public extension LoomInputEvent {
    #if os(macOS) && !LOOM_PORTABLE
    var platformEvent: PlatformInputEvent? { self as? PlatformInputEvent }
    #else
    var platformEvent: PlatformInputEvent? { self as? PlatformInputEvent ?? PortableEvent(self) }
    #endif
}

public extension LoomImage {
    @_disfavoredOverload @_alwaysEmitIntoClient
    func precomposed(_ color: PlatformColor?, flipVertical: Bool = false, flipHorizontal: Bool = false, scale: CGFloat = System.backingScale, zoom: CGFloat = 1) -> LoomPixelImage {
        precomposed(color?.cgColor, flipVertical: flipVertical, flipHorizontal: flipHorizontal, scale: scale, zoom: zoom)
    }
}

public extension EmptyAvatartType {
    @_alwaysEmitIntoClient
    static func icon(_ colors: (top: PlatformColor, bottom: PlatformColor), icon: LoomPixelImage, iconSize: CGSize, cornerRadius: CGFloat? = nil) -> Self {
        .icon(colors: (colors.top.cgColor, colors.bottom.cgColor), icon: icon, iconSize: iconSize, cornerRadius: cornerRadius)
    }
}

public extension LoomPlatformView {
    @_disfavoredOverload static func keyName(_ event: PlatformInputEvent) -> String? { event.keyPress.flatMap { LoomKeyNames.navigation($0) } }
    static func keyModifiers(_ flags: PlatformModifierFlags) -> Value { keyModifiers(LoomModifierFlags(rawValue: flags.rawValue)) }
}

public extension LoomPageView {
    func scrollPage(with event: PlatformInputEvent) {
        guard let view = self as? LoomView, let scroll = view.firstScroll() else {
            (self as? PlatformHost)?.deliver(event)
            return
        }
        #if os(macOS) && !LOOM_PORTABLE
        event.native().map { view.scrollWheel(with: $0, scrolling: scroll) }
        #else
        let shown = view.rect(of: scroll).intersection(bounds)
        guard let event = event.loomEvent, shouldScroll?(event) != false, !shown.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        if view.surface.scroll(event, at: shown.contains(point) ? point : CGPoint(x: shown.midX, y: shown.midY)) { view.updateIfPending() }
        #endif
    }

    func handlesReveal(_ event: PlatformInputEvent, at point: CGPoint?) -> Bool {
        #if os(macOS) && !LOOM_PORTABLE
        return false
        #else
        guard let view = self as? LoomView, let point, let event = event.loomEvent, view.surface.scroll(event, at: point) else { return false }
        view.updateIfPending()
        return true
        #endif
    }
}

public extension LoomColorSpace {
    #if os(macOS) && !LOOM_PORTABLE
    static let device = CGColorSpaceCreateDeviceRGB()
    #else
    static let device = LoomColorSpace(name: LoomColorSpace.sRGB)!
    #endif
}

public extension LoomSections {
    @_disfavoredOverload func handleScrollEvent(_ event: PlatformInputEvent) -> Bool { event.loomEvent.map { handleScrollEvent($0) } == true }
}

public extension LoomMenuPresenter {
    func anchor(to host: PlatformHost) { morphOwner = host as? LoomHost }
    @_disfavoredOverload @discardableResult func handleKeyDown(_ event: PlatformInputEvent) -> Bool { event.loomEvent.map { handleKeyDown($0) } == true }
    func show(event: PlatformInputEvent, fromHost host: PlatformHost) { if let event = event.loomEvent, let host = host as? LoomHost { show(event: event, from: host) } }
}

public extension PlatformCurve {
    init(_ name: LoomStageCurve) {
        switch name {
        case .linear: self = .linear
        case .easeIn: self = .easeIn
        case .easeInEaseOut: self = .easeInOut
        case .spring: self = .spring
        default: self = .easeOut
        }
    }
}

public extension LoomTiming {
    static func curve(_ curve: PlatformCurve) -> LoomTiming { curve == .spring ? LoomRevealMotion.far : .named(curve.rawValue) }
}

public extension PlatformImage {
    init(_ image: LoomImage) { self = Hosts.current.picture(image) }
}

public extension LoomPageView {
    @_disfavoredOverload func autoscroll(in scope: String, with event: PlatformInputEvent) { event.loomEvent.map { autoscroll(in: scope, with: $0) } }
    @_disfavoredOverload func pagerWheel(_ event: PlatformInputEvent) -> Bool { event.loomEvent.map { pagerWheel($0) } == true }
}

#if os(macOS) && !LOOM_PORTABLE
public extension LoomPluginTransform { static let identity = CATransform3DIdentity }

public extension CAMediaTimingFunction {
    static func curve(_ curve: PlatformCurve) -> CAMediaTimingFunction { LoomTiming.curve(curve).function }
}
#endif

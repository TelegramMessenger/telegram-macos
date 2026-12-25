import Foundation
import LoomCore
import LoomUI
import PlatformServices

public protocol HostProvider: AnyObject {
    func popupWindow(_ rect: CGRect) -> PopupWindow
    func popupPanel(_ rect: CGRect, holding owner: AnyObject?) -> PlatformWindow
    func overlayWindow(over host: HandlerWindow, margin: CGFloat) -> OverlayWindow?
    func documentWindow(name: String, title: String, size: CGSize, minimum: CGSize) -> DocumentWindow
    func dialogWindow(_ content: LoomView, title: String, background: PlatformColor, isDark: Bool) -> DialogWindow
    func pickerWindow(_ content: LoomScreenHost, name: String, size: CGSize) -> HandlerWindow
    func galleryWindow(_ frame: CGRect, title: String, on screen: PlatformScreen?) -> StageWindow
    func playbackWindow(_ frame: CGRect, on screen: PlatformScreen, routingKeysTo parent: HandlerWindow?) -> StageWindow
    func modalOverlay(for window: HandlerWindow) -> ModalOverlay?
    func notice(_ content: LoomScreenHost, size: CGSize, key: String?, closable: Bool, fades: Bool, in window: PlatformWindow, disappeared: (() -> Void)?) -> (() -> Void)?
    func focusAnchor(copied: @escaping () -> Void, resigned: @escaping () -> Void) -> LoomFocusTarget
    var controlsInset: CGFloat { get }
    func controlClickHandled()
    func routeFocusedEvents(_ route: @escaping (LoomView) -> (PlatformInputEvent) -> Bool)
    func passRightClick(_ event: PlatformInputEvent, after view: LoomView)
    func type(_ event: PlatformInputEvent, in target: LoomFocusTarget?)
    func clip(_ host: LoomHost)
    func layOut(_ host: LoomPlatformView)
    func linkText(at hit: LoomPlatformView?) -> LoomPlatformView?
    func transitionEnd(of host: LoomPlatformView, from now: CFTimeInterval) -> CFTimeInterval
    func beforeCommit(order: Int, idle: Bool, _ action: @escaping () -> Void) -> () -> Void
    func protectFromCapture(_ host: LoomHost, _ enabled: Bool)
    func protectFromCapture(_ view: LoomView, element id: String, _ enabled: Bool)
    func stage(_ view: LoomView, springPivot: @escaping (Element, LoomPlatformView) -> CGPoint?)
    func pressRegions(_ regions: [LoomHostedSubviewPressRegion], in view: LoomView)
    func morphLayer(of host: PlatformHost) -> LoomHostLayer?
    func morphImage(of host: PlatformHost) -> LoomPixelImage?
    func windowImage(of window: PlatformWindow) -> LoomPixelImage?
    func dropAppearAnimations(_ view: LoomView)
    func dropStaleMoves(_ view: LoomView)
    func popover(_ content: LoomHost, in parent: LoomHost, frame: CGRect, corner: CGFloat, background: LoomColor) -> PopoverPanel
    func setAppearance(_ appearance: PlatformAppearance, of window: LoomHostWindow?)
    func setAppearance(_ appearance: PlatformAppearance, of host: LoomPlatformView)
    func useSystemGlass(in context: inout LoomUIContext, palette: @escaping () -> PlatformSurfacePalette)
    func removeSystemGlass(from context: inout LoomUIContext)
    func symbol(_ name: String, color: PlatformColor, size: CGFloat, weight: LoomFontWeight) -> LoomPixelImage?
    func onAccessibility(_ view: LoomView, press: @escaping () -> Bool, showMenu: @escaping () -> Bool)
    func setAccessibility(_ view: LoomView, role: PlatformAccessibilityRole?, actions: [PlatformAccessibilityAction]?)
    func overlay(_ layer: LoomHostLayer, on host: PlatformHost) -> Bool
    func spriteProgram(_ name: String) -> SpriteProgram?
    func spriteSurface(_ program: SpriteProgram?, framebufferOnly: Bool, hasBackdrop: Bool, onResize: @escaping (CGSize) -> Void) -> SpriteSurface
    func widgetSurface(_ view: LoomView) -> LoomView & PlatformWidgetSurface
    func tooltip(_ rects: [CGRect], in view: LoomView, text: @escaping () -> String) -> AnyObject
    func dragFile(_ path: String, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, ended: @escaping () -> Void) -> AnyObject
    func floatingPicture(_ image: LoomPixelImage, frame: CGRect) -> FloatingPicture?
    func trackHover(_ view: LoomView, moved: ((CGPoint?) -> Void)?, exited: @escaping () -> Void) -> AnyObject
    func dragToken(_ token: String, _ type: PlatformPasteboardType, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, size: CGSize,
                   moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) -> AnyObject?
    func acceptDrops(_ handler: PlatformDropHandler, on view: LoomView) -> AnyObject?
    func texturePainter(vertex: String, fragment: String, images: [String]) -> TexturePainter?
    func lineFragments(of paragraph: LoomTextKitParagraph) -> [(frame: CGRect, text: String)]
    func sourceUnderCursor(fits: (CGSize) -> Bool) -> WindowSource?
    func pageStrip() -> PageStrip
    func confirmCritical(_ title: String, _ text: String, keep: String, destroy: String) -> Bool
    func shade(_ color: PlatformColor, in view: LoomPlatformView) -> SIMD3<Float>?
    func followPresses(on slot: LoomLayerSlot, accepts: @escaping (CGPoint) -> Bool, begin: @escaping (CGPoint) -> Bool, move: @escaping (CGPoint, Bool) -> Bool,
                       cancel: @escaping () -> Void, zoom: @escaping (Bool, Bool, CGFloat) -> Bool)
    func picture(_ image: LoomImage) -> PlatformImage
    #if os(macOS) && !LOOM_PORTABLE
    func floatingOverlay(frame: CGRect, title: String) -> FloatingOverlayWindow
    func callWindow(_ rect: CGRect, minimum: CGSize, name: String, appearance: PlatformAppearance) -> CallWindow
    #endif
}

public extension HostProvider {
    func beforeCommit(_ action: @escaping () -> Void) -> () -> Void { beforeCommit(order: 1_999_999, idle: false, action) }
    func sizedLayer(_ layer: LoomHostLayer, resize: @escaping (CGSize) -> Void) -> LoomHostedLayer { LoomSizedLayer(layer, resize: resize) }
    func sizedLayer(_ content: LayerContent) -> LoomHostedLayer { LoomSizedLayer(content) }
    func pointerPlugin(_ handler: PointerHandler) -> LoomViewPlugin { HandlerPlugin(handler) }
    func pointerHandler(of view: LoomView) -> PointerHandler? { view.plugin(HandlerPlugin.self)?.handler }
    func attach(_ accessory: AnyObject, to view: LoomView) { view.companions[ObjectIdentifier(HostProvider.self)] = accessory }
    func accessory(of view: LoomView) -> AnyObject? { view.companions[ObjectIdentifier(HostProvider.self)] }
    func clipsContent(_ host: LoomPlatformView) -> Bool { host.layer?.masksToBounds == true }

    func clip(_ host: LoomPlatformView, below edge: (top: CGFloat, cornerRadius: CGFloat)?) {
        guard let layer = host.layer else { return }
        let known = layer.mask as? PageClipMask
        guard let edge else {
            if known != nil { layer.mask = nil }
            return
        }
        let frame = CGRect(x: 0, y: edge.top, width: host.frame.width, height: max(0, host.frame.height - edge.top))
        withoutLayerActions {
            let mask = known ?? PageClipMask()
            mask.backgroundColor = LoomTheme.rgb(0)
            mask.cornerRadius = edge.cornerRadius
            mask.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            if mask.frame != frame { mask.frame = frame }
            if layer.mask !== mask { layer.mask = mask }
        }
    }

    func textureEffect(vertex: String, fragment: String, images: [String], opacity: Float, frame: @escaping (Double, Double, Double, Double) -> TextureEffectFrame?) -> LoomHostedLayer? {
        texturePainter(vertex: vertex, fragment: fragment, images: images).map { TextureEffect($0, opacity: opacity, frame: frame) }
    }

    func visibleFraction(of host: PlatformHost) -> CGFloat {
        let bounds = host.bounds
        guard let window = host.hostWindow, bounds.width > 0, bounds.height > 0 else { return 0 }
        let full = host.rect(bounds, toHost: nil)
        var visible = full
        for ancestor in sequence(first: host, next: \.parentHost).dropFirst()
            where ancestor === window.contentHost || ancestor.parentHost is PlatformScrollBoundary || (ancestor as? LoomPlatformView).map(clipsContent) == true {
            visible = visible.intersection(ancestor.rect(ancestor.bounds, toHost: nil))
        }
        return visible.isEmpty ? 0 : visible.width * visible.height / (full.width * full.height)
    }

    func sink(_ host: LoomPlatformView) {
        #if os(macOS)
        host.wantsLayer = true
        #endif
        host.layer?.zPosition = -1
    }

    func observeFrame(of host: LoomHost, _ changed: @escaping () -> Void) -> () -> Void {
        let token = NotificationCenter.default.addObserver(forName: LoomHostView.frameDidChangeNotification, object: host, queue: nil) { _ in changed() }
        return { NotificationCenter.default.removeObserver(token) }
    }

    func mountFilling(_ layer: LoomHostLayer, in slot: LoomHostLayer) -> SimpleLayer {
        let container = SimpleLayer()
        guard let mounted = layer.drawn, let place = slot.drawn else { return container }
        container.frame = place.bounds
        place.addSublayer(container)
        container.addSublayer(mounted)
        let end = container.bounds, size = mounted.bounds.size
        mounted.position = CGPoint(x: end.minX + end.width * mounted.anchorPoint.x, y: end.minY + end.height * mounted.anchorPoint.y)
        if size.width > 0, size.height > 0 { mounted.setAffineTransform(.init(scaleX: end.width / size.width, y: end.height / size.height)) }
        return container
    }

    func frameOnScreen(_ layer: LoomHostLayer, in host: LoomHost) -> CGRect? {
        guard let view = host as? PlatformHost, let window = view.hostWindow else { return nil }
        #if os(macOS) && !LOOM_PORTABLE
        guard let shown = layer.appKitLayer, let root = host.appKitView?.layer else { return nil }
        return window.convertToScreen(view.rect(LoomLayerSnapshot.frame(of: shown, relativeTo: root), toHost: nil))
        #else
        guard var top = layer as? SimpleLayer else { return nil }
        var frame = top.shownFrame
        while let parent = top.superlayer {
            let shown = parent.shownFrame, scale = parent.shownScale
            frame = CGRect(x: shown.minX + (frame.minX - parent.bounds.minX) * scale.width, y: shown.minY + (frame.minY - parent.bounds.minY) * scale.height,
                           width: frame.width * scale.width, height: frame.height * scale.height)
            top = parent
        }
        guard let owner = top.hostView, owner.hostWindow === window else { return nil }
        return window.convertToScreen(owner.rect(frame, toHost: nil))
        #endif
    }
}

private final class PageClipMask: SimpleLayer {}

extension LoomHostLayer {
    var drawn: LoomPlatformLayer? { self as? LoomPlatformLayer }
}

private final class HandlerPlugin: LoomViewPlugin {
    let handler: PointerHandler
    let blocksScrollFastPath = false
    init(_ handler: PointerHandler) { self.handler = handler }
    func didRender(_ view: LoomView) { handler.didRender(view) }
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { event.platformEvent.map { handler.pressed(view, at: point, event: $0) } == true }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseDragged(view, at: point) }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseUp(view, at: point) }
    func windowChanged(_ view: LoomView) { handler.windowChanged(view) }
    func detach(_ view: LoomView) { handler.detach(view) }
}

public protocol HostProviding: AnyObject {
    static func makeHosts() -> HostProvider
}

public enum Hosts {
    #if os(macOS) && !LOOM_PORTABLE
    private static let linked = (NSClassFromString("TGHostMac") as? HostProviding.Type)?.makeHosts()
    #else
    private static let linked: HostProvider? = PortableHosts()
    #endif

    public static func prepare() { _ = linked }

    public static var current: HostProvider {
        guard let linked else { preconditionFailure("No host provider is linked") }
        return linked
    }
}

#if os(macOS) && !LOOM_PORTABLE
public func makeFloatingOverlay(frame: CGRect, title: String) -> FloatingOverlayWindow { Hosts.current.floatingOverlay(frame: frame, title: title) }

public extension AssistantContextResolver {
    static func resolve(in window: PlatformWindow, atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        (window as? LoomPlatformWindow).flatMap { resolve(in: $0, atWindowPoint: point) }
    }
}
#endif

public extension PlatformWindow {
    var openMenuFrames: [CGRect] {
        let hosts = contentHost?.subhosts ?? []
        #if os(macOS) && !LOOM_PORTABLE
        let menus = hosts.filter { ($0.subhosts.first as? LoomPlatformView)?.identifier == LoomMenuPanel.identifier }
        #else
        let menus = (hosts + hosts.flatMap(\.subhosts)).filter { $0.subhosts.first is LoomMenuPanel }
        #endif
        return menus.map { convertToScreen($0.rect($0.bounds, toHost: nil)) }
    }
}

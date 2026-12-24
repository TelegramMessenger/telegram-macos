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
    func modalOverlay(for window: HandlerWindow) -> ModalOverlay?
    func notice(_ content: LoomScreenHost, size: CGSize, key: String?, closable: Bool, fades: Bool, in window: PlatformWindow, disappeared: (() -> Void)?) -> (() -> Void)?
    func focusAnchor(copied: @escaping () -> Void, resigned: @escaping () -> Void) -> LoomFocusTarget
    var controlsInset: CGFloat { get }
    func controlClickHandled()
    func routeFocusedEvents(_ route: @escaping (LoomView) -> (PlatformInputEvent) -> Bool)
    func passRightClick(_ event: PlatformInputEvent, after view: LoomView)
    func type(_ event: PlatformInputEvent, in target: LoomFocusTarget?)
    func clip(_ host: LoomHost)
    func clip(_ host: LoomPlatformView, below edge: (top: CGFloat, cornerRadius: CGFloat)?)
    func clipsContent(_ host: LoomPlatformView) -> Bool
    func layOut(_ host: LoomPlatformView)
    func linkText(at hit: LoomPlatformView?) -> LoomPlatformView?
    func stopMotion(of host: LoomPlatformView)
    func move(_ host: LoomPlatformView, to origin: CGPoint, animated: Bool, completion: ((Bool) -> Void)?)
    func fade(_ host: LoomPlatformView, to opacity: CGFloat, animated: Bool, completion: ((Bool) -> Void)?)
    func transitionEnd(of host: LoomPlatformView, from now: CFTimeInterval) -> CFTimeInterval
    func beforeCommit(order: Int, idle: Bool, _ action: @escaping () -> Void) -> () -> Void
    func attach(_ accessory: AnyObject, to host: PlatformHost)
    func accessory(of host: PlatformHost) -> AnyObject?
    func observeFrame(of host: LoomHost, _ changed: @escaping () -> Void) -> () -> Void
    func protectFromCapture(_ host: LoomHost, _ enabled: Bool)
    func protectFromCapture(_ view: LoomView, element id: String, _ enabled: Bool)
    func morphLayer(of host: PlatformHost) -> LoomHostLayer?
    func morphImage(of host: PlatformHost) -> LoomPixelImage?
    func visibleFraction(of host: PlatformHost) -> CGFloat
    func dropAppearAnimations(_ view: LoomView)
    func dropStaleMoves(_ view: LoomView)
    func conceal(_ layers: [LoomHostLayer], key: String, safety: TimeInterval)
    func reveal(_ layers: [LoomHostLayer], key: String)
    func popover(_ content: LoomHost, in parent: LoomHost, frame: CGRect, corner: CGFloat, background: LoomColor) -> PopoverPanel
    func setAppearance(_ appearance: PlatformAppearance, of window: LoomHostWindow?)
    func useSystemGlass(in context: inout LoomUIContext, palette: @escaping () -> PlatformSurfacePalette)
    func symbol(_ name: String, color: PlatformColor, size: CGFloat, weight: LoomFontWeight) -> LoomPixelImage?
    func onAccessibility(_ view: LoomView, press: @escaping () -> Bool, showMenu: @escaping () -> Bool)
    func setAccessibility(_ view: LoomView, role: PlatformAccessibilityRole?, actions: [PlatformAccessibilityAction]?)
    func sizedLayer(_ layer: LoomHostLayer, resize: @escaping (CGSize) -> Void) -> LoomHostedLayer
    func sizedLayer(_ content: LayerContent) -> LoomHostedLayer
    func overlay(_ layer: LoomHostLayer, on host: PlatformHost) -> Bool
    func imageSurface(onResize: @escaping (CGSize) -> Void) -> ImageSurface
    func spriteProgram(_ name: String) -> SpriteProgram?
    func spriteSurface(_ program: SpriteProgram?, framebufferOnly: Bool, hasBackdrop: Bool, onResize: @escaping (CGSize) -> Void) -> SpriteSurface
    func widgetSurface(_ view: LoomView) -> LoomView & PlatformWidgetSurface
    func tooltip(_ rects: [CGRect], in view: LoomView, text: @escaping () -> String) -> AnyObject
    func dragFile(_ path: String, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, ended: @escaping () -> Void) -> AnyObject
    func pointerPlugin(_ handler: PointerHandler) -> LoomViewPlugin
    func floatingPicture(_ image: LoomPixelImage, frame: CGRect) -> FloatingPicture?
    func dragToken(_ token: String, _ type: PlatformPasteboardType, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, size: CGSize,
                   moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) -> AnyObject?
    func acceptDrops(_ handler: PlatformDropHandler, on view: LoomView) -> AnyObject?
    #if os(macOS)
    func floatingOverlay(frame: CGRect, title: String) -> FloatingOverlayWindow
    func openMenuFrames(in window: PlatformWindow) -> [CGRect]
    func callWindow(_ rect: CGRect, minimum: CGSize, name: String, appearance: PlatformAppearance) -> CallWindow
    func galleryWindow(_ frame: CGRect, title: String, on screen: PlatformScreen?) -> StageWindow
    func playbackWindow(_ frame: CGRect, on screen: PlatformScreen, routingKeysTo parent: HandlerWindow?) -> StageWindow
    func sourceUnderCursor(fits: (CGSize) -> Bool) -> WindowSource?
    func pageStrip() -> PageStrip
    func confirmCritical(_ title: String, _ text: String, keep: String, destroy: String) -> Bool
    func pointerHandler(of view: LoomView) -> PointerHandler?
    func picture(_ image: LoomImage) -> PlatformImage
    func frameOnScreen(_ layer: LoomHostLayer, in host: LoomHost) -> CGRect?
    func trackHover(_ view: LoomView, moved: ((CGPoint?) -> Void)?, exited: @escaping () -> Void) -> AnyObject
    func displayed(_ layers: [LoomHostLayer], _ frame: CGRect, in root: LoomView) -> (windowFrame: CGRect, image: LoomPixelImage)?
    func firstContents(of layers: [LoomHostLayer]) -> Any?
    func textureEffect(vertex: String, fragment: String, images: [String], opacity: Float, frame: @escaping (Double, Double, Double, Double) -> TextureEffectFrame?) -> LoomHostedLayer?
    func lineFragments(of paragraph: LoomTextKitParagraph) -> [(frame: CGRect, text: String)]
    func mountFilling(_ layer: LoomHostLayer, in slot: LoomHostLayer) -> SimpleLayer
    func layerMount(_ layer: LoomHostLayer, frame: CGRect) -> LayerMount
    #endif
}

public extension HostProvider {
    func beforeCommit(_ action: @escaping () -> Void) -> () -> Void { beforeCommit(order: 1_999_999, idle: false, action) }
    func move(_ host: LoomPlatformView, to origin: CGPoint, animated: Bool) { move(host, to: origin, animated: animated, completion: nil) }
    func fade(_ host: LoomPlatformView, to opacity: CGFloat, animated: Bool) { fade(host, to: opacity, animated: animated, completion: nil) }
}

public protocol HostProviding: AnyObject {
    static func makeHosts() -> HostProvider
}

public enum Hosts {
    #if os(macOS)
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

#if os(macOS)
public func makeFloatingOverlay(frame: CGRect, title: String) -> FloatingOverlayWindow { Hosts.current.floatingOverlay(frame: frame, title: title) }

public extension AssistantContextResolver {
    static func resolve(in window: PlatformWindow, atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        (window as? LoomPlatformWindow).flatMap { resolve(in: $0, atWindowPoint: point) }
    }
}

public extension PlatformWindow {
    var openMenuFrames: [CGRect] { Hosts.current.openMenuFrames(in: self) }
}
#endif

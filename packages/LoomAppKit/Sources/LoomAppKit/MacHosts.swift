import AppKit
import LoomCore
import LoomUI
import PlatformLoom
import PlatformMac
import PlatformServices
import Strings
import SwiftSignalKit

extension Window: DocumentWindow, DialogWindow, CallWindow, FirstMouseWindow, MainCapableWindow {
    public func onCloseModals(_ close: @escaping (HandlerWindow) -> Void) { closeModalPresentations = { close($0) } }
    public var mainNavigation: LoomNavigationHost? { rootViewController as? LoomNavigationHost }
    public func hideSheets() { sheets.forEach { $0.orderOut(nil) } }
    public func place(_ frame: CGRect, below window: LoomHostWindow?) {
        setFrame(frame, display: true)
        if let window { order(.below, relativeTo: window.windowNumber) } else { makeKeyAndOrderFront(nil) }
    }
    public func claimsDrag(_ view: LoomView, at point: CGPoint, within rect: CGRect) -> Bool { claimWindowDragHit(for: view, atLocal: point, within: rect) }
    public func fly(_ layer: LoomHostLayer, from: CGPoint, to: CGPoint, completion: ((Bool) -> Void)?) -> PlatformHost? {
        layer.appKitLayer.flatMap { LoomParabola.animate($0, fromPoint: from, toPoint: to, in: self, completion: completion) }
    }
}

extension PassThroughWindow: FloatingOverlayWindow {}

extension CompanionWindow: OverlayWindow {
    public func show(_ view: LoomView) { contentView = view }
}

extension MenuPanelWindow: PopupWindow {
    public func fill(with panel: LoomMenuPanel, named name: String) { (self.name, contentView) = (name, panel.view) }
    public func show(below window: LoomHostWindow) {
        makeKeyAndOrderFront(nil)
        order(.below, relativeTo: window.windowNumber)
    }
    public func takeMain() {
        _canBecomeMain = true
        makeMain()
    }
    public func leave(restoring preferred: HandlerWindow?) {
        let wasMain = isMainWindow
        orderOut(nil)
        if wasMain, let preferred { restoreMainWindow(after: self, preferred: preferred as? Window) }
    }
}

extension LoomWindowSource: WindowSource {}
extension PopoverSurface: PopoverPanel {}
extension FloatingPreview: FloatingPicture {}
extension LoomHostedImageLayer: ImageSurface {}
extension LoomLayerMount: LayerMount {}
extension LoomHostedSpritePipeline.Mask: SpriteMask {}

extension ModalOverlayPresentation: ModalOverlay {
    public var overlay: HandlerWindow { window }
    public var main: HandlerWindow? { mainWindow }
    public func covers(_ window: HandlerWindow) -> Bool { (window as? Window).map(contains) ?? false }
    public func onClose(_ close: @escaping (HandlerWindow) -> Void) { setCloseHandler { close($0) } }
}

extension LoomHostedMetalLayer: SpriteSurface {
    public func point(_ point: CGPoint, in other: SpriteSurface) -> CGPoint { (other as? LoomHostedMetalLayer).map { convert(point, to: $0) } ?? point }
}

extension LoomHostedSpritePipeline: SpriteProgram {
    public func mask(_ label: LoomCoreTextBackend.Label, rect: CGRect, scale: CGFloat) -> SpriteMask? {
        mask(rect: rect, scale: scale) { label.draw(in: CGRect(origin: .zero, size: rect.size), context: $0) }
    }

    public func draw(on background: SpriteSurface, overlay: SpriteSurface, mask: SpriteMask?, values: [SIMD4<Float>], instances: [Float],
                     uniforms: SpriteUniforms, overlayUniforms: () -> SpriteUniforms) -> (() -> LoomPixelImage?)? {
        guard let background = background as? LoomHostedMetalLayer, let overlay = overlay as? LoomHostedMetalLayer else { return nil }
        return present(on: background, overlay: overlay, mask: mask as? Mask, values: values, instances: instances, uniforms: uniforms, overlayUniforms: overlayUniforms)
    }
}

private final class HandlerPlugin: PointerPlugin {
    let handler: PointerHandler
    init(_ handler: PointerHandler) { self.handler = handler }
    override func didRender(_ view: LoomView) { handler.didRender(view) }
    override func pressed(_ view: LoomView, at point: CGPoint, event: PlatformInputEvent) -> Bool { handler.pressed(view, at: point, event: event) }
    override func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseDragged(view, at: point) }
    override func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { handler.mouseUp(view, at: point) }
    override func windowChanged(_ view: LoomView) { handler.windowChanged(view) }
    override func detach(_ view: LoomView) { handler.detach(view) }
}

@objc(TGHostMac) final class MacHosts: NSObject, HostProvider, HostProviding {
    static func makeHosts() -> HostProvider { MacHosts() }

    override init() { Window.installLoomBridge() }

    func setAppearance(_ appearance: PlatformAppearance, of window: LoomHostWindow?) { (window as? NSWindow)?.appearance = appearance.nsAppearance }
    func popupWindow(_ rect: CGRect) -> PopupWindow { MenuPanelWindow(popup: rect) }
    func popupPanel(_ rect: CGRect, holding owner: AnyObject?) -> PlatformWindow { MenuPanelWindow(popup: rect, holding: owner) }
    func overlayWindow(over host: HandlerWindow, margin: CGFloat) -> OverlayWindow? { (host as? Window).map { CompanionWindow(over: $0, margin: margin) } }
    func documentWindow(name: String, title: String, size: CGSize, minimum: CGSize) -> DocumentWindow { Window.makeDocumentWindow(name: name, title: title, size: size, minimum: minimum) }
    func dialogWindow(_ content: LoomView, title: String, background: PlatformColor, isDark: Bool) -> DialogWindow { Window.makeDialogWindow(content, title: title, background: background, isDark: isDark) }
    func pickerWindow(_ content: LoomScreenHost, name: String, size: CGSize) -> HandlerWindow { Window.makePickerWindow(content, name: name, size: size) }
    func callWindow(_ rect: CGRect, minimum: CGSize, name: String, appearance: PlatformAppearance) -> CallWindow { Window.makeCallWindow(rect: rect, minSize: minimum, name: name, appearance: appearance) }
    func floatingOverlay(frame: CGRect, title: String) -> FloatingOverlayWindow { PassThroughWindow(frame: frame, title: title) }
    func openMenuFrames(in window: PlatformWindow) -> [CGRect] {
        let hosts = window.contentHost?.subhosts ?? []
        return hosts.filter { ($0.subhosts.first as? NSUserInterfaceItemIdentification)?.identifier == LoomMenuPanel.identifier }
            .map { window.convertToScreen($0.rect($0.bounds, toHost: nil)) }
    }

    func galleryWindow(_ frame: CGRect, title: String, on screen: PlatformScreen?) -> StageWindow { Window.makeGalleryWindow(frame, title: title, on: screen) }
    func playbackWindow(_ frame: CGRect, on screen: PlatformScreen, routingKeysTo parent: HandlerWindow?) -> StageWindow { Window.makePlaybackWindow(frame, on: screen, routingKeysTo: parent as? Window) }
    func sourceUnderCursor(fits: (CGSize) -> Bool) -> WindowSource? { LoomWindowSource.underCursor(fits: fits) }
    func modalOverlay(for window: HandlerWindow) -> ModalOverlay? { (window as? Window).flatMap(ModalOverlayPresentation.resolve) }
    func popover(_ content: LoomHost, in parent: LoomHost, frame: CGRect, corner: CGFloat, background: LoomColor) -> PopoverPanel { PopoverSurface(content, in: parent, frame: frame, corner: corner, background: background) }
    func notice(_ content: LoomScreenHost, size: CGSize, key: String?, closable: Bool, fades: Bool, in window: PlatformWindow, disappeared: (() -> Void)?) -> (() -> Void)? {
        guard let window = window as? Window, let notice = LoomModalView.present(content.view, size: size, for: window, style: .init(dim: nil, closable: closable, shadow: false), appear: fades ? .alpha : .scaleCenter, key: key, options: [.contentBelowBackground, .redirectMouseAfterClosing]) else { return nil }
        notice.onDisappear = disappeared
        return { [weak notice] in notice?.close() }
    }

    func pageStrip() -> PageStrip { HostedPageStrip() }
    func confirmCritical(_ title: String, _ text: String, keep: String, destroy: String) -> Bool { Window.confirmCritical(title, text, keep: keep, destroy: destroy) }
    func floatingPicture(_ image: LoomPixelImage, frame: CGRect) -> FloatingPicture? { FloatingPreview(image, frame: frame) }
    func pointerPlugin(_ handler: PointerHandler) -> LoomViewPlugin { HandlerPlugin(handler) }
    func pointerHandler(of view: LoomView) -> PointerHandler? { view.plugin(HandlerPlugin.self)?.handler }
    func focusAnchor(copied: @escaping () -> Void, resigned: @escaping () -> Void) -> LoomFocusTarget { FocusAnchor(copied: copied, resigned: resigned) }
    var controlsInset: CGFloat { Window.controlsInset }
    func controlClickHandled() { Window.lastHandledControlClickTimestamp = PlatformClock.now }

    func useSystemGlass(in context: inout LoomUIContext, palette: @escaping () -> PlatformSurfacePalette) { context.makeGlass = { Platform.current.glass.loomSurface($0, palette: palette) } }
    func picture(_ image: LoomImage) -> PlatformImage { PlatformImage(image.nsImage) }
    func widgetSurface(_ view: LoomView) -> LoomView & PlatformWidgetSurface { view }
    func routeFocusedEvents(_ route: @escaping (LoomView) -> (PlatformInputEvent) -> Bool) { LoomView.focusedEventRoute = { view in { route(view)($0) } } }
    func passRightClick(_ event: PlatformInputEvent, after view: LoomView) { (event as? NSEvent).map { view.nextResponder?.rightMouseDown(with: $0) } }
    func type(_ event: PlatformInputEvent, in target: LoomFocusTarget?) {
        if let event = event as? NSEvent, let input = target as? NSTextView, input.delegate is LoomSearchField { input.keyDown(with: event) }
    }

    func symbol(_ name: String, color: PlatformColor, size: CGFloat, weight: LoomFontWeight) -> LoomPixelImage? {
        guard #available(macOS 11.0, *) else { return nil }
        return LoomImage(symbol: name, size: size, weight: weight)?.precomposed(color.cgColor)
    }

    func clip(_ host: LoomHost) {
        host.appKitView?.wantsLayer = true
        host.appKitView?.layer?.masksToBounds = true
    }

    private static var maskKey = 0, accessoryKey = 0

    func clip(_ host: LoomPlatformView, below edge: (top: CGFloat, cornerRadius: CGFloat)?) {
        guard let layer = host.layer else { return }
        let known = objc_getAssociatedObject(host, &Self.maskKey) as? SimpleLayer
        guard let edge else {
            if known != nil { layer.mask = nil }
            objc_setAssociatedObject(host, &Self.maskKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return
        }
        let frame = CGRect(x: 0, y: edge.top, width: host.frame.width, height: max(0, host.frame.height - edge.top))
        withoutLayerActions {
            let mask = known ?? SimpleLayer()
            if known == nil { objc_setAssociatedObject(host, &Self.maskKey, mask, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
            mask.backgroundColor = PlatformColor.black.cgColor
            mask.cornerRadius = edge.cornerRadius
            mask.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            if mask.frame != frame { mask.frame = frame }
            if layer.mask !== mask { layer.mask = mask }
        }
    }

    func clipsContent(_ host: LoomPlatformView) -> Bool { host.layer?.masksToBounds == true }
    func layOut(_ host: LoomPlatformView) { host.layoutSubtreeIfNeeded() }
    func linkText(at hit: LoomPlatformView?) -> LoomPlatformView? {
        var anchor = hit
        while let view = anchor, !(view is LoomAttributedText) { anchor = view.superview }
        return anchor
    }

    func stopMotion(of host: LoomPlatformView) {
        ["opacity", "position"].forEach { host.layer?.removeAnimation(forKey: $0) }
        host.layer?.stopLoomMotion()
    }

    func move(_ host: LoomPlatformView, to origin: CGPoint, animated: Bool, completion: ((Bool) -> Void)?) { host._change(pos: origin, animated: animated, completion: completion) }
    func fade(_ host: LoomPlatformView, to opacity: CGFloat, animated: Bool, completion: ((Bool) -> Void)?) { host._change(opacity: opacity, animated: animated, completion: completion) }

    func transitionEnd(of host: LoomPlatformView, from now: CFTimeInterval) -> CFTimeInterval {
        sequence(first: host) { $0.superview }.compactMap(\.layer).reduce(now) { end, layer in
            (layer.animationKeys() ?? []).compactMap(layer.animation).reduce(end) { end, animation in
                guard animation.repeatCount == 0, animation.repeatDuration == 0, !animation.autoreverses, animation.speed > 0 else { return end }
                let begin = animation.beginTime > 0 ? layer.convertTime(animation.beginTime, to: nil) : now
                return max(end, begin + animation.duration / Double(animation.speed))
            }
        }
    }

    func beforeCommit(order: Int, idle: Bool, _ action: @escaping () -> Void) -> () -> Void {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | (idle ? 0 : CFRunLoopActivity.exit.rawValue), false, order) { observer, _ in
            if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
            action()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        return { if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) } }
    }

    func attach(_ accessory: AnyObject, to host: PlatformHost) { objc_setAssociatedObject(host, &Self.accessoryKey, accessory, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    func accessory(of host: PlatformHost) -> AnyObject? { objc_getAssociatedObject(host, &Self.accessoryKey) as AnyObject? }

    func frameOnScreen(_ layer: LoomHostLayer, in host: LoomHost) -> CGRect? { host.appKitView.flatMap { layer.appKitLayer?.frameOnScreen(in: $0, root: $0.layer) } }
    func observeFrame(of host: LoomHost, _ changed: @escaping () -> Void) -> () -> Void { host.observeFrame(changed) }
    func tooltip(_ rects: [CGRect], in view: LoomView, text: @escaping () -> String) -> AnyObject { HoverTooltip(rects, in: view, text: text) }
    func trackHover(_ view: LoomView, moved: ((CGPoint?) -> Void)?, exited: @escaping () -> Void) -> AnyObject { HoverTracker(view, moved: moved, exited: exited) }

    func dragFile(_ path: String, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, ended: @escaping () -> Void) -> AnyObject {
        let session = DragSession(owner: owner, leavesApp: true) { _, _ in ended() }
        session.begin(.file(path), from: view, event: event, frame: frame, image: image, size: frame.size)
        return session
    }

    func dragToken(_ token: String, _ type: PlatformPasteboardType, from view: LoomView, owner: AnyObject, event: PlatformInputEvent, frame: CGRect, image: LoomPixelImage, size: CGSize,
                   moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) -> AnyObject? {
        let session = DragSession(owner: owner, leavesApp: false, moved: moved, ended: ended)
        session.begin(.token(token, type), from: view, event: event, frame: frame, image: image, size: size)
        return session
    }

    func acceptDrops(_ handler: PlatformDropHandler, on view: LoomView) -> AnyObject? {
        let target = HostDropTarget(handler)
        view.hostDrop = target
        return target
    }

    func protectFromCapture(_ host: LoomHost, _ enabled: Bool) {
        guard let view = host.appKitView, let layer = view.layer else { return }
        Platform.current.captureProtection.setProtected(enabled, for: .layer(layer, width: Double(view.bounds.width), height: Double(view.bounds.height)))
    }

    func protectFromCapture(_ view: LoomView, element id: String, _ enabled: Bool) {
        guard let element = view.element(id: id), let layer = (element.renderObject as? LoomHostLayer)?.appKitLayer else { return }
        Platform.current.captureProtection.setProtected(enabled, for: .layer(layer, width: Double(element.frame.width), height: Double(element.frame.height)))
    }

    func onAccessibility(_ view: LoomView, press: @escaping () -> Bool, showMenu: @escaping () -> Bool) {
        view.hostAccessibilityActions = [
            #selector(NSAccessibilityProtocol.accessibilityPerformPress): press,
            #selector(NSAccessibilityProtocol.accessibilityPerformShowMenu): showMenu
        ]
    }

    func setAccessibility(_ view: LoomView, role: PlatformAccessibilityRole?, actions: [PlatformAccessibilityAction]?) {
        view.setAccessibilityRole(role.map(NSAccessibility.Role.init))
        view.setAccessibilityCustomActions(actions?.map(NSAccessibilityCustomAction.init))
    }

    func lineFragments(of paragraph: LoomTextKitParagraph) -> [(frame: CGRect, text: String)] { paragraph.container.lineFragments }
    func dropAppearAnimations(_ view: LoomView) { view.dropAppearAnimations() }
    func dropStaleMoves(_ view: LoomView) { view.layer?.dropStaleMoves() }
    func conceal(_ layers: [LoomHostLayer], key: String, safety: TimeInterval) { LoomLayerConceal.hide(layers.compactMap(\.appKitLayer), key: key, safety: safety) }
    func reveal(_ layers: [LoomHostLayer], key: String) { LoomLayerConceal.show(layers.compactMap(\.appKitLayer), key: key) }

    func displayed(_ layers: [LoomHostLayer], _ frame: CGRect, in root: LoomView) -> (windowFrame: CGRect, image: LoomPixelImage)? {
        let layers = layers.compactMap(\.appKitLayer)
        guard let window = root.window, let rootLayer = root.layer,
              let reference = layers.first(where: { LoomLayerSnapshot.opacity(of: $0, relativeTo: rootLayer) > 0 }) else { return nil }
        let model = reference.convert(reference.bounds, to: rootLayer), shown = LoomLayerSnapshot.frame(of: reference, relativeTo: rootLayer)
        let rect = frame.offsetBy(dx: shown.minX - model.minX, dy: shown.minY - model.minY).intersection(root.bounds.intersection(root.visibleRect))
        return LoomLayerSnapshot.image(of: layers, in: rect, relativeTo: rootLayer, scale: window.backingScaleFactor).map { (root.convert(rect, to: nil), $0) }
    }

    func firstContents(of layers: [LoomHostLayer]) -> Any? {
        layers.lazy.compactMap { host in host.appKitLayer.flatMap { $0.contents ?? self.firstContents(of: $0.sublayers ?? []) } }.first
    }

    func textureEffect(vertex: String, fragment: String, images: [String], opacity: Float, frame: @escaping (Double, Double, Double, Double) -> TextureEffectFrame?) -> LoomHostedLayer? {
        LoomTextureEffectLayer(vertex: vertex, fragment: fragment, images: images, opacity: opacity, frame: frame)
    }

    func imageSurface(onResize: @escaping (CGSize) -> Void) -> ImageSurface { LoomHostedImageLayer(onResize: onResize) }
    func spriteProgram(_ name: String) -> SpriteProgram? { LoomHostedSpritePipeline(name: name) }
    func spriteSurface(_ program: SpriteProgram?, framebufferOnly: Bool, hasBackdrop: Bool, onResize: @escaping (CGSize) -> Void) -> SpriteSurface {
        LoomHostedMetalLayer(sprites: program as? LoomHostedSpritePipeline, framebufferOnly: framebufferOnly, hasBackdrop: hasBackdrop, onResize: onResize)
    }

    func sizedLayer(_ layer: LoomHostLayer, resize: @escaping (CGSize) -> Void) -> LoomHostedLayer { LoomSizedLayer(layer: layer, resize: resize) }
    func sizedLayer(_ content: LayerContent) -> LoomHostedLayer { LoomSizedLayer(content: content.layer) }
    func overlay(_ layer: LoomHostLayer, on host: PlatformHost) -> Bool {
        guard let layer = layer.appKitLayer, let host = host as? MacSnapshotHost else { return false }
        withoutLayerActions {
            layer.frame = host.bounds
            layer.isGeometryFlipped = !host.isFlipped
            layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            host.attachSnapshotLayer(layer)
        }
        return true
    }

    func mountFilling(_ layer: LoomHostLayer, in slot: LoomHostLayer) -> SimpleLayer {
        guard let layer = layer.appKitLayer, let slot = slot.appKitLayer else { return SimpleLayer() }
        return layer.mountFilling(slot)
    }

    func layerMount(_ layer: LoomHostLayer, frame: CGRect) -> LayerMount { LoomLayerMount(layer: layer, frame: frame) }
}

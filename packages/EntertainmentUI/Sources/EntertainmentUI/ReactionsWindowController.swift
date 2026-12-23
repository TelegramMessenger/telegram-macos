import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import TelegramCore
import SwiftSignalKit
import Postbox
import LottiePlayer
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import AppAnalytics
import InputDataUI
import LoomUI
import LoomCore

private var reactions: ReactionsWindowController?

public final class ReactionsWindowController : NSObject {
    
    
    private let emojies: LoomScreenController?
    private let emojiPanel: EmojiesPanel
    private let context: any AccountContextProtocol
    
    private var panel: Window?
    private var popup: ReactionsPopup?
    private var motion: LoomEmbeddedScreen?
    
    private var keyDisposable: Disposable?
    private var panelKeyDisposable: Disposable?

    private func makeView(_ controller: LoomScreenController, frame: CGRect, inset: CGFloat, material: String) -> (Window, ReactionsPopup) {
        let popup = ReactionsPopup(controller.view, renderer: controller.loomView, theme: self.presentation, material: material)
        let panel = MenuPanelWindow(contentRect: frame, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.name = self.name
        
        popup.panel.bodyRect = popup.panel.bounds.offsetBy(dx: inset, dy: inset)
        popup.panel.clipsContentHitsToReveal = true
        panel.contentView = popup.panel.view

        return (panel, popup)
        
    }

    private let onClose:(()->Void)?
    private let presentation: TelegramPresentationTheme
    private let name: String
    private let moveTop: Bool
    private let material: String
    
    private let parentWindow: Window
    private let analyticsScreen: AnalyticsScreen?
    public init<Context: AccountContextProtocol>(_ context: Context, peerId: PeerId, selectedItems: [EmojiesSectionRowItem.SelectedItem], react: @escaping(StickerPackItem, NSRect?)->Void, reactLarge: ((StickerPackItem, NSRect?)->Void)? = nil, onClose:(()->Void)? = nil, presentation: TelegramPresentationTheme = theme, name: String = "", moveTop: Bool = false, mode: EmojiesControllerMode = .reactions, parentWindow: Window? = nil, orderedTags: [RecentReactionItem]? = nil) {
        self.parentWindow = parentWindow ?? context.window
        self.context = context
        self.presentation = presentation
        self.onClose = onClose
        self.name = name
        self.moveTop = moveTop
        let emojiPanel = EmojiesPanel(selectedItems: selectedItems)
        self.emojiPanel = emojiPanel
        let geometry = ReactionPickerReveal.makeRuntime()
        let configuration: LoomRecord
        if let geometry,
           geometry.handle("configure", [.string(mode.rawValue), .bool(context.peerId == peerId), .bool(ReactionsPopup.systemSupportsGlass), .bool(System.blurEnabled)]),
           case let .record(fields)? = geometry.value(of: "configuration") {
            configuration = fields
        } else {
            configuration = LoomRecord()
        }
        let material = configuration["material"]?.asString ?? ""
        self.material = material
        if let pickerMode = configuration["mode"]?.asString.flatMap(EmojiesControllerMode.init(rawValue:)) {
            self.emojies = LoomScreens.controller("entertainment.emojies", context: context, state: ["mode": .string(pickerMode.rawValue), "popupMaterial": .string(material)], native: ["panel": emojiPanel, "presentation": presentation as Any, "orderedTags": orderedTags as Any]) as? LoomScreenController
        } else {
            self.emojies = nil
        }
        self.analyticsScreen = configuration["analytics"]?.asString.flatMap(AnalyticsScreen.init(rawValue:))
        self.emojies?.loadViewIfNeeded()
        super.init()
        
        let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
        
        interactions.sendAnimatedEmoji = { [weak self] sticker, _, _, _, fromRect in
            react(sticker, fromRect)
            self?.close(animated: true)
        }
        if let reactLarge {
            interactions.sendLargeReaction = { [weak self] sticker, fromRect in
                reactLarge(sticker, fromRect)
                self?.close(animated: true)
            }
        }
        if let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, peerId) {
            emojiPanel.update(with: interactions, chatInteraction: chatInteraction)
        }
        emojiPanel.closeCurrent = { [weak self] in
            self?.close(animated: true)
        }
    }

    public func show(_ source: StickerFrameSource, animated _: Bool = true) {
        let initialView = source.view
        guard Platform.current.screens.main != nil, let emojies, let initialWindow = initialView.window,
              let geometry = ReactionPickerReveal.makeRuntime() else { return }

        let initialScreenRect = initialWindow.convertToScreen(initialView.convert(initialView.bounds, to: nil))
        let rowY = source.rowY.map { Value.double($0) } ?? .null
        let sourceSize = initialView.frame.size
        guard geometry.handle("place", [ReactionPickerReveal.rectValue(initialScreenRect), .double(sourceSize.width), .double(sourceSize.height), rowY, .bool(moveTop)]),
              case let .record(placement)? = geometry.value(of: "placement"),
              let frame = ReactionPickerReveal.rect(placement["window"]), let barInInitial = ReactionPickerReveal.rect(placement["bar"]),
              let inset = placement["inset"]?.asFiniteDouble, let raiseBy = placement["raiseBy"]?.asFiniteDouble,
              let moveMenuBy = placement["moveMenuBy"]?.asFiniteDouble, case let .bool(animateNew)? = placement["animateNew"] else { return }

        if let previous = reactions {
            previous.detachInputRouting()
            previous.panel?.orderOut(nil)
            Analytics.shared.screens.hideStandalone(owner: previous)
        }
        reactions = self
        emojies.view.frame = emojies.view.bounds
        let (panel, popup) = makeView(emojies, frame: frame, inset: inset, material: material)
        let motion = ReactionPickerReveal.makeMotion(context)
        self.motion = motion
        popup.motion = motion
        self.popup = popup
        panel.makeKeyAndOrderFront(nil)
        
        panel.order(.below, relativeTo: initialWindow.windowNumber)
        
        self.panel = panel
        if let analyticsScreen {
            Analytics.shared.screens.showStandalone(analyticsScreen, owner: self)
        }
        let context = self.context
                
        
        

        panel.set(handler: { [weak self] _ in
            self?.close(animated: true)
            return .invoked
        }, with: self, for: .Escape, priority: .modal)
        
        panel.set(mouseHandler: { [weak popup, weak self] _ in
            if popup?.containsMouse == false {
                self?.close(animated: true)
            }
            return .rejected
        }, with: self, for: .mouseUp, priority: .supreme)
        
        parentWindow.set(handler: { [weak self] _ in
            self?.close(animated: true)
            return .invoked
        }, with: self, for: .Escape, priority: .supreme)
        
        for type: PlatformEventKind in [.mouseDown, .rightMouseDown, .mouseUp, .rightMouseUp] {
            parentWindow.set(mouseHandler: { [weak self] event in
                let pressed = event.kind == .mouseDown || event.kind == .rightMouseDown
                guard geometry.handle("parentPointer", [.bool(pressed)]),
                      case .bool(true)? = geometry.value(of: "dismissFromParent") else { return .rejected }
                self?.close(animated: true)
                return .invoked
            }, with: self, for: type, priority: .supreme)
        }

        var skippedFirst: Bool = false
        
        self.keyDisposable = context.window.keyWindowUpdater.start(next: { [weak self] value in
            if !value && skippedFirst, self?.panel?._canBecomeKey == false {
                self?.close()
            }
            skippedFirst = true
        })
        
        self.panelKeyDisposable = panel.keyWindowUpdater.start(next: { [weak self] value in
            if self?.panel?.canBecomeKey == true, !value {
                DispatchQueue.main.async {
                    self?.close(animated: context.window.isKeyWindow == true)
                }
            }
        })
        
        let barInScreen = initialWindow.convertToScreen(initialView.convert(barInInitial, to: nil))
        popup.initFake(popup.panel.view.convert(panel.convertFromScreen(barInScreen), from: nil))

        if let host = context.window.contentView, let shield = motion?.view {
            shield.frame = host.bounds
            shield.firstMouse = { _ in false }
            host.addSubview(shield)
            shield.updateNow()
        }

        let ready = emojies.ready.get() |> take(1)
        _ = ready.start(next: { [weak popup, weak initialView, weak self, weak emojies, collect = source.collect, reveal = source.revealDidStart] _ in
            guard let popup, let initialView, let self, reactions === self, let emojies, let panel = self.panel else {
                return
            }
            if panel.isVisible {
                panel._canBecomeMain = true
                panel.makeMain()
            }
            LoomMenuPresenter.closeAll()
            withoutLayerActions {
                let sources = collect().compactMap { source in
                    ReactionPickerReveal.screenFrame(of: source.layer, in: initialView).map { (source, $0) }
                }
                reveal()
                if raiseBy != 0 {
                    panel.setFrame(panel.frame.offsetBy(dx: 0, dy: raiseBy), display: false)
                }
                popup.appearAnimated(from: popup.panel.view.convert(panel.convertFromScreen(barInScreen), from: nil))
                emojies.view.layoutSubtreeIfNeeded()
                emojies.loomView?.updateNow()
                let carried = self.emojiPanel.carryReactions?(sources) ?? [:]
                popup.carry(carried)
                initialView.removeFromSuperview()
                emojies.handle("playAppearance", [.record(carried.mapValues { _ in .bool(true) }), .bool(animateNew)])
            }

            if moveMenuBy != 0, let menu = LoomAppMenu.activePresenter?.windows.first {
                menu.setFrame(menu.frame.offsetBy(dx: 0, dy: moveMenuBy), display: true, animate: false)
            }
            
        })
        
    }
    
    deinit {
        detachInputRouting()
    }

    private func detachInputRouting() {
        panelKeyDisposable?.dispose()
        keyDisposable?.dispose()
        panelKeyDisposable = nil
        keyDisposable = nil
        motion?.view.removeFromSuperview()
        context.window.removeAllHandlers(for: self)
        if parentWindow !== context.window {
            parentWindow.removeAllHandlers(for: self)
        }
        panel?.removeAllHandlers(for: self)
    }

    private func close(animated: Bool = false) {
        guard reactions === self else { return }
        reactions = nil
        detachInputRouting()
        onClose?()
        Analytics.shared.screens.hideStandalone(owner: self)

        LoomMenuPresenter.closeAll()
        
        var panel: Window? = self.panel
        let parentWindow = self.parentWindow
        let orderOut: (Window) -> Void = { window in
            let wasMain = window.isMainWindow
            window.orderOut(nil)
            if wasMain { restoreMainWindow(after: window, preferred: parentWindow) }
        }
        if animated {
            if let popup = self.popup, !popup.usesGlass {
                popup.panel.layer?.rasterizationScale = System.backingScale
                popup.panel.layer?.shouldRasterize = true
            }
            if let window = panel, let content = window.contentView, let motion, motion.handle("close"),
               motion.view.mirrorKeyframes(of: "dismiss", onto: content, holdsLastFrame: true, completion: {
                   if let window = panel { orderOut(window) }
                   panel = nil
               }) {
                motion.view.forgetKeyframeMirrors()
            } else if let window = panel {
                orderOut(window)
            }
        } else if let window = self.panel {
            orderOut(window)
        }
        popup = nil
    }
}


private final class ReactionsPopup {
    static let cornerRadius: CGFloat = 20

    static var systemSupportsGlass: Bool {
        if #available(macOS 26.0, *) {
            return System.liquidGlass && System.liquidGlassAvailable && LoomMenuPanel.supportsGlass
        }
        return false
    }

    let panel: LoomMenuPanel
    private let tint: CALayer?
    private let contentView: NSView
    private var animator: LoomFrameLink?
    var motion: LoomEmbeddedScreen?

    deinit {
        animator?.invalidate()
    }

    init(_ content: NSView, renderer: LoomView?, theme: TelegramPresentationTheme, material: String) {
        self.contentView = content
        let backdrop: LoomMenuPanel.Backdrop
        switch material {
        case "glass":
            backdrop = .glass
        case "blur":
            backdrop = .blur
        default:
            backdrop = .veil
        }
        let presentation = theme.colors
        if backdrop != .glass {
            let tint = CALayer()
            tint.backgroundColor = presentation.backdropColor(nativeGlass: false, blur: System.blurEnabled).cgColor
            tint.cornerRadius = Self.cornerRadius
            if #available(macOS 10.15, *) {
                tint.cornerCurve = .continuous
            }
            self.tint = tint
        } else {
            self.tint = nil
        }
        self.panel = LoomMenuPanel(
            content: content,
            backdrop: backdrop,
            dark: theme.colors.isDark,
            fill: PlatformColor.clear.cgColor,
            glassTint: presentation.glassTintColor?.cgColor,
            scale: System.backingScale,
            cornerRadius: ReactionsPopup.cornerRadius,
            rim: backdrop == .glass,
            shadow: backdrop == .glass ? .glassMenu : nil,
            glassHostsContent: false,
            rasterizesVeil: false
        )
        panel.frame = content.bounds
        panel.layer?.backgroundColor = nil
        content.layer?.isOpaque = false
        content.layer?.cornerRadius = Self.cornerRadius
        renderer?.layer?.cornerRadius = Self.cornerRadius
        renderer?.layer?.masksToBounds = true
        if #available(macOS 10.15, *) {
            content.layer?.cornerCurve = .continuous
            renderer?.layer?.cornerCurve = .continuous
        }
        content.layer?.opacity = 0
    }

    var usesGlass: Bool {
        return panel.backdrop == .glass
    }

    var containsMouse: Bool {
        guard let window = panel.window, let body = panel.bodyRect else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        return body.contains(panel.view.convert(point, from: nil)) && panel.view.hitTest(point) != nil
    }

    func initFake(_ bar: NSRect) {
        if usesGlass {
            panel.view.alphaValue = 0
            return
        }
        withoutLayerActions {
            panel.backdropRect = bar
            if let tint {
                tint.frame = bar
                panel.layer?.addSublayer(tint)
            }
        }
    }

    func carry(_ carried: [String: ReactionCarry]) {
        guard let motion, !carried.isEmpty else { return }
        let items: [Value] = carried.map { id, carry in
            ["id": .string(id), "start": ReactionPickerReveal.rectValue(carry.start), "end": ReactionPickerReveal.rectValue(carry.end)]
        }
        guard motion.handle("carry", [.list(items)]) else { return }
        for (id, carry) in carried {
            motion.view.mirrorKeyframes(of: "carry." + id, onto: carry.layer) { [weak motion, weak layer = carry.layer] in
                guard let motion, let layer else { return }
                motion.view.stopMirroringKeyframes(onto: layer)
            }
        }
    }

    func appearAnimated(from bar: NSRect) {
        Platform.current.compositor.begin(animated: false)
        if !usesGlass {
            CATransaction.setCompletionBlock { [weak panel] in
                guard let panel, let layer = panel.layer, panel.window?.isVisible == true else { return }
                let radius = ReactionsPopup.cornerRadius
                let shadow = LoomMenuShadowLayer(radius: 2, opacity: 0.2)
                let body = panel.bodyRect ?? panel.bounds
                shadow.update(shape: CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil), in: body)
                layer.insertSublayer(shadow, at: 0)
            }
        }
        panel.backdropRect = panel.bodyRect
        if let tint {
            tint.removeFromSuperlayer()
            contentView.layer?.backgroundColor = tint.backgroundColor
        }
        contentView.layer?.opacity = 1
        let contentBar = contentView.convert(bar, from: panel.view)
        if usesGlass {
            panel.view.alphaValue = 1
            if let reveal = ReactionPickerReveal(source: contentBar, target: contentView.bounds) {
                grow(reveal)
            }
            Platform.current.compositor.commit()
            return
        }
        let start = [ReactionPickerReveal.rectValue(contentBar), ReactionPickerReveal.rectValue(contentView.bounds), .bool(true), .double(Double(Self.cornerRadius))]
        if let motion, motion.handle("startReveal", start) {
            for case let target? in [contentView, panel.materialView] {
                _ = motion.view.mirrorKeyframes(of: "reveal", onto: target) { [weak motion, weak target] in
                    guard let motion, let target else { return }
                    motion.view.stopMirroringKeyframes(onto: target)
                }
            }
        } else {
            panel.view.alphaValue = 1
        }
        Platform.current.compositor.commit()
    }

    private func grow(_ reveal: ReactionPickerReveal) {
        guard let layer = contentView.layer, !Platform.current.accessibility.reduceMotion else { return }
        let mask = CALayer()
        mask.backgroundColor = PlatformColor.black.cgColor
        mask.cornerRadius = ReactionsPopup.cornerRadius
        if #available(macOS 10.15, *) {
            mask.cornerCurve = .continuous
        }
        let start = ProcessInfo.processInfo.systemUptime
        mask.frame = reveal.source
        layer.mask = mask
        panel.backdropRect = panel.view.convert(mask.frame, from: contentView)
        let animator = LoomScreenFrames.shared.link(maxFps: 0, { [weak self] _ in
            guard let self else { return }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let frame = elapsed < ReactionPickerReveal.duration ? reveal.frame(at: elapsed) : nil
            withoutLayerActions {
                if let frame {
                    mask.frame = frame
                    self.panel.backdropRect = self.panel.view.convert(frame, from: self.contentView)
                } else {
                    self.contentView.layer?.mask = nil
                    self.panel.backdropRect = self.panel.bodyRect
                    self.animator?.invalidate()
                    self.animator = nil
                }
            }
        })
        self.animator = animator
    }
}

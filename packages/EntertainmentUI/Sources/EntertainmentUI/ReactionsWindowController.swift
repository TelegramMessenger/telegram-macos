import Foundation
import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramMedia
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import AppAnalytics
import InputDataUI
import LoomUI

private var reactions: ReactionsWindowController?

public final class ReactionsWindowController : NSObject {
    
    
    private let emojies: LoomScreenController?
    private let emojiPanel: EmojiesPanel
    private let context: any AccountContextProtocol
    
    private var panel: Window?
    private let overlay = ReactionsEventShield()
    private var popup: ReactionsPopup?
    
    private var keyDisposable: Disposable?
    private var panelKeyDisposable: Disposable?
    private let readyDisposable = MetaDisposable()
    private var isClosed: Bool = false

    private func makeView(_ content: NSView, _ initialView: NSView, _ initialRect: NSRect, animated: Bool, theme: TelegramPresentationTheme, moveTop: Bool) -> (Window, ReactionsPopup) {
        
        let popup = ReactionsPopup(content, theme: theme)
        
        var wAdd: CGFloat = 0
        if initialView.frame.height != 60 {
            let offset = (initialView as? StickerFramesCollector)?.showMoreFrame.map { $0.minY - 8 } ?? 0
            wAdd = (initialView.frame.height - 60) + offset
            
            if moveTop {
                wAdd += 46
            }
        }
        
        let panel = MenuPanelWindow(contentRect: NSMakeRect(initialRect.minX - 10, initialRect.maxY - 320 + (initialRect.height + 20) - 32 + 36 - wAdd, 360, 340), styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        panel._canBecomeMain = false
        panel._canBecomeKey = false
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.name = self.name
        
        let contentView = FlippableView(frame: .zero)
        panel.contentView = contentView

        contentView.backgroundColor = .clear
        contentView.flip = false
        contentView.layer?.isOpaque = false
        
        
        popup.panel.frame = popup.panel.frame.offsetBy(dx: 20, dy: 20)
        contentView.addSubview(popup.panel)
        
        return (panel, popup)
        
    }

    private var onClose:(()->Void)?
    private let presentation: TelegramPresentationTheme
    private let name: String
    private let moveTop: Bool
    
    private let parentWindow: Window
    private let analyticsScreen: AnalyticsScreen?
    public init<Context: AccountContextProtocol>(_ context: Context, peerId: PeerId, selectedItems: [EmojiesSectionRowItem.SelectedItem], react: @escaping(StickerPackItem, NSRect?)->Void, reactLarge: ((StickerPackItem, NSRect?)->Void)? = nil, onClose:(()->Void)? = nil, presentation: TelegramPresentationTheme = theme, name: String = "", moveTop: Bool = false, mode: EmojiesControllerMode = .reactions, parentWindow: Window? = nil, orderedTags: [RecentReactionItem]? = nil, allowedReactions: [ContextReaction]? = nil) {
        self.parentWindow = parentWindow ?? context.window
        self.context = context
        self.presentation = presentation
        self.onClose = onClose
        self.name = name
        self.moveTop = moveTop
        let emojiPanel = EmojiesPanel(selectedItems: selectedItems)
        self.emojiPanel = emojiPanel
        self.emojies = EmojiesController(context, mode: context.peerId == peerId ? .defaultTags : mode, panel: emojiPanel, presentation: presentation, orderedTags: orderedTags, allowedReactions: allowedReactions, popupMaterial: ReactionsPopup.material)
        switch context.peerId == peerId ? .defaultTags : mode {
        case .reactions, .defaultTags:
            self.analyticsScreen = AnalyticsScreen.chatReactionPicker
        case .messageEffects:
            self.analyticsScreen = AnalyticsScreen.chatMessageEffectPicker
        default:
            self.analyticsScreen = nil
        }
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

    public func show(_ initialView: NSView & StickerFramesCollector, animated: Bool = true) {
        guard emojies != nil else { return }
        reactions?.close(animated: false)
        
        reactions = self
        
        self.ready(initialView, animated: animated)
       
    }
    
    private func ready(_ initialView: NSView & StickerFramesCollector, animated: Bool) {
        
        guard NSScreen.main != nil, let emojies, let initialWindow = initialView.window else {
            return
        }
        let initialScreenRect = initialWindow.convertToScreen(initialView.convert(initialView.bounds, to: nil))
        
                
        
        emojies.view.frame = emojies.view.bounds
        let (panel, popup) = makeView(emojies.view, initialView, initialScreenRect, animated: animated, theme: self.presentation, moveTop: moveTop)
        
        self.popup = popup
        panel.makeKeyAndOrderFront(nil)
        
        if parentWindow.level.rawValue >= NSWindow.Level.popUpMenu.rawValue {
            panel.order(.above, relativeTo: parentWindow.windowNumber)
        } else {
            panel.order(.below, relativeTo: initialWindow.windowNumber)
        }
        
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
        }, with: self, for: .leftMouseUp, priority: .supreme)
        
        parentWindow.set(handler: { [weak self] _ in
            self?.close(animated: true)
            return .invoked
        }, with: self, for: .Escape, priority: .supreme)
        
        var isInteracted: Bool = false

        
        parentWindow.set(mouseHandler: { event in
            isInteracted = true
            return .rejected
        }, with: self, for: .leftMouseDown, priority: .supreme)
        
        parentWindow.set(mouseHandler: { [weak self] event in
            if isInteracted {
                self?.close(animated: true)
            }
            let was = isInteracted
            isInteracted = true
            return !was ? .rejected : .invoked
        }, with: self, for: .leftMouseUp, priority: .supreme)

        parentWindow.set(mouseHandler: { event in
            isInteracted = true
            return .rejected
        }, with: self, for: .rightMouseDown, priority: .supreme)

        parentWindow.set(mouseHandler: { [weak self] event in
            if isInteracted {
                self?.close(animated: true)
            }
            let was = isInteracted
            isInteracted = true
            return !was ? .rejected : .invoked
        }, with: self, for: .rightMouseUp, priority: .supreme)
        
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
        
        let barInInitial = NSMakeRect(10, 5, initialView.frame.width - 20, initialView.frame.height - 20)
        let barInScreen = initialWindow.convertToScreen(initialView.convert(barInInitial, to: nil))
        popup.initFake(popup.panel.convert(panel.convertFromScreen(barInScreen), from: nil))

        overlay.frame = parentWindow.bounds
        overlay.autoresizingMask = [.width, .height]
        parentWindow.contentView?.addSubview(overlay)

        
        let ready = emojies.ready.get() |> take(1)
        readyDisposable.set(ready.start(next: { [weak popup, weak initialView, weak self, weak emojies] _ in
            guard let popup, let initialView, initialView.window != nil, let self, !self.isClosed, let emojies, let panel = self.panel else {
                return
            }
            if panel.isVisible {
                panel._canBecomeMain = true
                panel.makeMain()
            }
            AppMenu.closeAll()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let sources = initialView.collect().compactMap { source in
                ReactionPickerReveal.screenFrame(of: source.layer, in: initialView).map { (source, $0) }
            }
            let movesUp = initialScreenRect.origin.y - 200 < 0
            initialView.revealDidStart()
            if movesUp {
                panel.setFrame(panel.frame.offsetBy(dx: 0, dy: 100), display: false)
            }
            popup.appearAnimated(from: popup.panel.convert(panel.convertFromScreen(barInScreen), from: nil))
            emojies.view.layoutSubtreeIfNeeded()
            emojies.loomView?.updateNow()
            let carried = self.emojiPanel.carryReactions?(sources) ?? [:]
            initialView.removeFromSuperview()
            emojies.handle("playAppearance", [.record(carried), .bool(!movesUp)])
            CATransaction.commit()

            if self.moveTop {
                if let menu = contextOnScreen() {
                    menu.setFrame(menu.frame.offsetBy(dx: 0, dy: -216), display: true, animate: false)
                }
            }
            
        }))
        
    }
    
    deinit {
        readyDisposable.dispose()
        panelKeyDisposable?.dispose()
        keyDisposable?.dispose()
    }
    
    private func close(animated: Bool = false) {
        guard !isClosed else { return }
        isClosed = true
        readyDisposable.dispose()

        self.onClose?()
        Analytics.shared.screens.hideStandalone(owner: self)
        
        self.overlay.removeFromSuperview()
        self.context.window.removeAllHandlers(for: self)
        self.parentWindow.removeAllHandlers(for: self)
        self.panel?.removeAllHandlers(for: self)
        AppMenu.closeAll()
        
        var panel: Window? = self.panel
        let parentWindow = self.parentWindow
        if animated {
            if let popup = self.popup, !popup.usesGlass {
                popup.panel.layer?.rasterizationScale = System.backingScale
                popup.panel.layer?.shouldRasterize = true
            }
            panel?.contentView?.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                if let window = panel {
                    let wasMain = window.isMainWindow
                    window.orderOut(nil)
                    if wasMain {
                        restoreMainWindow(after: window, preferred: parentWindow)
                    }
                }
                panel = nil
            })
        } else if let window = self.panel {
            let wasMain = window.isMainWindow
            window.orderOut(nil)
            if wasMain {
                restoreMainWindow(after: window, preferred: parentWindow)
            }
        }
        popup = nil
        reactions = nil
    }
}


private final class ReactionsEventShield: NSView {
    private var area: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area {
            removeTrackingArea(area)
            self.area = nil
        }
        guard window != nil else { return }
        let area = NSTrackingArea(rect: bounds, options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.area = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {}

    override func rightMouseUp(with event: NSEvent) {}

    override func mouseMoved(with event: NSEvent) {}

    override func mouseEntered(with event: NSEvent) {}

    override func mouseExited(with event: NSEvent) {}
}

private final class ReactionsRevealClipView: NSView {
    override var isFlipped: Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard hit != nil,
              let revealedFrame = layer?.mask?.presentation()?.frame else { return hit }
        return revealedFrame.contains(convert(point, from: superview)) ? hit : nil
    }
}

private final class ReactionsPopup {
    static let cornerRadius: CGFloat = 20

    static var material: String {
        if #available(macOS 26.0, *), System.liquidGlass, System.liquidGlassAvailable, LoomMenuPanel.supportsGlass {
            return "glass"
        }
        return System.blurEnabled ? "blur" : "plain"
    }

    let panel: LoomMenuPanel
    private let clip: ReactionsRevealClipView
    private let contentView: NSView
    private var animator: ConstantDisplayLinkAnimator?

    deinit {
        animator?.invalidate()
    }

    init(_ content: NSView, theme: TelegramPresentationTheme) {
        let clip = ReactionsRevealClipView(frame: .zero)
        self.clip = clip
        self.contentView = content
        let backdrop: LoomMenuPanel.Backdrop
        switch ReactionsPopup.material {
        case "glass":
            backdrop = .glass
        case "blur":
            backdrop = .blur
        default:
            backdrop = .veil
        }
        clip.wantsLayer = true
        clip.autoresizesSubviews = false
        clip.layer?.isOpaque = false
        clip.addSubview(content)
        let presentation = AppMenu.Presentation(colors: theme.colors)
        if backdrop != .glass {
            clip.layer?.backgroundColor = presentation.backdropColor(nativeGlass: false, blur: System.blurEnabled).cgColor
        }
        self.panel = LoomMenuPanel(
            content: clip,
            backdrop: backdrop,
            dark: theme.colors.isDark,
            fill: NSColor.clear.cgColor,
            glassTint: presentation.glassTintColor,
            scale: System.backingScale,
            cornerRadius: ReactionsPopup.cornerRadius,
            rim: backdrop == .glass,
            shadow: backdrop == .glass ? .glassMenu : nil,
            glassHostsContent: false,
            rasterizesVeil: false
        )
        panel.frame = content.bounds
        panel.layer?.backgroundColor = nil
        content.layer?.cornerRadius = ReactionsPopup.cornerRadius
        if #available(macOS 10.15, *) {
            content.layer?.cornerCurve = .continuous
        }
        content.layer?.opacity = 0
    }

    var usesGlass: Bool {
        return panel.backdrop == .glass
    }

    var containsMouse: Bool {
        guard let window = panel.window, let hit = window.contentView?.hitTest(window.mouseLocationOutsideOfEventStream) else { return false }
        return hit === panel || hit.isDescendant(of: panel)
    }

    func initFake(_ bar: NSRect) {
        if usesGlass {
            panel.alphaValue = 0
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.bodyRect = bar
        contentView.frame = NSRect(origin: NSMakePoint(-bar.minX, -bar.minY), size: panel.bounds.size)
        CATransaction.commit()
    }

    func appearAnimated(from bar: NSRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !usesGlass {
            CATransaction.setCompletionBlock { [weak panel] in
                guard let panel, let layer = panel.layer, panel.window?.isVisible == true else { return }
                let radius = ReactionsPopup.cornerRadius
                let shadow = LoomMenuShadowLayer(radius: 2, opacity: 0.2)
                shadow.update(shape: CGPath(roundedRect: panel.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil), in: panel.bounds)
                layer.insertSublayer(shadow, at: 0)
            }
        }
        panel.bodyRect = nil
        contentView.frame = panel.bounds
        contentView.layer?.opacity = 1
        let reveal = ReactionPickerReveal(source: bar, target: panel.bounds)
        if usesGlass {
            panel.alphaValue = 1
            grow(reveal)
            CATransaction.commit()
            return
        }
        if let layer = clip.layer {
            reveal.animateMask(on: layer)
        }
        if let layer = panel.materialView?.layer {
            reveal.animateMaterial(on: layer)
        }
        CATransaction.commit()
    }

    private func grow(_ reveal: ReactionPickerReveal) {
        guard let layer = clip.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let mask = CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        mask.cornerRadius = ReactionsPopup.cornerRadius
        if #available(macOS 10.15, *) {
            mask.cornerCurve = .continuous
        }
        let start = CACurrentMediaTime()
        mask.frame = reveal.frame(at: 0)
        layer.mask = mask
        panel.backdropRect = mask.frame
        let animator = ConstantDisplayLinkAnimator(framesPerSecond: .max, update: { [weak self] _ in
            guard let self else { return }
            let elapsed = CACurrentMediaTime() - start
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if elapsed < ReactionPickerReveal.duration {
                mask.frame = reveal.frame(at: elapsed)
                self.panel.backdropRect = mask.frame
            } else {
                self.clip.layer?.mask = nil
                self.panel.backdropRect = nil
                self.animator?.invalidate()
                self.animator = nil
            }
            CATransaction.commit()
        })
        self.animator = animator
        animator.isPaused = false
    }
}

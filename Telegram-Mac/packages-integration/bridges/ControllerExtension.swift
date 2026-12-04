import Cocoa
import TGUIKit
#if SHARE
import TelegramUtilsShare
typealias TelegramGenericViewController<T: NSView> = TelegramUtilsShare.TelegramGenericViewController<T, AccountContext>
#else
import TelegramUtils
import TelegramContext
import TelegramMediaUtils
import LoomUI
typealias TelegramGenericViewController<T: NSView> = TelegramUtils.TelegramGenericViewController<T, AccountContext>
#endif

func installTelegramUtilsHooks() {
    installTelegramContextHooks(.init(peerTitle: { $0.displayTitle }))
    #if SHARE
    TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { $0.displayLetters }, peerIsForum: { $0.isForum }, peerCompactTitle: { $0.compactDisplayTitle }, repliesPeerId: { repliesPeerId }))
    #else
    TelegramUtilsHooks.install(.init(animationsAreLite: { isLite(.animations) }, isLite: { isLite($0) }, peerTitle: { $0.displayTitle }, peerLetters: { $0.displayLetters }, peerIsForum: { $0.isForum }, peerCompactTitle: { $0.compactDisplayTitle }, repliesPeerId: { repliesPeerId }, topicFile: { title, color, general in
        makeForumTopicIconFile(title: title, iconColor: color, isGeneral: general)
    }, topicImage: { title, backgroundColors, strokeColors in
        makeTopicIcon(title, bgColors: backgroundColors, strokeColors: strokeColors)
    }, generalTopicImage: { resource, scale in
        makeGeneralTopicIcon(resource, scale: scale)
    }))
    #endif
}

#if !SHARE
extension ViewController: LoomSplitPane {
    public var splitPaneView: NSView { view }
    public var splitPaneIsLoaded: Bool { isLoaded() }
    public var splitPaneInsets: NSEdgeInsets { insets }
    public func splitPanePrepare(frame: NSRect) { _frameRect = frame }
    public func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) {
        setSlotInsets(leading: leading, trailing: trailing, relayout: true)
    }
    public func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat, relayout: Bool) {
        setSlotInsets(leading: leading, trailing: trailing, relayout: relayout)
    }
    public func splitPaneWillAppear(_ animated: Bool) { viewWillAppear(animated) }
    public func splitPaneDidAppear(_ animated: Bool) { viewDidAppear(animated) }
    public func splitPaneWillDisappear(_ animated: Bool) { viewWillDisappear(animated) }
    public func splitPaneDidDisappear(_ animated: Bool) { viewDidDisappear(animated) }
    public func splitPaneSetOverlayMode(_ overlay: Bool) { (self as? TrailingOverlayAdaptable)?.setTrailingOverlayMode(overlay) }
    public func splitPaneDismissOverlay() { (self as? TrailingOverlayAdaptable)?.dismissTrailingOverlay() }
}

extension LoomSplitView: @retroactive AppearanceViewProtocol {
    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        for subview in subviews {
            if let subview = subview as? AppearanceViewProtocol {
                subview.updateLocalizationAndTheme(theme: theme)
            } else {
                for child in subview.subviews {
                    (child as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
                }
            }
        }
    }
}

extension SplitViewState {
    var loom: LoomSplitState { LoomSplitState(rawValue: rawValue) ?? .none }
}

extension LoomSplitState {
    var legacy: SplitViewState { SplitViewState(rawValue: rawValue) ?? .none }
}

extension ViewController: LoomSplitTrailingOwner {
    public var splitOwnerIsCovered: Bool {
        guard let navigation = navigationController, navigation.index(of: self) != nil else { return false }
        return navigation.controller !== self
    }
    public var splitOwnerNavigationMinY: CGFloat { navigationController?.view.frame.minY ?? 0 }
    public func splitTrailingHost(reservedWidth: CGFloat?) -> NSView? {
        guard let navigation = navigationController, navigation.index(of: self) != nil else { return nil }
        return navigation.trailingContentHost(for: self, reservedWidth: reservedWidth)
    }
}
#endif

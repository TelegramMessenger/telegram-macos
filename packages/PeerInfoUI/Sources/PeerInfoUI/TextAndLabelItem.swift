import Cocoa
import TGUIKit
import TelegramCore
import Translate
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import LocalAnimations
import Localization
import ChatUI
import ProxyUI
import ChatModeTypes
import InlineStickerLayer
import ColorPalette

private let launchAppButtonHeight: CGFloat = 40
private let launchAppButtonInset: CGFloat = 10

public class TextAndLabelItem: GeneralRowItem {


    
    private let label: NSAttributedString
    private let valueText: NSAttributedString
    private let profileShowsCopyButton: Bool
    private var profileAppearance: PeerInfoCardAppearance?

    var showsCopyButton: Bool {
        return gift != nil || (profileShowsCopyButton && _copyToClipboard != nil)
    }
    let profileStyle: Bool

    var accessibilityFieldName: String {
        return label.string.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    var labelLayout:(TextNodeLayout, TextNode)?
    var textLayout:TextViewLayout
    let isTextSelectable:Bool
    let callback:()->Void
    let canCopy: Bool
    
    
    var hasMore: Bool? = true {
        didSet {
            if hasMore == nil {
                textLayout.maximumNumberOfLines = 0
                textLayout.cutout = nil
                _ = makeSize(width, oldWidth: 0)
                
                if let table = self.table {
                    table.enumerateItems { item -> Bool in
                        item.table?.reloadData(row: item.index, animated: true)
                        return true
                    }
                }

            }
        }
    }
    
    private let moreText: NSAttributedString
    let moreLayout: TextViewLayout
    private let descriptionText: NSAttributedString?
    let descriptionLayout: TextViewLayout?
    let copyMenuText: String
    let _copyToClipboard:(()->Void)?
    let accentColor: NSColor
    let hideText: Bool?
    let toggleHide:(()->Void)?
    let _borderColor: NSColor
    let gift: (()->Void)?
    let qrCode: ((Control)->Void)?
    let launchApp: (()->Void)?
    let launchAppTitle: String?
    let canTranslate: Bool
    let context: (any AccountContextProtocol)?
    private let added_contextItems: [ContextMenuItem]
    public init(_ initialSize:NSSize, stableId:AnyHashable, label:String, copyMenuText: String, labelColor: NSColor = theme.colors.accent, textColor: NSColor = theme.colors.text, backgroundColor: NSColor = theme.colors.background, text:String, context: (any AccountContextProtocol)?, viewType: GeneralViewType = .legacy, profileStyle: Bool = false, profileShowsCopyButton: Bool = true, detectLinks:Bool = false, onlyInApp: Bool = false, isTextSelectable:Bool = true, callback:@escaping ()->Void = {}, openInfo:((PeerId, Bool, MessageId?, ChatInitialAction?)->Void)? = nil, hashtag:((String)->Void)? = nil, selectFullWord: Bool = false, canCopy: Bool = true, _copyToClipboard:(()->Void)? = nil, textFont: NSFont = .normal(.title), hideText: Bool? = nil, toggleHide: (()->Void)? = nil, accentColor: NSColor = theme.colors.accent, borderColor: NSColor = theme.colors.border, linkInteractions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor(), contextItems:[ContextMenuItem] = [], gift: (()->Void)? = nil, launchApp:(()->Void)? = nil, launchAppTitle: String? = nil, canTranslate: Bool = false, description: String? = nil, entities: [MessageTextEntity] = [], qrCode: ((Control)->Void)? = nil) {
        self.profileStyle = profileStyle
        self.profileShowsCopyButton = profileShowsCopyButton
        self.callback = callback
        self.qrCode = qrCode
        self.launchApp = launchApp
        self.launchAppTitle = launchAppTitle
        self.accentColor = accentColor
        self.hideText = hideText
        self.added_contextItems = contextItems
        self.toggleHide = toggleHide
        self.isTextSelectable = isTextSelectable
        self.copyMenuText = copyMenuText
        self._borderColor = borderColor
        self.canTranslate = canTranslate
        self.context = context
        self.gift = gift
        let profileLabelColor = labelColor == theme.colors.accent || labelColor == theme.colors.text ? theme.colors.grayText : labelColor
        self.label = NSAttributedString.initialize(string: profileStyle ? label.localizedLowercase : label, color: profileStyle ? profileLabelColor : labelColor, font: .normal(.text))
        var attr = NSMutableAttributedString()
        if !entities.isEmpty, let context, let openInfo {
            attr = ChatMessageItem.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: 13, openInfo: openInfo, isDark: theme.colors.isDark, bubbled: false).mutableCopy() as! NSMutableAttributedString
            InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: entities, isPremium: context.isPremium)
        } else {
            var text = text.trimmed.fullTrimmed
            text = hideText == true ? Array(repeating: "*", count: text.count / 2).joined() : text
            _ = attr.append(string: text, color: textColor, font: textFont)
            if detectLinks, let context = context {
                ChatHistoryLink.detectLinks(attr, type: [.Links, .Hashtags, .Mentions, .Ton], onlyInApp: onlyInApp, context: context, color: theme.colors.link, openInfo: openInfo, hashtag: hashtag, applyProxy: { settings in
                    applyExternalProxy(settings, accountManager: context.sharedContext.accountManager)
                })
            }
        }
        self.canCopy = canCopy
        if canCopy {
            self._copyToClipboard = _copyToClipboard
        } else {
            self._copyToClipboard = nil
        }
        
        if let description {
            let text = NSAttributedString.initialize(string: description, color: theme.colors.grayText, font: .normal(.short))
            self.descriptionText = text
            self.descriptionLayout = .init(text)
            self.descriptionLayout?.measure(width: .greatestFiniteMagnitude)
        } else {
            self.descriptionText = nil
            self.descriptionLayout = nil
        }
        
        self.valueText = NSAttributedString(attributedString: attr)
        textLayout = TextViewLayout(valueText, maximumNumberOfLines: 0, alwaysStaticItems: !detectLinks)
        textLayout.interactions = linkInteractions
        textLayout.selectWholeText = !detectLinks
        if selectFullWord {
            textLayout.interactions.copy = {
                copyToClipboard(text)
                return true
            }
        }
        
        var showFull:(()->Void)? = nil
        
        let moreAttr = parseMarkdownIntoAttributedString(strings().peerInfoShowMoreText, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.title), textColor: textColor), bold: MarkdownAttributeSet(font: .bold(.title), textColor: textColor), link: MarkdownAttributeSet(font: .normal(.title), textColor: theme.colors.link), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(contents, { _ in
                showFull?()
            }))
        }))
        self.moreText = moreAttr
        self.moreLayout = TextViewLayout(moreAttr, alignment: .right)
        self.moreLayout.interactions = LinkHooks.shared.globalLinkExecutor()
        
        
        self.moreLayout.measure(width: .greatestFiniteMagnitude)
        super.init(initialSize,stableId: stableId, type: .none, viewType: viewType, action: callback, drawCustomSeparator: true, backgroundColor: backgroundColor)
        
        showFull = { [weak self] in
            self?.hasMore = nil
        }
    }
    
    public override var borderColor: NSColor {
        return _borderColor
    }
    
    public override func viewClass() -> AnyClass {
        return TextAndLabelRowView.self
    }
    
    var textWidth:CGFloat {
        switch viewType {
        case .legacy:
            return width - inset.left - inset.right - (showsCopyButton ? 30 : 0) - (qrCode != nil ? 30 : 0)
        case let .modern(_, inner):
            return blockWidth - inner.left - inner.right - (showsCopyButton ? 30 : 0) - (qrCode != nil ? 30 : 0)
        }
    }

    public override var blockWidth: CGFloat {
        return profileStyle ? PeerInfoCardAppearance.cardWidth(for: width) : super.blockWidth
    }

    func updateProfileText(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        textLayout.setAttributedString(appearance.map { $0.colorize(valueText, with: .white) } ?? valueText)
        moreLayout.setAttributedString(appearance.map { $0.colorize(moreText, with: .white) } ?? moreText)
        moreLayout.measure(width: .greatestFiniteMagnitude)
        if let descriptionText, let descriptionLayout {
            descriptionLayout.setAttributedString(appearance.map { $0.colorize(descriptionText, with: $0.label) } ?? descriptionText)
            descriptionLayout.measure(width: .greatestFiniteMagnitude)
        }
        _ = makeSize(width, oldWidth: width)
    }

    var isProfileLaunchButtonOnly: Bool {
        profileStyle && launchApp != nil && label.length == 0 && valueText.length == 0
    }

    public override var accessibilityLabel: String? {
        isProfileLaunchButtonOnly ? (launchAppTitle ?? strings().botInfoOpenApp) : super.accessibilityLabel
    }

    public override var accessibilityRole: NSAccessibility.Role? {
        isProfileLaunchButtonOnly ? .button : super.accessibilityRole
    }

    public override var accessibilityIncludesChildren: Bool {
        !isProfileLaunchButtonOnly && super.accessibilityIncludesChildren
    }

    public override func accessibilityPerformPress() -> Bool {
        guard isProfileLaunchButtonOnly else { return super.accessibilityPerformPress() }
        launchApp?()
        return true
    }

    public override var height: CGFloat {
        if isProfileLaunchButtonOnly {
            return launchAppButtonHeight + launchAppButtonInset * 2
        }
        var height: CGFloat = 0
        switch viewType {
        case .legacy:
            height = labelsHeight + 20
        case let .modern(_, insets):
            height = labelsHeight + insets.top + insets.bottom - 4
        }
        
        if launchApp != nil {
            height += launchAppButtonHeight + launchAppButtonInset
        }
        return height
    }
    
    var labelsHeight:CGFloat {
        var inset:CGFloat = 0
        if let labelLayout = labelLayout {
            inset = labelLayout.0.size.height
        }
        return (textLayout.layoutSize.height + inset + 4)
    }
    
    var textY:CGFloat {
        return labelY + (labelLayout?.0.size.height ?? 0) + 4
    }
    
    var labelY:CGFloat {
        if let _ = launchApp {
            return 8
        } else {
            return (height - labelsHeight) / 2.0
        }
    }
    
    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        if !canCopy {
            return .single([])
        } else {
            
            var items: [ContextMenuItem] = []
            
            
            items.append(ContextMenuItem(self.copyMenuText, handler: { [weak self] in
                if let strongSelf = self {
                    if let _copyToClipboard = strongSelf._copyToClipboard {
                        _copyToClipboard()
                    } else {
                        copyToClipboard(strongSelf.textLayout.attributedString.string)
                        if let window = strongSelf.table?.window as? Window {
                            showModalText(for: window, text: strings().shareLinkCopied)

                        }
                    }
                }
            }, itemImage: MenuAnimation.menu_copy.value))
            
            let text = self.textLayout.attributedString.string
            
            if canTranslate, let context = context {
                let fromLang = Translate.detectLanguage(for: text)
                let toLang = context.sharedContext.baseSettings.doNotTranslate.union([appAppearance.languageCode])
                
                if fromLang == nil || !toLang.contains(fromLang!) {
                    items.append(ContextMenuItem.init(strings().peerInfoTranslate, handler: {
                        PeerInfoNavigationHooks.shared.showTranslateModal(context, fromLang, appAppearance.languageCode, text)
                    }, itemImage: MenuAnimation.menu_translate.value))
                }
            }
            
            items.append(contentsOf: added_contextItems)
            
            return .single(items)
        }
       
    }
//
    public override func makeSize(_ width: CGFloat, oldWidth:CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        textLayout.measure(width: textWidth)
        
        if hasMore != nil {
            hasMore = textLayout.numberOfLines > 3
        }
        if hasMore == true {
            textLayout.fitToLines(3)
        }
        
        let labelText = profileAppearance.map { $0.colorize(label, with: $0.label) } ?? label
        labelLayout = TextNode.layoutText(maybeNode: nil, labelText, nil, 1, .end, NSMakeSize(textWidth, .greatestFiniteMagnitude), nil, false, .left)
        return result
    }
    
}

class TextAndLabelRowView: GeneralRowView, PeerInfoColoredRow {
    private var profileAppearance: PeerInfoCardAppearance?

    var profileCardContainer: GeneralRowContainerView? {
        return (item as? TextAndLabelItem)?.profileStyle == true ? containerView : nil
    }

    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?) {
        guard let item = item as? TextAndLabelItem, item.profileStyle else { return }
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        if appearance == nil {
            containerView.setBackgroundGradient(nil)
        }
        item.updateProfileText(appearance)
        labelView.set(text: item.textLayout, context: item.context)
        descView?.update(item.descriptionLayout)
        moreView?.setNeedsDisplayLayer()
        updateColors()
    }
    private let containerView = GeneralRowContainerView(frame: NSZeroRect)
    private let separatorLayer = SimpleLayer()
    private var labelView:InteractiveTextView = InteractiveTextView()
    private var moreView: TextView?
    private var descView: TextView?
    private var shadowView: ShadowView?

    func updateProfileMoreBackground(_ colorAt: (CGFloat) -> NSColor) {
        guard let moreView, let shadowView else { return }
        let background = colorAt(moreView.frame.midY)
        if shadowView.shadowBackground != background {
            shadowView.shadowBackground = background
            moreView.background = background
        }
    }

    private var copyView: ImageButton?
    private var qrView: ImageButton?
    private var toggleVisibility: ImageButton?
    override func draw(_ layer: CALayer, in ctx: CGContext) {
        
        if let item = item as? TextAndLabelItem, let label = item.labelLayout, layer == containerView.layer {
            switch item.viewType {
            case .legacy:
                label.1.draw(NSMakeRect(item.inset.left, item.labelY, label.0.size.width, label.0.size.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: backdorColor)
            case let .modern(_, insets):
                label.1.draw(NSMakeRect(insets.left, item.labelY, label.0.size.width, label.0.size.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: backdorColor)
            }
        }
        
    }
    
    
    
    private func updateSeparator(_ item: TextAndLabelItem) {
        let frame: NSRect?
        switch item.viewType {
        case .legacy:
            frame = item.drawCustomSeparator ? NSMakeRect(item.inset.left, containerView.frame.height - .borderSize, containerView.frame.width - item.inset.left - item.inset.right, .borderSize) : nil
        case let .modern(position, insets):
            frame = position.border ? NSMakeRect(insets.left, containerView.frame.height - .borderSize, containerView.frame.width - insets.left - insets.right, .borderSize) : nil
        }
        separatorLayer.isHidden = frame == nil
        if let frame {
            separatorLayer.frame = frame
        }
        separatorLayer.backgroundColor = (profileAppearance?.separator ?? item.borderColor).cgColor
    }

    override var backdorColor: NSColor {
        if let item = item as? TextAndLabelItem {
            return profileAppearance == nil ? item.backgroundColor : .clear
        } else {
            return theme.colors.background
        }
    }
    override func updateColors() {
        if let item = item as? TextAndLabelItem {
            self.labelView.backgroundColor = backdorColor
            self.containerView.backgroundColor = backdorColor
            self.background = item.viewType.rowBackground
            self.updateSeparator(item)
            self.containerView.needsDisplay = true
            let moreBackground = profileAppearance?.fill ?? backdorColor
            shadowView?.shadowBackground = moreBackground
            moreView?.background = moreBackground
            let iconColor = profileAppearance == nil ? item.accentColor : .white
            qrView?.set(image: TelegramThemeHooks.shared.image(.iconWalletQR).precomposed(iconColor), for: .Normal)
            copyView?.set(image: TelegramThemeHooks.shared.image(item.gift != nil ? .iconGiftBirthday : .iconFastCopyLink).precomposed(iconColor), for: .Normal)
        }
    }
    
    override func mouseUp(with event: NSEvent) {
        if mouseInside(), containerView.frame.contains(convert(event.locationInWindow, from: nil)) {
            if let item = item as? TextAndLabelItem {
                item.action()
            }
        } else {
            super.mouseUp(with: event)
        }
    }
    
    private var launchAppButton: TextButton?
    
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        containerView.addSubview(labelView)
        containerView.layer?.addSublayer(separatorLayer)
        
        self.addSubview(self.containerView)
        self.containerView.displayDelegate = self
        self.containerView.userInteractionEnabled = false
        
        labelView.set(handler: { [weak self] _ in
            if let item = self?.item as? TextAndLabelItem {
                item.action()
            }
        }, for: .Click)
    }
    
    private func insert(_ view: NSView, above anchors: [NSView?]) {
        let anchor = anchors.compactMap { $0 }.last(where: { $0.superview === self.containerView }) ?? labelView
        containerView.addSubview(view, positioned: .above, relativeTo: anchor)
    }
    
    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        if let item = item as? TextAndLabelItem {
            switch item.viewType {
            case .legacy:
                self.containerView.frame = bounds

                if let _ = item.labelLayout {
                    labelView.setFrameOrigin(item.inset.left, item.textY)
                } else {
                    labelView.centerY(x:item.inset.left)
                }
                
                if let label = item.labelLayout, let toggleVisibility {
                    toggleVisibility.setFrameOrigin(NSMakePoint(item.inset.left + label.0.size.width + 3, item.labelY))
                }
                if let copyView {
                    copyView.centerY(x: containerView.frame.width - copyView.frame.width - item.inset.left)
                }
                if let qrView {
                    let right = copyView?.frame.minX ?? (containerView.frame.width - item.inset.left)
                    qrView.centerY(x: right - qrView.frame.width - 4)
                }
            case let .modern(_, innerInsets):
                self.containerView.frame = NSMakeRect(floorToScreenPixels(backingScaleFactor, (frame.width - item.blockWidth) / 2), item.inset.top, item.blockWidth, frame.height - item.inset.bottom - item.inset.top)

                if let _ = item.labelLayout {
                    labelView.setFrameOrigin(innerInsets.left, item.textY)
                } else {
                    labelView.centerY(x: innerInsets.left)
                }
                
                if let label = item.labelLayout, let toggleVisibility {
                    toggleVisibility.setFrameOrigin(NSMakePoint(innerInsets.left + label.0.size.width + 3, item.labelY))
                }
                
                if let copyView {
                    copyView.centerY(x: containerView.frame.width - copyView.frame.width - innerInsets.right)
                }
                if let qrView {
                    let right = copyView?.frame.minX ?? (containerView.frame.width - innerInsets.right)
                    qrView.centerY(x: right - qrView.frame.width - 4)
                }

                let moreBottom = item.launchApp != nil ? labelView.frame.maxY + 1 : containerView.frame.height - innerInsets.bottom + 3
                if let moreView {
                    moreView.setFrameOrigin(NSMakePoint(containerView.frame.width - moreView.frame.width - innerInsets.right, moreBottom - moreView.frame.height))
                }
                shadowView?.frame = NSMakeRect(containerView.frame.width - 100 - innerInsets.right, moreBottom - 20, 120, 20)
                
                if let descView {
                    descView.setFrameOrigin(NSMakePoint(containerView.frame.width - descView.frame.width - innerInsets.right, innerInsets.top))
                }

            }
            self.updateSeparator(item)
            self.containerView.cornerRadius = item.profileStyle ? 26 : 20
            if item.profileStyle {
                self.containerView.setCorners(item.viewType.position.corners)
            } else {
                self.containerView.setCorners(item.viewType.corners)
            }

            if let launchAppButton {
                let inset = launchAppButtonInset
                let height = launchAppButtonHeight
                let y = containerView.bounds.height - height - inset
                launchAppButton.frame = NSMakeRect(inset, y, max(0, containerView.bounds.width - 2 * inset), height)
            }
        }
        
    }
    
    
    override func set(item:TableRowItem, animated:Bool = false) {
        super.set(item: item, animated: animated)
        
        if let item = item as? TextAndLabelItem {
            if !item.profileStyle {
                profileAppearance = nil
                containerView.setBackgroundGradient(nil)
            }
            item.updateProfileText(profileAppearance)
            labelView.userInteractionEnabled = item.canCopy
            labelView.textView.userInteractionEnabled = item.canCopy
            labelView.textView.isSelectable = item.isTextSelectable
            labelView.set(text: item.textLayout, context: item.context)
            let fieldName = item.accessibilityFieldName
            let content = item.textLayout.attributedString.string.trimmingCharacters(in: .whitespacesAndNewlines)
            labelView.setAccessibilityLabel(fieldName.isEmpty ? nil : fieldName)
            labelView.setAccessibilityValue(fieldName.isEmpty || content.isEmpty ? nil : content)
            
            if let hideText = item.hideText {
                let current: ImageButton
                if let view = self.toggleVisibility {
                    current = view
                } else {
                    current = ImageButton()
                    current.scaleOnClick = true
                    current.autohighlight = false
                    current.set(handler: { [weak self] _ in
                        if let item = self?.item as? TextAndLabelItem {
                            item.toggleHide?()
                        }
                    }, for: .Click)
                    self.toggleVisibility = current
                    insert(current, above: [labelView])
                }
                current.set(image: TelegramThemeHooks.shared.image(hideText ? .iconEyeOn : .iconEyeOff).precomposed(item.accentColor), for: .Normal)
                current.setAccessibilityLabel(hideText ? strings().voiceOverCommonShow : strings().voiceOverCommonHide)
                current.sizeToFit()
            } else if let view = self.toggleVisibility {
                view.removeFromSuperview()
                self.toggleVisibility = nil
            }
            
            if item.hasMore == true {
                let shadow: ShadowView
                if let view = self.shadowView {
                    shadow = view
                } else {
                    shadow = ShadowView()
                    self.shadowView = shadow
                    insert(shadow, above: [labelView, toggleVisibility])
                }
                shadow.shadowBackground = profileAppearance?.fill ?? theme.colors.background
                shadow.direction = .horizontal(true)
                
                let more: TextView
                if let view = self.moreView {
                    more = view
                } else {
                    more = TextView()
                    self.moreView = more
                    insert(more, above: [labelView, toggleVisibility, shadowView])
                }
                more.update(item.moreLayout)
                more.setFrameSize(NSMakeSize(item.moreLayout.layoutSize.width + 10, item.moreLayout.layoutSize.height))
                more.background = shadow.shadowBackground
            } else {
                shadowView?.removeFromSuperview()
                shadowView = nil
                moreView?.removeFromSuperview()
                moreView = nil
            }
            
            if item.showsCopyButton {
                let current: ImageButton
                if let view = self.copyView {
                    current = view
                } else {
                    current = ImageButton()
                    current.autohighlight = false
                    current.set(handler: { [weak self] _ in
                        if let item = self?.item as? TextAndLabelItem {
                            if let gift = item.gift {
                                gift()
                            } else {
                                item._copyToClipboard?()
                            }
                        }
                    }, for: .Click)
                    self.copyView = current
                    insert(current, above: [labelView, toggleVisibility, shadowView, moreView])
                }
                current.set(image: TelegramThemeHooks.shared.image(item.gift != nil ? .iconGiftBirthday : .iconFastCopyLink).precomposed(profileAppearance == nil ? item.accentColor : .white), for: .Normal)
                let action = item.gift != nil ? strings().voiceOverCommonGift : strings().voiceOverCommonCopy
                current.setAccessibilityLabel(item.accessibilityFieldName.isEmpty ? action : "\(action), \(item.accessibilityFieldName)")
                current.sizeToFit()
                current.scaleOnClick = true
            } else if let view = self.copyView {
                view.removeFromSuperview()
                self.copyView = nil
            }

            if item.qrCode != nil {
                let current: ImageButton
                if let view = self.qrView {
                    current = view
                } else {
                    current = ImageButton()
                    current.autohighlight = false
                    current.set(handler: { [weak self] control in
                        (self?.item as? TextAndLabelItem)?.qrCode?(control)
                    }, for: .Click)
                    self.qrView = current
                    insert(current, above: [labelView, toggleVisibility, shadowView, moreView])
                }
                current.set(image: TelegramThemeHooks.shared.image(.iconWalletQR).precomposed(profileAppearance == nil ? item.accentColor : .white), for: .Normal)
                current.setAccessibilityLabel(strings().voiceOverCommonQRCode)
                current.sizeToFit()
                current.scaleOnClick = true
            } else if let view = self.qrView {
                view.removeFromSuperview()
                self.qrView = nil
            }
            
            
            if let _ = item.launchApp {
                let current: TextButton
                if let view = self.launchAppButton {
                    current = view
                } else {
                    current = TextButton()
                    current.layer?.cornerRadius = 10
                    current.scaleOnClick = true
                    self.launchAppButton = current
                    containerView.addSubview(current)
                }
                current.removeAllHandlers()
                current.set(handler: { [weak item] _ in
                    item?.launchApp?()
                }, for: .Click)
                current.layer?.cornerRadius = item.profileStyle || item.launchAppTitle != nil ? launchAppButtonHeight / 2 : 10
                current.set(text: item.launchAppTitle ?? strings().botInfoOpenApp, for: .Normal)
                current.set(font: .medium(.text), for: .Normal)
                if item.isProfileLaunchButtonOnly {
                    current.set(background: .clear, for: .Normal)
                    current.setGlassEffect(tintColor: theme.colors.accent, interactive: false)
                } else {
                    current.set(background: theme.colors.accent, for: .Normal)
                }
                current.setGlassEffectHidden(!item.isProfileLaunchButtonOnly)
                current.set(color: theme.colors.underSelectedColor, for: .Normal)
                current.setFrameSize(NSMakeSize(item.blockWidth - 40, 40))
            } else if let view = self.launchAppButton {
                performSubviewRemoval(view, animated: animated)
                self.launchAppButton = nil
            }
            
            if let descriptionLayout = item.descriptionLayout {
                let current: TextView
                if let view = self.descView {
                    current = view
                } else {
                    current = TextView()
                    self.descView = current
                    current.userInteractionEnabled = false
                    current.isSelectable = false
                    containerView.addSubview(current)
                }
                current.update(descriptionLayout)
            } else if let descView {
                performSubviewRemoval(descView, animated: animated)
                self.descView = nil
            }
        }
        containerView.needsDisplay = true
        needsLayout = true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
}

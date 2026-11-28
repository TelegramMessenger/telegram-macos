import Foundation
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import PremiumStatusUI
import InputDataUI
import GeneralRows
import TelegramUtils
import TelegramContext
import TelegramTheme
import Localization
import AvatarUI
import AppAnalytics

func configureModalAlertButton(_ button: TextButton, title: String, presentation: TelegramPresentationTheme, isPrimary: Bool, isDestructive: Bool = false) {
    button.scaleOnClick = true
    button.disableActions()
    button.set(font: .medium(.text), for: .Normal)
    button.set(text: title, for: .Normal)
    button._thatFit = true
    let tint: NSColor?
    let foreground: NSColor
    if isPrimary && isDestructive && presentation.colors.parent.isMonochrome {
        let red = presentation.colors.redUI
        tint = red.blended(withFraction: 0.25, of: .black) ?? red
        foreground = .white
    } else {
        tint = isPrimary ? presentation.colors.accent : nil
        foreground = isPrimary ? presentation.colors.underSelectedColor : presentation.colors.darkGrayText
    }
    button.set(color: foreground, for: .Normal)
    button.set(background: .clear, for: .Normal)
    button.setGlassEffect(tintColor: tint, forceAppearance: presentation.appearance.glassAppearance)
    button.glassTintColor = tint
    button.layer?.masksToBounds = false
    button.layer?.borderWidth = 0
}

private final class ButtonsItem : GeneralRowItem {
    fileprivate let state: State
    fileprivate let secondAction:()->Void
    fileprivate let presentation: TelegramPresentationTheme
    public init(_ initialSize: NSSize, stableId: AnyHashable, presentation: TelegramPresentationTheme, state: State, action: @escaping()->Void, secondAction:@escaping()->Void) {
        self.state = state
        self.secondAction = secondAction
        self.presentation = presentation
        super.init(initialSize, stableId: stableId, action: action)
    }
    
    public override func viewClass() -> AnyClass {
        return ButtonsItemView.self
    }
    
    public override var height: CGFloat {
        return state.data.stacksButtons ? 110 : 60
    }
    
    
    public var actionEnabled: Bool {
        return state.actionEnabled
    }

}

private final class ButtonsItemView : GeneralRowView {
    private let button = TextButton(frame: .zero)
    
    private var secondButton: TextButton? = nil

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled, let children = super.accessibilityChildren() else {
            return super.accessibilityChildren()
        }
        let frameOf: (Any) -> NSRect = { ($0 as? NSAccessibilityProtocol)?.accessibilityFrame() ?? .zero }
        return children.enumerated().sorted { lhs, rhs in
            let left = frameOf(lhs.element).minX
            let right = frameOf(rhs.element).minX
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        
        self.layer?.masksToBounds = false
        
        addSubview(button)
        button.set(handler: { [weak self] _ in
            if let item = self?.item as? ButtonsItem {
                item.action()
            }
        }, for: .Click)
        
        button.scaleOnClick = true
        button._thatFit = true
        button.disableActions()
        button.layer?.masksToBounds = false
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    public override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? ButtonsItem else {
            return
        }
        
        
        self.button.userInteractionEnabled = item.actionEnabled
        self.button.isEnabled = item.actionEnabled
        self.button.alphaValue = item.actionEnabled ? 1 : 0.8
        
        if case let .confirm(string, _) = item.state.data.mode {
            let current: TextButton
            if let view = self.secondButton {
                current = view
            } else {
                current = TextButton()
                self.secondButton = current
                addSubview(current)
                
                current.set(handler: { [weak self] _ in
                    if let item = self?.item as? ButtonsItem {
                        item.secondAction()
                    }
                }, for: .Click)
            }
            
            configureModalAlertButton(current, title: string, presentation: item.presentation, isPrimary: false)
        } else if let view = self.secondButton {
            performSubviewRemoval(view, animated: animated)
            self.secondButton = nil
        }




        configureModalAlertButton(button, title: item.state.data.ok, presentation: item.presentation, isPrimary: true, isDestructive: item.state.data.isDestructive)
        
        needsLayout = true
                
    }
    
    public override var backdorColor: NSColor {
        return .clear
    }
    
    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        
        
        if let second = self.secondButton, (item as? ButtonsItem)?.state.data.stacksButtons == true {
            let width = size.width - 40
            transition.updateFrame(view: button, frame: NSMakeRect(20, 0, width, 40))
            transition.updateFrame(view: second, frame: NSMakeRect(20, 50, width, 40))
        } else if let second = self.secondButton {
            let btnwidth = floor((size.width - 40 - 10) / 2)
            
            button.sizeToFit(NSMakeSize(20, 0))
            second.sizeToFit(NSMakeSize(20, 0))
            
            let effectiveOk = button.frame.width
            let effectiveSecond = second.frame.width

            var btnRect: NSRect
            var secondRect: NSRect
            if effectiveOk > btnwidth {
                btnRect = CGRect(origin: CGPoint(x: frame.width - effectiveOk - 20, y: size.height - 20 - 40), size: CGSize(width: effectiveOk, height: 40))
                secondRect = CGRect(origin: CGPoint(x: 20, y: size.height - 20 - 40), size: CGSize(width: frame.width - 40 - effectiveOk - 10, height: 40))
            } else if effectiveSecond > btnwidth {
                secondRect = CGRect(origin: CGPoint(x: 20, y: size.height - 20 - 40), size: CGSize(width: effectiveSecond, height: 40))
                btnRect = CGRect(origin: CGPoint(x: secondRect.maxX, y: size.height - 20 - 40), size: CGSize(width: frame.width - 40 - effectiveSecond - 10, height: 40))
            } else {
                secondRect = CGRect(origin: CGPoint(x: 20, y: size.height - 20 - 40), size: CGSize(width: btnwidth, height: 40))
                btnRect = CGRect(origin: CGPoint(x: secondRect.maxX + 10, y: size.height - 20 - 40), size: CGSize(width: btnwidth, height: 40))
            }
            ContainedViewLayoutTransition.immediate.updateFrame(view: button, frame: btnRect)
            ContainedViewLayoutTransition.immediate.updateFrame(view: second, frame: secondRect)

        } else {
            ContainedViewLayoutTransition.immediate.updateFrame(view: button, frame: CGRect(origin: CGPoint(x: 20, y: size.height - 20 - 40), size: CGSize(width: size.width - 40, height: 40)))
        }
        
    }
}

private final class Arguments {
    public let presentation: TelegramPresentationTheme
    public let action: ()->Void
    public let toggle: (Int)->Void
    public let secondAction:()->Void
    public let updateDatas:()->Void
    public init(presentation: TelegramPresentationTheme, action: @escaping()->Void, toggle: @escaping(Int)->Void, secondAction:@escaping()->Void, updateDatas:@escaping()->Void) {
        self.presentation = presentation
        self.action = action
        self.toggle = toggle
        self.secondAction = secondAction
        self.updateDatas = updateDatas
    }
}

private struct State : Equatable {
    public var data: ModalAlertData
    
    public var actionEnabled: Bool {
        var enabled: Bool = true
        for option in data.options {
            if option.mandatory && !option.isSelected {
                enabled = false
                break
            }
        }
        return enabled
    }
}

public final class AlertHeaderItem : TableRowItem {
    fileprivate let context: any AccountContextProtocol
    fileprivate let title: TextViewLayout
    fileprivate let info: TextViewLayout?
    fileprivate let peer: EnginePeer
    public init(_ initialSize: NSSize, stableId: AnyHashable, presentation: TelegramPresentationTheme, context: any AccountContextProtocol, peer: EnginePeer, info: String?, callback:((String)->Void)? = nil) {
        self.context = context
        self.peer = peer
        self.title = .init(.initialize(string: TelegramUtilsHooks.shared.peerTitle(peer._asPeer()), color: presentation.colors.text, font: .medium(.header)), alignment: .center)
        
        if let info {
            let infoAttr = parseMarkdownIntoAttributedString(info, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: presentation.colors.darkGrayText), bold: MarkdownAttributeSet(font: .bold(.text), textColor: presentation.colors.darkGrayText), link: MarkdownAttributeSet(font: .medium(.text), textColor: presentation.colors.accent), linkAttribute: { contents in
                return (NSAttributedString.Key.link.rawValue, contents)
            })).mutableCopy() as! NSMutableAttributedString
            
            infoAttr.detectBoldColorInString(with: .medium(.text))

            self.info = .init(infoAttr, alignment: .center)
            
            self.info?.interactions.processURL = { url in
                callback?(url as! String)
            }
        } else {
            self.info = nil
        }
        
        super.init(initialSize, stableId: stableId)
        
        self.title.measure(width: initialSize.width - 40)
        self.info?.measure(width: initialSize.width - 40)
    }
    
    public override var height: CGFloat {
        var height = 20 + 50 + 10 + title.layoutSize.height
        if let info {
            height += 5 + info.layoutSize.height
        }
        return height
    }
    
    public override func viewClass() -> AnyClass {
        return AlertHeaderView.self
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(title.attributedString)
    }
}

private final class AlertHeaderView : TableRowView {
    private let avatar = AvatarControl(font: .avatar(18))
    private let titleView = TextView()
    private let infoView = TextView()
    private let titleContainer = View()
    private var statusControl: PremiumStatusControl?
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        avatar.setFrameSize(NSMakeSize(50, 50))
        addSubview(avatar)
        
        titleView.isSelectable = false
        titleView.isAccessibilityDecorative = true
        infoView.isSelectable = false
        
        titleContainer.addSubview(titleView)
        addSubview(titleContainer)
        addSubview(infoView)
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override var backdorColor: NSColor {
        return .clear
    }
    
    public override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? AlertHeaderItem else {
            return
        }
        
        let control = PremiumStatusControl.control(item.peer._asPeer(), account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, left: false, isSelected: false, cached: self.statusControl, animated: animated)
        if let control = control {
            self.statusControl = control
            titleContainer.addSubview(control)
        } else if let view = self.statusControl {
            performSubviewRemoval(view, animated: animated)
            self.statusControl = nil
        }
        
        
        self.avatar.setPeer(account: item.context.account, peer: item.peer._asPeer())
        titleView.update(item.title)
        infoView.update(item.info)
        
        titleContainer.setFrameSize(titleContainer.subviewsWidthSize)
        titleContainer.layer?.masksToBounds = false

        
        needsLayout = true
    }
    
    public override func layout() {
        super.layout()
        avatar.centerX(y: 20)
        titleContainer.centerX(y: avatar.frame.maxY + 10)
        titleView.setFrameOrigin(NSMakePoint(0, 0))
        
        statusControl?.setFrameOrigin(NSMakePoint(titleView.frame.maxX + 4, titleView.frame.minY))
        
        infoView.centerX(y: titleContainer.frame.maxY + 5)
    }
}


private final class RowItem : TableRowItem {
    public struct Option {
        public let selected: Bool
        public let mandatory: Bool
        public let text: TextViewLayout
        
        public var size: NSSize {
            return NSMakeSize(text.layoutSize.width + 25 + 10, text.layoutSize.height + 4)
        }
        public init(selected: Bool, mandatory: Bool, text: TextViewLayout) {
            self.selected = selected
            self.mandatory = mandatory
            self.text = text
        }
    }
    public struct Description {
        public let onlyWhenEnabled: Bool
        public let text: TextViewLayout
        
        public var size: NSSize {
            return text.layoutSize
        }
        public init(onlyWhenEnabled: Bool, text: TextViewLayout) {
            self.onlyWhenEnabled = onlyWhenEnabled
            self.text = text
        }
    }
    fileprivate let state: State
    fileprivate var info: TextViewLayout?
    fileprivate var desc: Description?
    fileprivate var disclaimer: TextViewLayout?
    fileprivate let options: [Option]
    fileprivate let toggle: (Int)->Void
    fileprivate let presentation: TelegramPresentationTheme
    public init(_ initialSize: NSSize, presentation: TelegramPresentationTheme, state: State, toggle:@escaping(Int)->Void) {
        self.state = state
        self.presentation = presentation
        self.toggle = toggle
        if let attributedInfo = state.data.attributedInfo {
            self.info = .init(attributedInfo, alignment: state.data.alignment, alwaysStaticItems: true)
            self.info?.interactions.processURL = LinkHooks.shared.globalLinkExecutor().processURL
        } else if !state.data.info.isEmpty {
            let info = parseMarkdownIntoAttributedString(state.data.info, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: presentation.colors.darkGrayText), bold: MarkdownAttributeSet(font: .bold(.text), textColor: presentation.colors.darkGrayText), link: MarkdownAttributeSet(font: .medium(.text), textColor: presentation.colors.accent), linkAttribute: { contents in
                return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.markdownLink(contents))
            })).mutableCopy() as! NSMutableAttributedString
            
            info.detectBoldColorInString(with: state.data.infoEmphasisFont)
            self.info = .init(info, alignment: state.data.alignment, alwaysStaticItems: true)
            self.info?.interactions.processURL = { url in
                LinkHooks.shared.globalLinkExecutor().processURL(url)
                closeAllModals()
            }
            

        } else {
            self.info = nil
        }
        
        if let disclaimer = state.data.disclaimer {
            self.disclaimer = .init(.initialize(string: disclaimer, color: presentation.colors.redUI, font: .medium(.text)), alignment: .center)
        } else {
            self.disclaimer = nil
        }
        
        
        if let desc = state.data.description {
            let text = parseMarkdownIntoAttributedString(desc.string, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: presentation.colors.text), bold: MarkdownAttributeSet(font: .bold(.text), textColor: presentation.colors.text), link: MarkdownAttributeSet(font: .medium(.text), textColor: presentation.colors.accent), linkAttribute: { contents in
                return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.externalLink(contents, false))
            })).mutableCopy() as! NSMutableAttributedString
            
            text.detectBoldColorInString(with: .medium(.text))
            
            self.desc = .init(onlyWhenEnabled: desc.onlyWhenEnabled, text: .init(text, alignment: .center))
        } else {
            self.desc = nil
        }
        

        var opts: [Option] = []
        for option in state.data.options {
            let text = parseMarkdownIntoAttributedString(option.string, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: presentation.colors.text), bold: MarkdownAttributeSet(font: .bold(.text), textColor: presentation.colors.text), link: MarkdownAttributeSet(font: .medium(.text), textColor: presentation.colors.accent), linkAttribute: { contents in
                return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.externalLink(contents, false))
            })).mutableCopy() as! NSMutableAttributedString
            
            text.detectBoldColorInString(with: .medium(.text))
            
            let layout = TextViewLayout(text)
            
            layout.interactions = LinkHooks.shared.globalLinkExecutor()
            let value = Option(selected: option.isSelected, mandatory: option.mandatory, text: layout)
            opts.append(value)
        }
        self.options = opts
        
        super.init(initialSize)
        _ = makeSize(initialSize.width)
    }
    
    public override var stableId: AnyHashable {
        return 0
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        info?.measure(width: width - 40)
        
        disclaimer?.measure(width: width - 40 - 20)
        
        for option in options {
            option.text.measure(width: width - 40 - 40)
        }
        desc?.text.measure(width: width - 40)
        return true
    }
    
    public override var height: CGFloat {
        var height: CGFloat = 0
                        
        if let info = info {
            height += info.layoutSize.height
            height += 20
        }
        
        if state.data.title == nil {
           // height += 20
        }
        
        if !options.isEmpty {
            height += 20
        }
        height += optionsSize.height
        
        if let descprion = desc {
            if !descprion.onlyWhenEnabled || state.actionEnabled {
                height += descprion.size.height
                height += 10
            }
        }
        
        if let disclaimer = disclaimer {
            height += disclaimer.layoutSize.height + 10
            height += 20
        }
        

        return max(1, height)
    }
    
    public var optionsSize: NSSize {
        var height: CGFloat = 0
        var width: CGFloat = 0
        for (i, option) in options.enumerated() {
            height += option.size.height
            if i != options.count - 1 {
                height += 10
            }
            width = max(width, option.size.width)
        }
        return NSMakeSize(width, height)
    }

    
    public override func viewClass() -> AnyClass {
        return RowView.self
    }

    public override var accessibilityLabel: String? {
        if let text = info.map(\.attributedString).map(TGUIKitAccessibility.spokenText), !text.isEmpty {
            return text
        }
        if let title = state.data.title, !title.isEmpty {
            return title
        }
        return state.data.ok
    }
}

private final class RowView : TableRowView {
   

    private final class OptionView: Control {
        private let textView = TextView()
        private let imageView = SelectingControl(unselectedImage: theme.icons.chatToggleUnselected, selectedImage: theme.icons.generalCheck)
        private var toggle:(()->Void)? = nil
        public required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            textView.isSelectable = false
            addSubview(textView)
            addSubview(imageView)
            
            imageView.set(handler: { [weak self] _ in
                self?.toggle?()
            }, for: .Click)
            
            textView.set(handler: { [weak self] _ in
                self?.toggle?()
            }, for: .Click)
            
            self.set(handler: { [weak self] _ in
                self?.toggle?()
            }, for: .Click)
            
            self.layer?.masksToBounds = false
        }
        
        public required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        public func update(option: RowItem.Option, presentation: TelegramPresentationTheme, toggle:@escaping()->Void, animated: Bool) {
            self.toggle = toggle
            
            let selected = generateCheckSelected(foregroundColor: presentation.colors.accentIcon, backgroundColor: presentation.colors.underSelectedColor)
            
            self.imageView.update(unselectedImage: presentation.icons.chatToggleUnselected, selectedImage: selected, selected: option.selected, animated: animated)
            self.textView.update(option.text)
        }
        
        public override func layout() {
            super.layout()
            self.updateLayout(size: self.frame.size, transition: .immediate)
        }
        public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
            transition.updateFrame(view: imageView, frame: imageView.centerFrameY(x: 0))
            transition.updateFrame(view: textView, frame: textView.centerFrameY(x: imageView.frame.maxX + 10))
        }
    }
    
    private final class DisclaimerView : View {
        private let textView = TextView()
        public required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(textView)
        }
        
        public required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        public func set(text: TextViewLayout) {
            self.textView.update(text)
            self.setFrameSize(text.layoutSize.bounds.insetBy(dx: -5, dy: -5).size)
        }
        
        public override func layout() {
            super.layout()
            self.textView.center()
        }
    }
    
    private let infoView = TextView()
    
    private let optionsView = View()
    
    private var descriptionView:TextView?
    
    private var disclaimer: DisclaimerView?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(infoView)
        addSubview(optionsView)
                
        infoView.isSelectable = true
        

        optionsView.layer?.masksToBounds = false
    }
    
    public override var backdorColor: NSColor {
        return .clear
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? RowItem else {
            return
        }
        
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transition = .immediate
        }
        
        self.infoView.update(item.info)
        
        
        
        
        optionsView.setFrameSize(item.optionsSize)
        
        while optionsView.subviews.count > item.options.count {
            optionsView.subviews.last?.removeFromSuperview()
        }
        while optionsView.subviews.count < item.options.count {
            optionsView.addSubview(OptionView(frame: NSMakeRect(0, 0, optionsView.frame.width, 20)))
        }
        for (i, option) in item.options.enumerated() {
            (optionsView.subviews[i] as! OptionView).update(option: option, presentation: item.presentation, toggle: { [weak item] in
                item?.toggle(i)
            }, animated: animated)
        }
        
        if let desc = item.desc, !desc.onlyWhenEnabled || item.state.actionEnabled {
            let current: TextView
            let isNew: Bool
            if let view = self.descriptionView {
                current = view
                isNew = false
            } else {
                current = TextView()
                current.userInteractionEnabled = false
                current.isSelectable = false
                self.descriptionView = current
                addSubview(current)
                isNew = true
            }
            current.update(desc.text)
            if isNew {
                current.centerX(y: frame.height - 10 - current.frame.height)
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    current.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2, bounce: false)
                }
            }
        } else if let view = self.descriptionView {
            performSubviewRemoval(view, animated: animated, duration: 0.2, scale: true)
            self.descriptionView = nil
        }
        
        if let disclaimer = item.disclaimer {
            let current: DisclaimerView
            let isNew: Bool
            if let view = self.disclaimer {
                current = view
                isNew = false
            } else {
                current = DisclaimerView(frame: .zero)
                self.disclaimer = current
                addSubview(current)
                isNew = true
            }
            current.set(text: disclaimer)
            current.layer?.cornerRadius = .cornerRadius
            current.backgroundColor = item.presentation.colors.redUI.withAlphaComponent(0.2)
            if isNew {
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    current.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2, bounce: false)
                }
            }
        } else if let view = self.disclaimer {
            performSubviewRemoval(view, animated: animated, duration: 0.2, scale: true)
            self.disclaimer = nil
        }

      
        updateLayout(size: self.frame.size, transition: transition)
    }
    
    
    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        
        guard let item = item as? RowItem else {
            return
        }
        
        
        let infoRect: NSRect
        if item.state.data.alignment == .left {
            infoRect = CGRect(origin: CGPoint(x: 20, y: 0), size: infoView.frame.size)
        } else {
            infoRect = infoView.centerFrameX(y: 0)
        }
        transition.updateFrame(view: infoView, frame: infoRect)

        if infoView.textLayout != nil {
            transition.updateFrame(view: optionsView, frame: optionsView.centerFrameX(y: infoView.frame.maxY + 20))
        } else {
            transition.updateFrame(view: optionsView, frame: optionsView.centerFrameX(y: infoView.frame.minY))
        }
        
        
        var y: CGFloat = 0
        for (i, view) in optionsView.subviews.enumerated() {
            let view = view as! OptionView
            let option = item.options[i]
            transition.updateFrame(view: view, frame: CGRect(origin: CGPoint(x: 0, y: y), size: option.size))
            view.updateLayout(size: view.frame.size, transition: transition)
            y += view.frame.height
            y += 10
        }
        if let disclaimer = disclaimer {
            transition.updateFrame(view: disclaimer, frame: disclaimer.centerFrameX(y: size.height - 20 - disclaimer.frame.height))
        }
        if let descriptionView = descriptionView {
            let y = disclaimer?.frame.minY ?? size.height
            transition.updateFrame(view: descriptionView, frame: descriptionView.centerFrameX(y: y - 10 - descriptionView.frame.height))
        }
       
    }
}

private func entries(_ state: State, arguments: Arguments) -> [InputDataEntry] {
    var entries:[InputDataEntry] = []
    
    if let header = state.data.header {
        entries.append(.custom(sectionId: 0, index: 0, value: .none, identifier: .init("header"), equatable: .init(header), comparable: nil, item: { initialSize, stableId in
            return header.value(initialSize, stableId, arguments.presentation)
        }))
    }
    
    entries.append(.custom(sectionId: 0, index: 0, value: .none, identifier: .init("whole"), equatable: .init(state), comparable: nil, item: { initialSize, stableId in
        return RowItem(initialSize, presentation: arguments.presentation, state: state, toggle: arguments.toggle)
    }))
    
    if let footer = state.data.footer {
        entries.append(.custom(sectionId: 0, index: 0, value: .none, identifier: .init("footer"), equatable: .init(footer), comparable: nil, item: { initialSize, stableId in
            return footer.value(initialSize, stableId, arguments.presentation, arguments.updateDatas)
        }))
        
        if let footer1 = state.data.footer1 {
            entries.append(.custom(sectionId: 0, index: 0, value: .none, identifier: .init("footer1"), equatable: .init(footer1), comparable: nil, item: { initialSize, stableId in
                return footer1.value(initialSize, stableId, arguments.presentation, arguments.updateDatas)
            }))
        }
        
        entries.append(.custom(sectionId: 0, index: 0, value: .none, identifier: .init("footer_end"), equatable: .init(footer), comparable: nil, item: { initialSize, stableId in
            return GeneralRowItem(initialSize, height: state.data.footerBottomInset, stableId: stableId, backgroundColor: .clear)
        }))
    }
    
    entries.append(.custom(sectionId: 0, index: 0, value: .none, identifier: .init("buttons"), equatable: .init(state), comparable: nil, item: { initialSize, stableId in
        return ButtonsItem(initialSize, stableId: stableId, presentation: arguments.presentation, state: state, action: arguments.action, secondAction: arguments.secondAction)
    }))
    
    
   
    
    return entries
}


public struct ModalAlertData : Equatable {

    public struct Header : Equatable {
        public var id: AnyHashable
        public var value:(NSSize, AnyHashable, TelegramPresentationTheme)->TableRowItem

        public static func ==(lhs: Header, rhs: Header) -> Bool {
            return lhs.id == rhs.id
        }
        public init(id: AnyHashable, value: @escaping (NSSize, AnyHashable, TelegramPresentationTheme)->TableRowItem) {
            self.id = id
            self.value = value
        }
    }

    public struct Footer : Equatable {
        public var id: AnyHashable
        public var value:(NSSize, AnyHashable, TelegramPresentationTheme, @escaping()->Void)->TableRowItem
        public var validateData: (([InputDataIdentifier : InputDataValue]) -> InputDataValidation)? = nil
        public static func ==(lhs: Footer, rhs: Footer) -> Bool {
            return lhs.id == rhs.id
        }
        public init(id: AnyHashable, value: @escaping (NSSize, AnyHashable, TelegramPresentationTheme, @escaping()->Void)->TableRowItem, validateData: (([InputDataIdentifier : InputDataValue]) -> InputDataValidation)? = nil) {
            self.id = id
            self.value = value
            self.validateData = validateData
        }
    }
    
    public enum Mode : Equatable {
        case alert
        case confirm(text: String, isThird: Bool)
    }
    public struct Description : Equatable {
        public var string: String
        public var onlyWhenEnabled: Bool
        public init(string: String, onlyWhenEnabled: Bool) {
            self.string = string
            self.onlyWhenEnabled = onlyWhenEnabled
        }
    }
    public struct Option : Equatable {
        public var string: String
        public var isSelected: Bool
        public var mandatory: Bool = false
        public var uncheckEverything: Bool = false
        public init(string: String, isSelected: Bool, mandatory: Bool = false, uncheckEverything: Bool = false) {
            self.string = string
            self.isSelected = isSelected
            self.mandatory = mandatory
            self.uncheckEverything = uncheckEverything
        }
    }
    public var title: String?
    public var info: String
    public var attributedInfo: NSAttributedString?
    public var infoEmphasisFont: NSFont = .medium(.text)
    public var description: Description? = nil
    public var ok: String = strings().modalOK
    public var options:[Option] = []
    public var mode: Mode = .alert
    
    public var disclaimer: String?
    
    public var header: Header?
    public var footer: Footer?
    public var footer1: Footer?

    public var alignment: NSTextAlignment = .center
    public var width: CGFloat? = nil
    public var showCloseButton: Bool = false
    public var backgroundColor: NSColor?
    public var stacksButtons: Bool = false
    public var isDestructive: Bool = false
    public var footerBottomInset: CGFloat = 20

    public var hasClose: Bool {
        if showCloseButton {
            return true
        }
        switch mode {
        case .alert:
            return false
        case let .confirm(_, isThird):
            return isThird
        }
    }
    public init(title: String? = nil, info: String, description: Description? = nil, ok: String = strings().modalOK, options: [Option] = [], mode: Mode = .alert, disclaimer: String? = nil, header: Header? = nil, footer: Footer? = nil, footer1: Footer? = nil, alignment: NSTextAlignment = .center, width: CGFloat? = nil, showCloseButton: Bool = false) {
        self.title = title
        self.info = info
        self.description = description
        self.ok = ok
        self.options = options
        self.mode = mode
        self.disclaimer = disclaimer
        self.header = header
        self.footer = footer
        self.footer1 = footer1
        self.alignment = alignment
        self.width = width
        self.showCloseButton = showCloseButton
    }
}

public struct ModalAlertResult : Equatable {
    public var selected: [Int : Bool] = [:]
    public init(selected: [Int : Bool] = [:]) {
        self.selected = selected
    }
}

private func minimumSize(_ data: ModalAlertData) -> NSSize {
    let ok = NSAttributedString.initialize(string: data.ok, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width + 40
    
    var cancel: CGFloat = 0
    if case let .confirm(text, _) = data.mode {
        cancel = max(NSAttributedString.initialize(string: text, font: .medium(.text)).sizeFittingWidth(.greatestFiniteMagnitude).width + 40, ok - 80)
    }
    
    var option_w: CGFloat = 0
    
    for option in data.options {
        let text = parseMarkdownIntoAttributedString(option.string, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: .white), bold: MarkdownAttributeSet(font: .bold(.text), textColor: .white), link: MarkdownAttributeSet(font: .medium(.text), textColor: .white), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.externalLink(contents, false))
        }))
        option_w = max(text.sizeFittingWidth(.greatestFiniteMagnitude).width, option_w)
    }
    
    var size: NSSize = NSMakeSize(260, 300)
    
    let buttonWidth = data.stacksButtons ? max(cancel, ok) : cancel + ok + 10
    size.width = max(buttonWidth + 40, size.width)
    size.width = round(min(max(size.width, 350), max(option_w + 40 + 40, size.width)))
    
    if let width = data.width {
        size.width = width
    }
    
    return size
}

private func ModalAlertController(data: ModalAlertData, completion: @escaping(ModalAlertResult)->Void, cancel:@escaping()->Void = {}, onDeinit:(()->Void)?, presentation: TelegramPresentationTheme = theme, takeNewData:((@escaping(ModalAlertData)->Void)->Void)? = nil) -> InputDataModalController {
    
    
    
    let actionsDisposable = DisposableSet()
    
    let initialState = State(data: data)
    
    var getController:(()->InputDataController?)? = nil
    
    var close:(()->Void)? = nil
    
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((State) -> State) -> Void = { f in
        statePromise.set(stateValue.modify (f))
    }
    
    let arguments = Arguments(presentation: presentation, action: {
        
        if let footer = data.footer {
            if let result = footer.validateData?([:]) {
                switch result {
                case .fail:
                    getController?()?.proccessValidation(result)
                    return
                default:
                    break
                }
            }
        }
        
        let state = stateValue.with { $0 }
        if state.actionEnabled {
            var result:[Int : Bool] = [:]
            for (i, option) in state.data.options.enumerated() {
                result[i] = option.isSelected
            }
            close?()
            completion(.init(selected: result))
        } else {
            NSSound.beep()
        }
        
    }, toggle: { index in
        updateState { current in
            var current = current
            current.data.options[index].isSelected = !current.data.options[index].isSelected
            let option = current.data.options[index]
            if option.uncheckEverything, !option.isSelected {
                for i in 0 ..< current.data.options.count {
                    current.data.options[i].isSelected = false
                }
            }
            return current
        }
    }, secondAction: {
        close?()
        if case .confirm(_, true) = data.mode {
            completion(.init(selected: [0 : true]))
        } else {
            cancel()
        }
    }, updateDatas: {
        getController?()?.updateInputValues()
    })
    
    let signal = statePromise.get() |> deliverOnPrepareQueue |> map { state in
        return InputDataSignalValue(entries: entries(state, arguments: arguments))
    }
    
    let controller = InputDataController(dataSignal: signal, title: data.title ?? "")
    controller.analyticsScreen = .appAlert
    
    controller.onDeinit = {
        actionsDisposable.dispose()
    }
    
    getController = { [weak controller] in
        return controller
    }
    
    
    let modalController = InputDataModalController(controller, modalInteractions: nil, size:  minimumSize(data), presentation: presentation)
    
    if data.width != nil {
        modalController.horizontalInset = 120
    }
    
    
    modalController.getModalTheme = {
        return .init(text: presentation.colors.text, grayText: presentation.colors.grayText, background: .clear, border: .clear, accent: presentation.colors.accent, grayForeground: presentation.colors.grayBackground, activeBackground: presentation.colors.background, activeBorder: presentation.colors.border, listBackground: presentation.colors.listBackground)
    }
    
    controller.validateData = { inputData in
        arguments.action()
        return .none
    }
    
    let colors = presentation.colors
    let monochrome = colors.parent.isMonochrome && data.backgroundColor == nil
    modalController._hasBorder = monochrome
    controller.getBackgroundColor = {
        if monochrome {
            return colors.isDark ? colors.grayBackground : colors.background
        }
        return data.backgroundColor ?? colors.listBackground
    }
    
    if data.hasClose {
        controller.leftModalHeader = ModalHeaderData(image: presentation.icons.modalClose, handler: {
            close?()
           // cancel()
        })
    }
    
    takeNewData?() { data in
        updateState { current in
            var current = current
            current.data = data
            return current
        }
    }
    
    
    modalController.closableImpl = {
       // cancel()
        return true
    }
    
    controller.didLoad = { controller, _ in
        controller.tableView.verticalScrollElasticity = .none
    }
    
    controller.onDeinit = {
        onDeinit?()
    }

    close = { [weak modalController] in
        modalController?.modal?.close()
    }
    
    return modalController
    
}



public func showModalAlert(for window: Window, data: ModalAlertData, completion: @escaping(ModalAlertResult)->Void, cancel:@escaping()->Void = {}, onDeinit:(()->Void)? = nil, presentation: TelegramPresentationTheme = theme, takeNewData:((@escaping(ModalAlertData)->Void)->Void)? = nil) {
    showModal(with: ModalAlertController(data: data, completion: completion, cancel: cancel, onDeinit: onDeinit, presentation: presentation, takeNewData: takeNewData), for: window, animationType: .scaleCenter)
}

public func showDismissableModalAlert(for window: Window, data: ModalAlertData, presentation: TelegramPresentationTheme = theme, completion: @escaping (ModalAlertResult) -> Void = { _ in }, cancel: @escaping () -> Void = {}, onDeinit: (() -> Void)? = nil) -> () -> Void {
    let controller = ModalAlertController(data: data, completion: completion, cancel: cancel, onDeinit: onDeinit, presentation: presentation)
    showModal(with: controller, for: window, animationType: .scaleCenter)
    return { [weak controller] in
        controller?.close()
    }
}


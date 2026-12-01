import Cocoa
import Foundation
import WebKit
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import CurrencyFormat
import InAppSettings
import TelegramMediaUtils
import AlertsUI

public final class PaymentsCheckoutRecurrentRowItem : GeneralRowItem {
    public let accept: Bool
    public let termsUrl: String
    public let botName: String
    public let layout: TextViewLayout
    public let toggle: ()->Void
    public init(_ initialSize: NSSize, stableId: AnyHashable, termsUrl: String, botName: String, accept: Bool, isReccurent: Bool, toggle:@escaping()->Void) {
        self.accept = accept
        self.termsUrl = termsUrl
        self.toggle = toggle
        self.botName = botName
        
        let values = MarkdownTemplateValues()
        let text: String = isReccurent ? strings().paymentsRecurrentAccept(values.insert(botName)) : strings().paymentsNonRecurrentAccept(values.insert(botName))
        
        let attr = values.render(text, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.text), bold: MarkdownAttributeSet(font: .medium(.text), textColor: theme.colors.text), link: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.link), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, contents)
        }), transform: { value in
            let value = NSMutableAttributedString(attributedString: value)
            value.detectBoldColorInString(with: .medium(.text))
            return value
        }).mutableCopy() as! NSMutableAttributedString
        

        self.layout = .init(attr)
        
        self.layout.interactions = .init(processURL: { _ in
            LinkHooks.shared.openExternalLink(termsUrl, false)
        })
        
        super.init(initialSize, stableId: stableId, viewType: .singleItem)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        self.layout.measure(width: blockWidth - viewType.innerInset.left - viewType.innerInset.right - 30)
        
        return true
    }
    
    public override var height: CGFloat {
        return viewType.innerInset.top + max(20, layout.layoutSize.height) + viewType.innerInset.bottom
    }
    
    public override func viewClass() -> AnyClass {
        return PaymentsCheckoutRecurrentRowView.self
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(layout.attributedString)
    }

    public override var accessibilityRole: NSAccessibility.Role? {
        return .checkBox
    }

    public override var accessibilityToggleState: Bool? {
        return accept
    }

    public override func accessibilityPerformPress() -> Bool {
        toggle()
        return true
    }
}


private final class PaymentsCheckoutRecurrentRowView : GeneralContainableRowView {
    private var checkBox: ImageView?
    private let textView = TextView()
    private let control = Control()
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
        addSubview(control)
        
        textView.isSelectable = false
        control.isAccessibilityDecorative = true
        
        control.set(handler: { [weak self] _ in
            guard let item = self?.item as? PaymentsCheckoutRecurrentRowItem else {
                return
            }
            item.toggle()
        }, for: .Click)
    }
    
    public override func shakeView() {
        checkBox?.shake()
        textView.shake(beep: true)
    }
    
    private var accepted: Bool? = nil
    
    public override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? PaymentsCheckoutRecurrentRowItem else {
            return
        }
        
        textView.update(item.layout)
        
        if accepted != item.accept {
            let view = ImageView()
            view.isAccessibilityDecorative = true
            view.image = item.accept ? theme.chat_toggle_selected : theme.chat_toggle_unselected
            view.sizeToFit()
            addSubview(view, positioned: .below, relativeTo: self.control)
            if let view = self.checkBox {
                performSubviewRemoval(view, animated: animated, scale: true)
            }
            self.checkBox = view
            view.centerY(x: item.viewType.innerInset.left)
            if animated {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                view.layer?.animateScaleCenter(from: 0.1, to: 1, duration: 0.2)
            }

        }
        self.accepted = item.accept
        
        needsLayout = true
    }
    
    public override func layout() {
        super.layout()
        
        guard let item = item as? PaymentsCheckoutRecurrentRowItem else {
            return
        }
        
        checkBox?.centerY(x: item.viewType.innerInset.left)
        textView.centerY(x: 30 + item.viewType.innerInset.left)
        control.frame = NSMakeRect(0, 0, textView.frame.minX, containerView.frame.height)
    }
    

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

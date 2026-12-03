import Cocoa
import Foundation
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer

public class FactCheckMessageLayout {
    public let text: TextViewLayout
    public let title: TextViewLayout
    public let whatThisLayout: TextViewLayout
    public let clarification: TextViewLayout?
    public let context: any AccountContextProtocol
    public let chatInteraction: ChatInteraction
    public let presentation: WPLayoutPresentation
    public let country: String
    public let revealed: Bool
    public let message: Message
    public private(set) var size: NSSize = .zero
    
    
    public init(_ message: Message, factCheck: FactCheckMessageAttribute, context: any AccountContextProtocol, presentation: WPLayoutPresentation, chatInteraction: ChatInteraction, revealed: Bool) {
        
        self.context = context
        self.message = message
        self.presentation = presentation
        self.chatInteraction = chatInteraction
        self.revealed = revealed
        switch factCheck.content {
        case .Pending:
            fatalError()
        case let .Loaded(text, entities, country):
            let attr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: .text, openInfo: chatInteraction.openInfo, textColor: presentation.text, linkColor: presentation.link, isDark: theme.dark, bubbled: theme.bubbled, confirm: false).mutableCopy() as! NSMutableAttributedString
            InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: entities, isPremium: context.isPremium)
            self.text = .init(attr, alwaysStaticItems: true, mayItems: true)
            self.text.interactions = LinkHooks.shared.globalLinkExecutor()
            self.country = country
            
            if revealed {
                self.clarification = .init(.initialize(string: L.factCheck.infoSecond(country), color: presentation.activity.main, font: .normal(.small)))
            } else {
                self.clarification = nil
            }
        }
        
       
        
        self.title = .init(.initialize(string: L.factCheck.title, color: presentation.activity.main, font: .medium(.text)))
        self.whatThisLayout = .init(.initialize(string: L.factCheck.whatThis, color: presentation.activity.main, font: .normal(.small)), alignment: .center)
        
        self.title.measure(width: .greatestFiniteMagnitude)
        self.whatThisLayout.measure(width: .greatestFiniteMagnitude)
        
    }
    
    public func measure(for width: CGFloat) {
        self.text.measure(width: width - 20)
        var textSize: CGFloat
        if revealed || self.text.lines.count <= 2 {
            textSize = self.text.layoutSize.height
            if let clarification {
                clarification.measure(width: text.layoutSize.width)
                textSize += clarification.layoutSize.height + 8
            }
        } else {
            textSize = self.text.lines[min(1, self.text.lines.count - 1)].frame.maxY + 1
        }
        size = NSMakeSize(max(width, self.title.layoutSize.width + whatThisLayout.layoutSize.width + 30), 2 + title.layoutSize.height + textSize + 2 + 4)
    }
    
}

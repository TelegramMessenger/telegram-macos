import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import LocalAnimations
import ChatHistoryModel
import InlineStickerLayer

public class SuggestPostPanelModel: ChatAccessoryModel {
    
    
    let data: ChatInterfaceState.ChannelSuggestPost
    
    public init(data: ChatInterfaceState.ChannelSuggestPost, editing: Bool = false, context: any AccountContextProtocol) {
        self.data = data
        super.init(context: context)
        self.make()
    }
    deinit {
    }
    
    public override var modelType: ChatAccessoryModel.ModelType {
        return .classic
    }
    
    func make() -> Void {
        
        let title: String
        switch data.mode {
        case .edit:
            title = L.suggestPostPanel.titleEdit
        case .new:
            title = L.suggestPostPanel.titleNew
        case .suggest:
            title = L.suggestPostPanel.titleSuggest
        }

        
        self.header = .init(.initialize(string: title, color: theme.colors.accent, font: .medium(.text)), maximumNumberOfLines: 1)
        
        
        let text: NSMutableAttributedString = NSMutableAttributedString()

        if let amount = data.amount, amount.amount.value > 0 {
            let dateString = data.date.flatMap({ stringForDate(timestamp: $0) }) ?? L.suggestPostPanel.textAnytime
            let formatted = L.suggestPostPanel.textPriceAndDate(amount.fullyFormatted, dateString)
            text.append(string: "\(clown_space)\(formatted)", color: theme.colors.text, font: .normal(.text))

            switch amount.currency {
            case .stars:
                text.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_new.file), for: clown)
            case .ton:
                text.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.ton_logo.file, color: theme.colors.accent), for: clown)
            }

        } else if let time = data.date {
            let dateString = stringForDate(timestamp: time)
            let formatted = L.suggestPostPanel.textFreeAndDate(dateString)
            text.append(string: "\(clown_space)\(formatted)", color: theme.colors.text, font: .normal(.text))
            text.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_new.file), for: clown)
        } else {
            text.append(string: L.suggestPostPanel.textOfferPrice, color: theme.colors.text, font: .normal(.text))
        }

        
        self.message = .init(text, maximumNumberOfLines: 1)

        
        nodeReady.set(.single(true))
        self.setNeedDisplay()
    }
    

}

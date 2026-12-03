import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatHistoryModel


public class ChatUrlPreviewModel: ChatAccessoryModel {
    private(set) var webpage: TelegramMediaWebpage
    private let url:String
    public init(context: any AccountContextProtocol, webpage: TelegramMediaWebpage, url:String) {
        self.webpage = webpage
        self.url = url
        super.init(context: context)
        self.updateWebpage()
    }
    
    public override var modelType: ChatAccessoryModel.ModelType {
        return .classic
    }
    
    private func updateWebpage() {
        var authorName = ""
        var text = ""
        var isEmptyText: Bool = false
        switch self.webpage.content {
        case .Pending:
            authorName = L.chat.inlineRequestLoading
            text = self.url
        case let .Loaded(content):
            if let title = content.websiteName {
                authorName = title
            } else if let websiteName = content.websiteName {
                authorName = websiteName
            } else {
                authorName = content.displayUrl
            }
            if content.text == nil && content.title == nil {
                isEmptyText = true
            }
            text = content.text ?? content.title ?? L.chat.emptyLinkPreview
        }
        
        self.header = .init(.initialize(string: authorName, color: theme.colors.accent, font: .medium(.text)), maximumNumberOfLines: 1)
        self.message = .init(.initialize(string: text, color: isEmptyText ? theme.colors.grayText : theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1)
        
        nodeReady.set(.single(true))
        self.setNeedDisplay()
    }
}

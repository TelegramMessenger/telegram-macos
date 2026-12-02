import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import Strings
import TelegramContext
import TelegramMediaUtils
import TelegramTheme



public class WPMediaLayout: WPLayout {

    public var mediaSize:NSSize = NSZeroSize
    public private(set) var media: Media
    public let parameters:ChatMediaLayoutParameters?
    public init(with content: TelegramMediaWebpageLoadedContent, context: any AccountContextProtocol, chatInteraction:ChatInteraction, parent:Message, fontSize: CGFloat, presentation: WPLayoutPresentation, approximateSynchronousValue: Bool, downloadSettings: AutomaticMediaDownloadSettings, autoplayMedia: AutoplayMediaPreferences, theme: TelegramPresentationTheme, mayCopyText: Bool, entities: [MessageTextEntity]? = nil, adAttribute: AdMessageAttribute? = nil, uniqueGift: StarGift.UniqueGift? = nil, isRevealed: Bool? = nil) {
        self.media = uniqueGift?.file ?? (content.file ?? content.image)!
        if let representations = content.image?.representations, let file = self.media as? TelegramMediaFile {
            self.media = file.withUpdatedPreviewRepresentations(representations)
        }
        if let media = media as? TelegramMediaFile {
            self.parameters = ChatMediaGalleryParameters.layout(for: media, isWebpage: true, chatInteraction: chatInteraction, presentation: .make(theme: theme), automaticDownload: downloadSettings.isDownloable(parent), isIncoming: parent.isIncoming(context.account, presentation.renderType == .bubble), autoplayMedia: autoplayMedia, isChatRelated: true, isCopyProtected: !mayCopyText, isRevealed: isRevealed)

        } else {
            self.parameters = ChatMediaGalleryParameters(isWebpage: true, media: self.media, automaticDownload: downloadSettings.isDownloable(parent), isRevealed: isRevealed)
        }
        
                
        
                                                  
        if adAttribute == nil { self.parameters?.feedInteraction = chatInteraction }
        self.parameters?.cancelOperation = { [unowned context] message, media in
            if let media = media as? TelegramMediaFile {
                messageMediaFileCancelInteractiveFetch(context: context, messageId: message.id, file: media)
            } else if let media = media as? TelegramMediaImage {
                chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: media)
            }
        }
        
        
        let parsed = ChatHistoryLink.inApp(for: content.url.nsstring, context: context, openInfo: { _, _, _, _ in
            
        })
        
        switch parsed.chatHistoryInAppLink {
        case let .followResolvedName(_, _, _, _, _, action, _):
            switch action {
            case let .openMedia(timemark):
                if let timemark = timemark {
                    self.parameters?.set_timeCodeInitializer(Double(timemark))
                }
            default:
                break
            }
        default:
            break
        }
        
        super.init(with: content, context: context, chatInteraction: chatInteraction, parent:parent, fontSize: fontSize, presentation: presentation, approximateSynchronousValue: approximateSynchronousValue, mayCopyText: mayCopyText, entities: entities, adAttribute: adAttribute, uniqueGift: uniqueGift)
        
    }
    
    public override var isMediaClickable: Bool {
        if let adAttribute, adAttribute.hasContentMedia {
            if let media = media as? TelegramMediaFile {
                if media.hasNoSound {
                    return false
                } else {
                    return true
                }
            }
            return false
        }
        return super.isMediaClickable
    }

    
    public override func measure(width: CGFloat) {
        super.measure(width: width)
        
        var contentSize = ChatLayoutUtils.contentSize(for: media, with: width, hasText: textLayout != nil && theme.bubbled)
        
        
        if uniqueGift != nil {
            contentSize.width = 200
            
        }
        
        self.mediaSize = contentSize
        
        if let parameters = parameters as? ChatMediaMusicLayoutParameters {
            contentSize.width = max(50 + max(parameters.nameLayout.layoutSize.width, parameters.durationLayout.layoutSize.width), contentSize.width)
        }
        
        textLayout?.measure(width: contentSize.width)
        
        if let textLayout = textLayout {
            contentSize.height += textLayout.layoutSize.height + 6
        }
        
        if let parameters = parameters as? ChatFileLayoutParameters {
            parameters.name = TextNode.layoutText(maybeNode: parameters.nameNode, NSAttributedString.initialize(string: parameters.fileName , color: theme.colors.text, font: .medium(.text)), nil, 1, .middle, NSMakeSize(width - (parameters.hasThumb ? 80 : 50), 20), nil,false, .left)
        }
        
        parameters?.makeLabelsForWidth(contentSize.width)
        

        
        layout(with: contentSize)
        
    }
    
    static func giftBackgroundFrame(contentRect: NSRect, textFrame: NSRect) -> NSRect {
        let frame = contentRect.insetBy(dx: 0, dy: 35).offsetBy(dx: -8, dy: -2)
        let minY = max(frame.minY, textFrame.maxY + 6)
        return NSMakeRect(frame.minX, minY, frame.width, max(0, frame.maxY - minY))
    }

    public func contentNode() -> ChatMediaContentView.Type {
        return ChatLayoutUtils.contentNode(for: media)
    }
}

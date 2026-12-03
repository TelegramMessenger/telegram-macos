import Cocoa
import TelegramCore
import InAppSettings
import Postbox
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramMediaResources
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils

public class ChatFileLayoutParameters : ChatMediaGalleryParameters {
    public var nameNode:TextNode = TextNode()
    public var name:(TextNodeLayout, TextNode)?
    public let hasThumb:Bool
    public let fileName:String
    public let finderLayout: TextViewLayout
    public let saveLayout: TextViewLayout
    public let downloadLayout: TextViewLayout
    public let uploadingLayout: TextViewLayout
    public let downloadingLayout: TextViewLayout
    public var hasModelPreview: Bool = false
    public let isCopyProtected: Bool
    public static let modelPreviewSpacing: CGFloat = 8
    public init(fileName:String, hasThumb: Bool, presentation: ChatMediaPresentation, media: Media, automaticDownload: Bool, isIncoming: Bool, autoplayMedia: AutoplayMediaPreferences, isChatRelated: Bool = false, isCopyProtected: Bool, isRevealed: Bool? = nil) {
        self.fileName = fileName
        self.hasThumb = hasThumb
        self.isCopyProtected = isCopyProtected
        
        let file = media as! TelegramMediaFile
        
        
        let labels = Self.labels(file: file, presentation: presentation, isIncoming: isIncoming, isChatRelated: isChatRelated, isCopyProtected: isCopyProtected)
        self.uploadingLayout = TextViewLayout(labels.uploading, alwaysStaticItems: true)
        self.downloadingLayout = TextViewLayout(labels.downloading, alwaysStaticItems: true)
        self.finderLayout = TextViewLayout(labels.finder, maximumNumberOfLines: 1, alwaysStaticItems: true)
        self.saveLayout = TextViewLayout(labels.save, maximumNumberOfLines: 1, alwaysStaticItems: true)
        self.downloadLayout = TextViewLayout(labels.download, maximumNumberOfLines: 1, alwaysStaticItems: true)

        super.init(isWebpage: false, presentation: presentation, media: media, automaticDownload: automaticDownload, autoplayMedia: autoplayMedia, isRevealed: isRevealed)
        
    }
    static func labels(file: TelegramMediaFile, presentation: ChatMediaPresentation, isIncoming: Bool, isChatRelated: Bool, isCopyProtected: Bool) -> (uploading: NSAttributedString, downloading: NSAttributedString, finder: NSAttributedString, save: NSAttributedString, download: NSAttributedString) {
        let uploading: NSAttributedString = .initialize(string: L.messages.fileStateFetchingOut2("100"), font: .normalMonospaced(.text))
        let downloading: NSAttributedString = .initialize(string: L.messages.fileStateFetchingIn2("100"), font: .normalMonospaced(.text))

        
        var attr:NSMutableAttributedString = NSMutableAttributedString()
        let _ = attr.append(string: .prettySized(with: file.elapsedSize), color: presentation.grayText, font: .normalMonospaced(.text))
        if !(file.resource is LocalFileReferenceMediaResource) || isChatRelated  {
            if !isCopyProtected {
                let _ = attr.append(string: " - ", color: presentation.grayText, font: .normal(.text))
                
                let range = attr.append(string: L.messages.fileStateLocal, color: theme.bubbled && !isIncoming ? presentation.grayText : presentation.link, font: .medium(FontSize.text))
                attr.addAttribute(NSAttributedString.Key.link, value: "chat://file/finder", range: range)
            }
        }
        let finder = attr

        attr = NSMutableAttributedString()
        let _ = attr.append(string: .prettySized(with: file.elapsedSize), color: presentation.grayText, font: .normalMonospaced(.text))
        if !(file.resource is LocalFileReferenceMediaResource) || isChatRelated  {
            if !isCopyProtected {
                let _ = attr.append(string: " - ", color: presentation.grayText, font: .normal(.text))
                let range = attr.append(string: L.messages.fileStateSave, color: theme.bubbled && !isIncoming ? presentation.grayText : presentation.link, font: .medium(FontSize.text))
                attr.addAttribute(NSAttributedString.Key.link, value: "chat://file/save", range: range)
            }
        }
        let save = attr
        
        attr = NSMutableAttributedString()
        let _ = attr.append(string: .prettySized(with: file.elapsedSize), color: presentation.grayText, font: .normalMonospaced(.text))
        if !(file.resource is LocalFileReferenceMediaResource) || isChatRelated {
            let _ = attr.append(string: " - ", color: presentation.grayText, font: .normal(.text))
            let range = attr.append(string: L.messages.fileStateRemote, color:  theme.bubbled && !isIncoming ? presentation.grayText : presentation.link, font: .medium(.text))
            attr.addAttribute(NSAttributedString.Key.link, value: "chat://file/download", range: range)
        }
        return (uploading, downloading, finder, save, attr)
    }

    public override func makeLabelsForWidth(_ width: CGFloat) -> CGFloat {
        self.name = TextNode.layoutText(maybeNode: nameNode, .initialize(string: fileName , color: presentation.text, font: .medium(.text)), nil, 1, .middle, NSMakeSize(width - (hasThumb ? 80 : 50), 20), nil,false, .left)
        

        uploadingLayout.measure(width: width - (hasThumb ? 80 : 50))
        downloadingLayout.measure(width: width - (hasThumb ? 80 : 50))
        
        downloadLayout.measure(width: width - (hasThumb ? 80 : 50))
        finderLayout.measure(width: width - (hasThumb ? 80 : 50))
        saveLayout.measure(width: width - (hasThumb ? 80 : 50))
        
        return max(downloadLayout.layoutSize.width, uploadingLayout.layoutSize.width, finderLayout.layoutSize.width, downloadingLayout.layoutSize.width, self.name!.0.size.width) + (hasThumb ? 80 : 50)

    }
}

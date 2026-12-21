import ChatCore
import Cocoa
import ChatHistoryModel
import TelegramCore
import Postbox
import LoomAppKit; import Colors; import FoundationUtils
import InAppSettings
import ChatModeTypes
import InstantPageRendering
import Strings
import TelegramContext
import TelegramMedia
import TelegramTheme
import LoomUI

public class WPArticleLayout: WPLayout {
    
    
    public var isLoadingStory: Bool {
        guard let story = content.story, content.image == nil, content.file == nil else { return false }
        return ChatReferenceAvailability.resolve(hasContent: parent.associatedStories[story.storyId] != nil, referencesPending: context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: parent.id)) == .loading
    }

    public var imageSize:NSSize?
    public var contrainedImageSize:NSSize = NSMakeSize(54, 54)
    public var smallThumb:Bool = true
    public var imageArguments:TransformImageArguments?
    
    public private(set) var duration: LoomCoreTextBackend.LabelLayout?
    private let durationLabel: LoomCoreTextBackend.Label?

    public private(set) var groupLayout: GroupedLayout?
    public private(set) var parameters:[ChatMediaLayoutParameters] = []

    public init(with content: TelegramMediaWebpageLoadedContent, context: any AccountContextProtocol, chatInteraction:ChatInteraction, parent:Message, fontSize: CGFloat, presentation: WPLayoutPresentation, approximateSynchronousValue: Bool, downloadSettings: AutomaticMediaDownloadSettings, autoplayMedia: AutoplayMediaPreferences, theme: TelegramPresentationTheme, mayCopyText: Bool, entities: [MessageTextEntity]? = nil, adAttribute: AdMessageAttribute? = nil) {
        
        var content = content
        
        if let story = content.story, let media = parent.associatedStories[story.storyId]?.get(Stories.StoredItem.self) {
            switch media {
            case let .item(story):
                if let image = story.media as? TelegramMediaImage {
                    content = content.withUpdatedImage(image)
                } else if let file = story.media as? TelegramMediaFile {
                    content = content.withUpdatedFile(file)
                }
            default:
                break
            }
        }
        
        
        self.durationLabel = content.duration.map {
            .init(String.durationTransformed(elapsed: $0), font: .normal(.text), color: .white)
        }

        if content.type == "telegram_theme" {
            for case let .theme(theme) in content.attributes {
                for file in theme.files where file.mimeType == "application/x-tgtheme-macos" && !file.previewRepresentations.isEmpty {
                    content = content.withUpdatedFile(file)
                }
            }
        }

        super.init(with: content, context: context, chatInteraction: chatInteraction, parent:parent, fontSize: fontSize, presentation: presentation, approximateSynchronousValue: approximateSynchronousValue, mayCopyText: mayCopyText, entities: entities, adAttribute: adAttribute)
        
        if let mediaCount = mediaCount, mediaCount > 1 {
            let webpage = parent.media[0] as! TelegramMediaWebpage
            let cover: Media? = (content.file as Media?) ?? content.image
            let start = cover == nil ? 0 : 1
            var instantMedias = instantPageMedias(for: webpage).suffix(10).enumerated().map { index, media in
                media.withUpdatedIndex(index + start)
            }
            if let cover {
                instantMedias.insert(InstantPageMedia(index: 0, media: cover, webpage: webpage, url: nil, caption: nil, credit: nil), at: 0)
            }

            var messages:[Message] = []
            let groupingKey = arc4random64()
            for i in 0 ..< instantMedias.count {
                let media = instantMedias[i].media
                let message = parent.withUpdatedMedia([media]).withUpdatedStableId(arc4random()).withUpdatedId(MessageId(peerId: chatInteraction.peerId, namespace: Namespaces.Message.Local, id: MessageId.Id(i))).withUpdatedGroupingKey(groupingKey)
                messages.append(message)
                
                weak var weakParameters:ChatMediaGalleryParameters?
                
                let parameters = ChatMediaGalleryParameters(showMedia: { [weak self] _ in
                    guard let `self` = self else {return}
//
                    ChatNavigationHooks.shared.showInstantViewGallery(context, instantMedias, i, ChatHistoryEntryId.message(parent), parent, self.historyModel, weakParameters)
                    
                }, showMessage: { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: parent.id, string: nil), .CenterEmpty)
                }, isWebpage: chatInteraction.isLogInteraction, presentation: .make(for: message, account: context.account, renderType: presentation.renderType, theme: theme), media: media, automaticDownload: downloadSettings.isDownloable(message), autoplayMedia: autoplayMedia)
                
                weakParameters = parameters
                
                self.parameters.append(parameters)
            }
            groupLayout = GroupedLayout(messages)
        }
        
        if groupLayout == nil, let image = content.image, let dimensions = largestImageRepresentation(image.representations)?.dimensions.size {
            imageSize = dimensions
        }

        for attr in content.attributes {
            switch attr {
            case .stickerPack, .giftCollection, .aiTextStyle:
                imageSize = NSSize(width: 50, height: 50)
            case .starGift:
                imageSize = NSSize(width: 70, height: 70)
            case .giftAuction:
                imageSize = NSSize(width: 150, height: 150)
            default:
                break
            }
        }

        if let file = content.file, groupLayout == nil {
            if let dimensions = file.dimensions?.size {
                imageSize = dimensions
            } else if isTheme {
                imageSize = NSMakeSize(200, 200)
            }
        } else if isTheme {
            imageSize = NSMakeSize(260, 260)
        }
        
        
        if case let .wallpaper(_, _, preview)? = wallpaper?.chatHistoryInAppLink {
            switch preview {
            case .color: imageSize = NSSize(width: 150, height: 150)
            case .gradient: imageSize = NSSize(width: 200, height: 200)
            case .slug: break
            }
        }

        if isLoadingStory { imageSize = NSMakeSize(9, 16) }

        if ExternalVideoLoader.isPlayable(content) {
            _ = sharedVideoLoader.fetch(for: content).start()
        }
    }

    public var isFullImageSize: Bool {
        if isLoadingStory { return true }
        
        
        for attr in content.attributes {
            switch attr {
            case .stickerPack:
                return false
            case .giftAuction:
                return true
            default:
                break
            }
        }
        
        if let forceLargeMedia = parent.webpagePreviewAttribute?.forceLargeMedia {
            return forceLargeMedia
        }

        if content.type == "telegram_ad" {
            return content.isMediaLargeByDefault ?? false
        }
        
        if content.type == "telegram_background" || content.type == "telegram_theme" {
            return true
        }
       
        let website = content.websiteName?.lowercased()
        if let type = content.type, type == "photo" || type == "video" || website == "instagram" || website == "twitter"
            || content.instantPage != nil || content.text == nil {
            if let imageSize, imageSize.width < 200 {
                return false
            }
            return type != "telegram_user"
        }
        return content.text?.trimmed.isEmpty ?? true
    }

    public override func measure(width: CGFloat) {
        guard oldWidth != width else { return }
        super.measure(width: width)

        let maxw = min(width - insets.left - insets.right, 300)

        var contentSize:NSSize = NSMakeSize(maxw, 0)

        if let groupLayout = groupLayout {
            groupLayout.measure(NSMakeSize(maxw, maxw))

            contentSize.height += groupLayout.dimensions.height + 6
            contentSize.width = max(groupLayout.dimensions.width, contentSize.width)
        }

        let emptyColor: TransformImageEmptyColor?
        if case let .wallpaper(_, _, .slug(_, settings))? = wallpaper?.chatHistoryInAppLink, let color = settings.colors.first {
            if settings.colors.count > 1 {
                let intensity = settings.intensity.map { CGFloat($0) / 100 } ?? 0.5
                emptyColor = .gradient(colors: settings.colors.map { NSColor(argb: $0) }, intensity: intensity, rotation: settings.rotation)
            } else {
                emptyColor = .color(NSColor(argb: color))
            }
        } else {
            emptyColor = nil
        }

        var cutout: NSSize?
        if let imageSize = imageSize, isFullImageSize {

            if content.story != nil {
                contrainedImageSize = imageSize.aspectFitted(NSMakeSize(maxw, maxw))
            } else if isTheme || isAuction {
                contrainedImageSize = imageSize.fitted(NSMakeSize(maxw, maxw))
            } else {
                contrainedImageSize = imageSize.aspectFitted(NSMakeSize(maxw, maxw))
                if contrainedImageSize.width < 200 {
                    contrainedImageSize = NSMakeSize(maxw, maxw)
                }
            }

            smallThumb = false
            contentSize.height += contrainedImageSize.height
            contentSize.width = contrainedImageSize.width
            if hasText {
                contentSize.height += insets.top
            }
        } else if imageSize != nil, !isFullImageSize {
            contrainedImageSize = NSMakeSize(54, 54)
            cutout = NSMakeSize(contrainedImageSize.width + 16, contrainedImageSize.height + 10)
        }

        if let durationLabel = durationLabel {
            duration = LoomCoreTextBackend.LabelLayout(durationLabel, width: contentSize.width, alignment: .center)
        }

        measureText(width: contentSize.width, cutout: cutout)

        if let textLayout = textLayout {

            contentSize.height += textLayout.layoutSize.height

            if textCutout != nil {
                contentSize.height = max(imageSize != nil ? contrainedImageSize.height + imageInsets.top + imageInsets.bottom : 0, contentSize.height)
                contentSize.width = maxw
            } else if imageSize == nil {
                contentSize.width = max(max(textLayout.layoutSize.width, maxw), groupLayout?.dimensions.width ?? 0)
            }
        }

        if let imageSize = imageSize {
            let imgSize: NSSize
            if isTheme {
                imgSize = contrainedImageSize
            } else if action_text != nil {
                imgSize = imageSize.aspectFitted(contrainedImageSize)
            } else {
                imgSize = imageSize.aspectFilled(NSMakeSize(maxw, maxw))
            }

            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 4.0), imageSize: imgSize, boundingSize: contrainedImageSize, resizeMode: .blurBackground, emptyColor: emptyColor)
            if arguments != imageArguments {
                imageArguments = arguments
            }
        } else {
            self.imageArguments = nil
        }

        layout(with :contentSize)
    }
}

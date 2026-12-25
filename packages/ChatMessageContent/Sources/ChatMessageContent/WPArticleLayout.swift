import Foundation
import ChatCore
import ChatHistoryModel
import TelegramCore
import Postbox
import Colors; import FoundationUtils
import InAppSettings
import ChatModeTypes
import InstantPageRendering
import Strings
import TelegramContext
import TelegramMedia
import TelegramTheme
import LinkPreviewLayout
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
                let message = parent.withUpdatedMedia([media]).withUpdatedStableId(UInt32.random(in: .min ... .max)).withUpdatedId(MessageId(peerId: chatInteraction.peerId, namespace: Namespaces.Message.Local, id: MessageId.Id(i))).withUpdatedGroupingKey(groupingKey)
                messages.append(message)
                
                weak var weakParameters:ChatMediaGalleryParameters?
                
                let parameters = ChatMediaGalleryParameters(showMedia: { [weak self] _ in
                    guard let `self` = self else {return}
//
                    context.openGallery(.instant(instantMedias.map { .init(index: $0.index, media: $0.media, webpage: $0.webpage) }, index: i, stableId: ChatHistoryEntryId.message(parent), parent: parent), from: self.historyModel, interactions: weakParameters)
                    
                }, showMessage: { [weak chatInteraction] _ in
                    chatInteraction?.focusMessageId(nil, .init(messageId: parent.id, string: nil), .CenterEmpty)
                }, isWebpage: chatInteraction.isLogInteraction, presentation: .make(for: message, account: context.account, renderType: presentation.renderType, theme: theme), media: media, automaticDownload: downloadSettings.isDownloable(message), autoplayMedia: autoplayMedia)
                
                weakParameters = parameters
                
                self.parameters.append(parameters)
            }
            groupLayout = GroupedLayout(messages)
        }
        
        var hasGradientWallpaper = false
        if case let .wallpaper(_, _, preview)? = wallpaper?.chatHistoryInAppLink, case .gradient = preview { hasGradientWallpaper = true }
        imageSize = previewContent.pictureSize(image: content.image.flatMap { largestImageRepresentation($0.representations)?.dimensions.size },
                                               hasFile: content.file != nil, file: content.file?.dimensions?.size, hasAlbum: groupLayout != nil,
                                               hasGradientWallpaper: hasGradientWallpaper)

        if ExternalVideoLoader.isPlayable(content) {
            _ = sharedVideoLoader.fetch(for: content).start()
        }
    }

    private var previewContent: LinkPreviewContent {
        let attributes = content.attributes.map { attribute -> LinkPreviewContent.Attribute in
            switch attribute {
            case .stickerPack: return .stickerPack
            case .giftCollection: return .giftCollection
            case .aiTextStyle: return .aiTextStyle
            case .starGift: return .starGift
            case .giftAuction: return .giftAuction
            default: return .other
            }
        }
        return LinkPreviewContent(type: content.type, website: content.websiteName, text: content.text, attributes: attributes,
                                  hasInstantPage: content.instantPage != nil, hasStory: content.story != nil, isLoadingStory: isLoadingStory, isTheme: isTheme,
                                  forcesLargePicture: parent.webpagePreviewAttribute?.forceLargeMedia, prefersLargePicture: content.isMediaLargeByDefault)
    }

    public var isFullImageSize: Bool { previewContent.showsLargePicture(imageSize) }

    public override func measure(width: CGFloat) {
        guard oldWidth != width else { return }
        super.measure(width: width)

        let emptyColor: TransformImageEmptyColor?
        if case let .wallpaper(_, _, .slug(_, settings))? = wallpaper?.chatHistoryInAppLink, let color = settings.colors.first {
            if settings.colors.count > 1 {
                let intensity = settings.intensity.map { CGFloat($0) / 100 } ?? 0.5
                emptyColor = .gradient(colors: settings.colors.map { PlatformColor(argb: $0).cgColor }, intensity: intensity, rotation: settings.rotation)
            } else {
                emptyColor = .color(PlatformColor(argb: color).cgColor)
            }
        } else {
            emptyColor = nil
        }

        let measurement = LinkPreviewMeasurement(
            previewContent, width: width, insets: insets, pictureInsets: imageInsets, picture: imageSize, previousPictureSize: contrainedImageSize,
            hasText: hasText, hasAction: action_text != nil, duration: durationLabel,
            measureAlbum: groupLayout.map { group in
                { size in
                    group.measure(size)
                    return group.dimensions
                }
            },
            measureText: { width, cutout in
                measureText(width: width, cutout: cutout)
                return textLayout?.layoutSize
            }
        )
        contrainedImageSize = measurement.pictureSize
        if measurement.isLargePicture { smallThumb = false }
        duration = measurement.duration

        if let imgSize = measurement.pictureFill {
            let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 4.0), imageSize: imgSize, boundingSize: contrainedImageSize, resizeMode: .blurBackground, emptyColor: emptyColor)
            if arguments != imageArguments {
                imageArguments = arguments
            }
        } else {
            self.imageArguments = nil
        }

        layout(with: measurement.contentSize)
    }
}

import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Postbox
import ColorPalette
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaImages
import MediaFetchPolicy
import MediaSenderTypes
import MessageUtils
import InlineStickerLayer

public struct ChatReplyThumbnail {
    static let size = CGSize(width: 30, height: 30)

    let media: Media
    let dimensions: CGSize
    public let frame: CGRect
    let round: Bool
    public let signal: Signal<ImageDataTransformation, NoError>
    public let fetch: (() -> Disposable)?
    let source: String

    public var name: String {
        let mediaKey = media.id.map { "\($0.namespace):\($0.id)" } ?? "\(ObjectIdentifier(media))"
        return "chatreplythumbnail:\(source):\(mediaKey)"
    }

    public var arguments: TransformImageArguments {
        TransformImageArguments(corners: ImageCorners(radius: round ? Self.size.width / 2 : 2),
                                imageSize: dimensions.aspectFilled(Self.size), boundingSize: Self.size, intrinsicInsets: NSEdgeInsets())
    }

    public func cached(scale: CGFloat) -> Signal<TransformImageResult?, NoError> {
        cachedMedia(media: media, arguments: arguments, scale: scale)
    }

    public func cache(_ result: TransformImageResult, scale: CGFloat) {
        cacheMedia(result, media: media, arguments: arguments, scale: scale)
    }

    static func dimensions(_ media: Media) -> CGSize? {
        if let image = media as? TelegramMediaImage {
            return largestRepresentationForPhoto(image)?.dimensions.size
        }
        guard let file = media as? TelegramMediaFile else { return nil }
        return file.dimensions?.size ?? largestImageRepresentation(file.previewRepresentations)?.dimensions.size ?? (file.isAnimatedSticker ? size : nil)
    }

    static func preview(_ file: TelegramMediaFile) -> TelegramMediaImage? {
        guard let representation = firstImageRepresentation(file.previewRepresentations) else { return nil }
        return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil,
                                  reference: nil, partialReference: nil, flags: [])
    }
}

public class ReplyModel: ChatAccessoryModel {

    private let parent: Message?
    private let replyMessageId: MessageId
    public private(set) var replyMessage:Message?
    public var replyIsCopyProtected: Bool {
        replyMessage?.isCopyProtected() == true
    }
    private let isPinned:Bool
    private var isLoading: Bool = false
    private let fetchDisposable = MetaDisposable()
    private let headerAsName: Bool
    private let customHeader: String?
    private let translate: ChatLiveTranslateContext.State.Result?
    private let forceClassic: Bool
    private let plainHeader: Bool
    public private(set) var pollIcon: CGImage?
    private let quote: EngineMessageReplyQuote?
    private let innerSubject: EngineMessageReplyInnerSubject?
    public init(message: Message?, replyMessageId:MessageId, context: any AccountContextProtocol, replyMessage:Message? = nil, quote: EngineMessageReplyQuote? = nil, innerSubject: EngineMessageReplyInnerSubject? = nil, isPinned: Bool = false, presentation: ChatAccessoryPresentation? = nil, headerAsName: Bool = false, customHeader: String? = nil, drawLine: Bool = true, dismissReply: (()->Void)? = nil, translate: ChatLiveTranslateContext.State.Result? = nil, forceClassic: Bool = false, plainHeader: Bool = false) {
        self.parent = message
        self.replyMessageId = replyMessageId
        self.isPinned = isPinned
        self.replyMessage = replyMessage
        self.headerAsName = headerAsName
        self.customHeader = customHeader
        self.translate = translate
        self.forceClassic = forceClassic
        self.plainHeader = plainHeader
        self.quote = quote
        self.innerSubject = innerSubject
        super.init(context: context, presentation: presentation, drawLine: drawLine)
        
      
        let messageViewSignal: Signal<Message?, NoError> = context.account.postbox.messageView(replyMessageId)
        |> map {
            $0.message
        } |> deliverOnMainQueue
        
        if let replyMessage = replyMessage {
            make(with :replyMessage, display: false)
            self.nodeReady.set(.single(true))
        } else {
            make(with: nil, display: false)
        }
        if replyMessage == nil {
            nodeReady.set(messageViewSignal |> map { [weak self] message -> Bool in
                self?.make(with: message, isLoading: false, display: true)
                if message == nil {
                    dismissReply?()
                }
                return message != nil
             })
        }
       
    }
    
    public override var quoteIcon: CGImage? {
        if quote != nil {
            if self.parent?.replyAttribute?.isQuote == false {
                return super.quoteIcon
            } else {
                return presentation.quoteIcon
            }
        }
        return super.quoteIcon
    }
    
    public override var modelType: ChatAccessoryModel.ModelType {
        if isPinned || forceClassic {
            return .classic
        } else {
            return super.modelType
        }
    }
    
    
    public override weak var view:ChatAccessoryView? {
        didSet {
            updateImageIfNeeded(updatesView: false)
        }
    }
    
    public override var frame: NSRect {
        didSet {
            updateImageIfNeeded()
        }
    }
    
    public override var mediaInset: CGFloat {
        return updatedMedia != nil ? 30 + 6 : 0
    }
    
    deinit {
        fetchDisposable.dispose()
    }
    
    public func update() {
        self.make(with: replyMessage, isLoading: isLoading, display: true)
    }
    
    public override var updatedMedia: Media? {
        
        let anyMedia: Media? = self.quote?.media ?? (replyMessage?.containsSecretMedia == false ? self.replyMessage?.anyMedia : nil)
        
        if let media = anyMedia {
            if let image = media as? TelegramMediaImage {
                return image
            } else if let file = anyMedia as? TelegramMediaFile, (file.isVideo || file.isSticker || file.isGraphicFile) && !file.isVideoSticker {
                return file
            }
        }
        return nil
    }
    
    public func thumbnail(scale: CGFloat) -> ChatReplyThumbnail? {
        guard let message = replyMessage, let media = updatedMedia,
              let dimensions = ChatReplyThumbnail.dimensions(media) else { return nil }
        let account = context.account
        let reference = MessageReference(message)
        let size = ChatReplyThumbnail.size
        let signal: Signal<ImageDataTransformation, NoError>
        var fetch: (() -> Disposable)?
        if let image = media as? TelegramMediaImage {
            let imageReference = ImageMediaReference.message(message: reference, media: image)
            if message.isMediaSpoilered {
                signal = chatSecretPhoto(account: account, imageReference: imageReference, scale: scale)
            } else {
                signal = chatMessagePhotoThumbnail(account: account, imageReference: imageReference, scale: scale, synchronousLoad: false)
            }
            fetch = { chatMessagePhotoInteractiveFetched(account: account, imageReference: imageReference).start() }
        } else if let file = media as? TelegramMediaFile {
            let fileReference = FileMediaReference.message(message: reference, media: file)
            if file.isVideo {
                if message.isMediaSpoilered {
                    signal = chatSecretMessageVideo(account: account, fileReference: fileReference, scale: scale)
                } else {
                    signal = chatMessageVideoThumbnail(account: account, fileReference: fileReference, scale: scale, synchronousLoad: false)
                }
            } else if file.isAnimatedSticker {
                signal = chatMessageAnimatedSticker(postbox: account.postbox, file: fileReference, small: true, scale: scale, size: dimensions.aspectFitted(size), fetched: true, isVideo: file.isVideoSticker)
            } else if file.isSticker {
                signal = chatMessageSticker(postbox: account.postbox, file: fileReference, small: true, scale: scale, fetched: true)
            } else if let image = ChatReplyThumbnail.preview(file) {
                let imageReference = ImageMediaReference.message(message: reference, media: image)
                if message.isMediaSpoilered {
                    signal = chatSecretPhoto(account: account, imageReference: imageReference, scale: scale)
                } else {
                    signal = chatWebpageSnippetPhoto(account: account, imageReference: imageReference, scale: scale, small: true, synchronousLoad: true)
                }
            } else {
                return nil
            }
        } else {
            return nil
        }
        let frame = CGRect(origin: CGPoint(x: super.leftInset, y: mediaTopInset), size: size)
        return ChatReplyThumbnail(media: media, dimensions: dimensions, frame: frame, round: (media as? TelegramMediaFile)?.isInstantVideo == true,
                                  signal: signal, fetch: fetch, source: "message:\(message.id):\(message.isMediaSpoilered)")
    }

    private func updateImageIfNeeded(updatesView: Bool = true) {
        guard let view else { return }
        if let thumbnail = thumbnail(scale: view.accessoryScale) {
            let host = view.makeAccessoryImage()
            host.accessoryImageFrame = thumbnail.frame
            host.setAccessoryCachedSignal(thumbnail.cached(scale: System.backingScale))
            host.setAccessorySignal(thumbnail.signal, cacheImage: { thumbnail.cache($0, scale: System.backingScale) })
            fetchDisposable.set(thumbnail.fetch?())
            host.setAccessoryArguments(thumbnail.arguments)
            host.accessoryImageCornerRadius = thumbnail.round ? 15 : 0
        } else {
            fetchDisposable.set(nil)
            view.removeAccessoryImage()
        }
        if updatesView {
            view.updateModel(self, animated: false)
        }
    }

    public func make(with message:Message?, isLoading: Bool = true, display: Bool) -> Void {
        self.replyMessage = message
        self.isLoading = isLoading
        
        var display: Bool = display
        updateImageIfNeeded()

        if let message = message {
            
            
            
           
            
            var title: String? = message.effectiveAuthor?.displayTitle
            if let info = message.forwardInfo, quote == nil {
                title = info.authorTitle
            }
            for attr in message.attributes {
                if let _ = attr as? SourceReferenceMessageAttribute {
                    if let info = message.forwardInfo {
                        title = info.authorTitle
                    }
                    break
                }
            }
            if self.parent?.id == message.id {
                for attr in message.attributes {
                    if let attr = attr as? QuotedReplyMessageAttribute {
                        if let name = attr.authorName {
                            title = name
                        } else if let peerId = attr.peerId, let peer = message.peers[peerId] {
                            title = peer.displayTitle
                        } else {
                            title = ""
                        }
                    }
                }
            }
           
            if modelType == .classic {
                if quote != nil {
                    title = L.chat.replyQuotePanelTitle(title ?? "")
                } else {
                    title = L.chat.replyMessagePanelTitle(title ?? "")
                }
            }
            
            
            if isPinned {
                title = L.chat.headerPinnedMessage
            }
            
            var resetEntities: Bool = true
            
            var text: NSAttributedString
            if let translate = self.translate, let translateText = message.translationAttribute(toLang: translate.toLang)?.text  {
                text = .initialize(string: translateText, color: theme.colors.text, font: .normal(.text))
            } else {
                if let quote = quote {
                    let quoteText = ChatHistoryModelHooks.shared.messageReplyQuoteText(quote)
                    if quoteText.text.isEmpty, let media = quote.media {
                        let message = Message(media, stableId: 0, messageId: replyMessageId)
                        text = ChatHistoryModelHooks.shared.replyChatListText(context.account, message, context.isPremium, nil)
                    } else {
                        let textAttr: NSMutableAttributedString
                    
                        
                        textAttr = ChatHistoryModelHooks.shared.applyMessageEntities([TextEntitiesMessageAttribute(entities: quoteText.entities)], quoteText.text, nil, context, 13, { _,_, _, _ in }, presentation.enabledText, presentation.enabledText, presentation.enabledText, presentation.enabledText, presentation.app.dark, presentation.app.bubbled).mutableCopy() as! NSMutableAttributedString
                        
                        InlineStickerItem.apply(to: textAttr, associatedMedia: [:], entities: quoteText.entities, isPremium: context.isPremium, ignoreSpoiler: true)
                        text = textAttr
                        resetEntities = false
                    }
                    
                } else {
                    text = ChatHistoryModelHooks.shared.replyChatListText(context.account, message, context.isPremium, self.innerSubject ?? parent?.replyAttribute?.innerSubject)
                    if message.media.first is TelegramMediaPoll {
                        let subject = self.innerSubject ?? parent?.replyAttribute?.innerSubject
                        let isPollOption: Bool
                        if case .pollOption = subject {
                            isPollOption = true
                        } else {
                            isPollOption = false
                        }
                        let isIncoming = parent?.isIncoming(context.account, presentation.app.bubbled) ?? true
                        if isPollOption {
                            let poll = message.media.first as? TelegramMediaPoll
                            let isMultiple: Bool
                            switch poll?.kind {
                            case let .poll(multipleAnswers):
                                isMultiple = multipleAnswers
                            case let .quiz(multipleAnswers):
                                isMultiple = multipleAnswers
                            default:
                                isMultiple = false
                            }
                            self.pollIcon = presentation.app.chat.pollReplyOptionIcon(isIncoming, presentation.app.bubbled, isMultiple: isMultiple)
                        } else {
                            self.pollIcon = presentation.app.chat.pollReplyIcon(isIncoming, presentation.app.bubbled)
                        }
                        if let mutableText = text.mutableCopy() as? NSMutableAttributedString {
                            let range = mutableText.string.nsstring.range(of: "📊 ")
                            if range.location != NSNotFound {
                                mutableText.replaceCharacters(in: range, with: "")
                            }
                            text = mutableText
                        }
                    } else {
                        self.pollIcon = nil
                    }
                }
            }
            
            
            
            if let header = customHeader {
                self.header = .init(.initialize(string: header, color: presentation.colors.main, font: .medium(.text)), maximumNumberOfLines: 1)
            } else {
                let header = NSMutableAttributedString()
                header.append(string: !isPinned || headerAsName ? title : L.chat.headerPinnedMessage, color: presentation.colors.secondary ?? presentation.colors.main, font: .medium(.text))
                
                if !plainHeader, let parent = self.parent, parent.id.peerId != replyMessageId.peerId {
                    if let peer = message.peers[message.id.peerId] {
                        if peer.isChannel {
                            header.insert(.embedded(name: "Icon_Reply_Channel", color: presentation.colors.main, resize: false), at: 0)
                        } else if peer.isGroup || peer.isSupergroup {
                            header.append(.embedded(name: "Icon_Reply_Group", color: presentation.colors.main, resize: false))
                            header.append(string: peer.compactDisplayTitle, color: presentation.colors.main, font: .medium(.text))
                        } else if peer.isUser {
                            header.insert(.embedded(name: "Icon_Reply_User", color: presentation.colors.main, resize: false), at: 0)
                        }
                    }
                }
                

                self.header = .init(header, maximumNumberOfLines: 1)
            }
            let attr = NSMutableAttributedString()
            attr.append(text)
            if resetEntities {
                attr.addAttribute(.foregroundColor, value: presentation.enabledText, range: attr.range)
                attr.addAttribute(.font, value: NSFont.normal(.text), range: attr.range)
            }
            
            
            let maximumNumberOfLines: Int32 = quote != nil && message.replyAttribute == nil && self.modelType == .modern ? 8 : 1
            self.message = .init(attr.previewPrefix(lines: Int(maximumNumberOfLines)), maximumNumberOfLines: maximumNumberOfLines, cutout: self.cutout)
        } else {
            self.header = nil
            self.message = .init(.initialize(string: isLoading ? L.messages.replyLoadingLoading : L.messages.deletedMessage, color: presentation.enabledText, font: .normal(.text)), maximumNumberOfLines: 1, cutout: self.cutout)
            display = true
        }
        
       
        
        if !isLoading {
            measureSize(width, sizeToFit: sizeToFit)
            display = true
        }
        if display {
            self.view?.setFrameSize(self.size)
            //self.setNeedDisplay()
        }
    }
    
    private var _shimm: (NSPoint, CGImage?) = (.zero, nil)
    public override var shimm: (NSPoint, CGImage?) {
        return _shimm
    }

    
}







public class StoryReplyModel: ChatAccessoryModel {

    private let msg:Message
    private let story: Stories.StoredItem
    private let fetchDisposable = MetaDisposable()
    private let storyId: StoryId
    public init(message: Message, storyId: StoryId, story:Stories.StoredItem, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil) {
        self.msg = message
        self.storyId = storyId
        self.story = story
        
        super.init(context: context, presentation: presentation, drawLine: true)
        
        self.make(message: message, display: true)
       
    }
    
    public override weak var view:ChatAccessoryView? {
        didSet {
            updateImageIfNeeded()
        }
    }
    
    public override var frame: NSRect {
        didSet {
            updateImageIfNeeded()
        }
    }
    
    public var isUnsupported: Bool {
        if case let .item(item) = self.story, let media = item.media {
            if media is TelegramMediaUnsupported {
                return true
            }
        }
        return false
    }
    
    public override var mediaInset: CGFloat {
        return 36
    }
    public override var cutout: TextViewCutout? {
        let cutoutSize: CGSize = .init(width: 36, height: 18)
        return TextViewCutout(topLeft: cutoutSize)
    }
    
    
    deinit {
        fetchDisposable.dispose()
    }
    
    public func update() {
        self.make(message: self.msg, display: true)
    }
    
    public override var updatedMedia: Media? {
        if case let .item(item) = self.story, let media = item.media {
            var updatedMedia: Media?
            
            if let image = media as? TelegramMediaImage {
                updatedMedia = image
            } else if let file = media as? TelegramMediaFile, (file.isVideo || file.isSticker || file.isGraphicFile) && !file.isVideoSticker {
                updatedMedia = file
            }
            return updatedMedia
        }
        return nil
    }
    
    public func thumbnail(scale: CGFloat) -> ChatReplyThumbnail? {
        guard let peer = msg.peers[storyId.peerId], let peerReference = PeerReference(peer),
              let media = updatedMedia, case let .item(item) = story,
              let dimensions = ChatReplyThumbnail.dimensions(media) else { return nil }
        let account = context.account
        let signal: Signal<ImageDataTransformation, NoError>
        var fetch: (() -> Disposable)?
        if let image = media as? TelegramMediaImage {
            let reference = ImageMediaReference.story(peer: peerReference, id: item.id, media: image)
            signal = chatMessagePhotoThumbnail(account: account, imageReference: reference, scale: scale, synchronousLoad: false)
            fetch = { chatMessagePhotoInteractiveFetched(account: account, imageReference: reference).start() }
        } else if let file = media as? TelegramMediaFile, file.isVideo {
            signal = chatMessageVideoThumbnail(account: account, fileReference: .story(peer: peerReference, id: item.id, media: file), scale: scale, synchronousLoad: false)
        } else if let file = media as? TelegramMediaFile, let image = ChatReplyThumbnail.preview(file) {
            signal = chatWebpageSnippetPhoto(account: account, imageReference: .story(peer: peerReference, id: item.id, media: image), scale: scale, small: true, synchronousLoad: true)
        } else {
            return nil
        }
        let size = ChatReplyThumbnail.size
        let y = floorToScreenPixels(System.backingScale, topOffset + (max(34, self.size.height) - topOffset - size.height) / 2)
        let frame = CGRect(origin: CGPoint(x: super.leftInset, y: y), size: size)
        return ChatReplyThumbnail(media: media, dimensions: dimensions, frame: frame, round: false,
                                  signal: signal, fetch: fetch, source: "story:\(storyId.peerId):\(item.id)")
    }

    private func updateImageIfNeeded() {
        guard let view else { return }
        if let thumbnail = thumbnail(scale: view.backingScaleFactor) {
            let imageView = view.imageView ?? TransformImageView()
            if view.imageView == nil {
                view.imageView = imageView
                view.addSubview(imageView)
            }
            imageView.frame = thumbnail.frame
            imageView.setSignal(signal: thumbnail.cached(scale: System.backingScale), clearInstantly: false)
            imageView.setSignal(thumbnail.signal, animate: true, synchronousLoad: true, cacheImage: { thumbnail.cache($0, scale: System.backingScale) })
            fetchDisposable.set(thumbnail.fetch?())
            imageView.set(arguments: thumbnail.arguments)
        } else {
            fetchDisposable.set(nil)
            view.removeAccessoryImage()
        }
        view.updateModel(self, animated: false)
    }

    public func make(message: Message, display: Bool) -> Void {
        
        guard let peer = message.peers[storyId.peerId] else {
            return
        }
        
        var display: Bool = display
        updateImageIfNeeded()
        
        let title: String = peer.displayTitle
        let text: NSAttributedString = .initialize(string: isUnsupported ? L.chatList.storyUnsupported : L.chatList.story, color: presentation.disabledText, font: .normal(.text))
        self.header = .init(.initialize(string: title, color: presentation.colors.main, font: .medium(.text)), maximumNumberOfLines: 1)
        self.message = .init(text, maximumNumberOfLines: 1, cutout: cutout)
        
        measureSize(width, sizeToFit: sizeToFit)
        display = true

        if display {
            self.view?.setFrameSize(self.size)
            self.setNeedDisplay()
        }
    }
    
    public override func measureSize(_ width: CGFloat = 0, sizeToFit: Bool = false) {
        super.measureSize(width, sizeToFit: sizeToFit)
    }
    
    private var _shimm: (NSPoint, CGImage?) = (.zero, nil)
    public override var shimm: (NSPoint, CGImage?) {
        return _shimm
    }
}



public class SummarizeReplyModel: ChatAccessoryModel {

    private let messageId: MessageId
    public let dismiss: ()->Void
    public let showInfo: ()->Void

    public init(messageId: MessageId, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil, dismiss: @escaping ()->Void) {
        self.messageId = messageId
        self.dismiss = dismiss
        self.showInfo = { [weak context] in
            if let context = context {
                ChatHistoryModelHooks.shared.showAboutCocoonModal(context)
            }
        }
        super.init(context: context, presentation: presentation, drawLine: true)
        self.isSummarize = true
        make()
    }

    private func make() {
        self.header = .init(.initialize(string: L.aiSummary.title, color: presentation.colors.main, font: .medium(.text)), maximumNumberOfLines: 1)
        self.message = .init(.initialize(string: L.aiSummary.clickToSeeOriginal, color: presentation.colors.main.withAlphaComponent(0.8), font: .normal(.text)), maximumNumberOfLines: 1)
        measureSize(width, sizeToFit: sizeToFit)
    }
}

public class ExpiredStoryReplyModel: ChatAccessoryModel {

    private let msg:Message
    private let storyId: StoryId
    private let bubbled: Bool
    public init(message: Message, storyId: StoryId, bubbled: Bool, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil) {
        self.msg = message
        self.bubbled = bubbled
        self.storyId = storyId
        super.init(context: context, presentation: presentation, drawLine: true)
        
        self.make(message: message, display: true)
       
    }
    
    public func update() {
        self.make(message: self.msg, display: true)
    }
    
    public func make(message: Message, display: Bool) -> Void {
        
        guard let peer = message.peers[storyId.peerId] else {
            return
        }
                
        let title: String = peer.displayTitle
        let text: NSMutableAttributedString = .init()
        text.append(string: clown_space, color: presentation.disabledText, font: .normal(.text))
        text.append(string: L.chat.replyExpiredStory, color: presentation.disabledText, font: .normal(.text))
        

        if let file = ChatHistoryModelHooks.shared.expiredStoryMonochromeFile() {
            text.addAttribute(TextInputAttributes.embedded, value: InlineStickerItem(source: .attribute(.init(fileId: file.fileId.id, file: file, emoji: clown))), range: NSMakeRange(0, 2))
        }


        
        self.header = .init(.initialize(string: title, color: presentation.colors.main, font: .medium(.text)), maximumNumberOfLines: 1)
        self.message = .init(text, maximumNumberOfLines: 1)
        
        measureSize(width, sizeToFit: sizeToFit)
        
    }
    
    public override func measureSize(_ width: CGFloat = 0, sizeToFit: Bool = false) {
        super.measureSize(width, sizeToFit: sizeToFit)
    }
    
    private var _shimm: (NSPoint, CGImage?) = (.zero, nil)
    public override var shimm: (NSPoint, CGImage?) {
        return _shimm
    }

    
}





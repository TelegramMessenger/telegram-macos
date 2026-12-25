import TelegramCore
import InAppSettings
import InlineStickerLayer
import Foundation; import InputTextView
import Postbox
import TelegramTheme
import TelegramUtils
import TelegramMedia
import ChatModeTypes
import LoomUI

public class ChatFileLayoutParameters : ChatMediaGalleryParameters {
    public var name: LoomCoreTextBackend.LabelLayout?
    public let hasThumb:Bool
    public let fileName:String
    public private(set) var finderLabel: TelegramTextLayout?
    public private(set) var downloadLabel: TelegramTextLayout?
    private let labels: (uploading: ChatTextSpans, downloading: ChatTextSpans, finder: ChatTextSpans, download: ChatTextSpans)
    private var measuredLabels: (inputWidth: CGFloat, width: CGFloat)?
    public let isCopyProtected: Bool
    public static let modelPreviewSpacing: CGFloat = 8, modelPreviewWidth: CGFloat = 320
    public static func modelPreviewHeight(_ width: CGFloat) -> CGFloat { floor(min(240, width * 0.75)) }
    public init(fileName:String, hasThumb: Bool, presentation: ChatMediaPresentation, media: Media, automaticDownload: Bool, isIncoming: Bool, autoplayMedia: AutoplayMediaPreferences, isChatRelated: Bool = false, isCopyProtected: Bool, isRevealed: Bool? = nil) {
        self.fileName = fileName
        self.hasThumb = hasThumb
        self.isCopyProtected = isCopyProtected
        
        let file = media as! TelegramMediaFile
        
        
        labels = Self.labels(file: file, presentation: presentation, isIncoming: isIncoming, isChatRelated: isChatRelated, isCopyProtected: isCopyProtected)
        super.init(isWebpage: false, presentation: presentation, media: media, automaticDownload: automaticDownload, autoplayMedia: autoplayMedia, isRevealed: isRevealed)
        
    }
    public static func labels(file: TelegramMediaFile, presentation: ChatMediaPresentation, isIncoming: Bool, isChatRelated: Bool, isCopyProtected: Bool) -> (uploading: ChatTextSpans, downloading: ChatTextSpans, finder: ChatTextSpans, download: ChatTextSpans) {
        let uploading = ChatTextSpans(L.messages.fileStateFetchingOut2("100"), color: presentation.grayText, font: .normalMonospaced(.text))
        let downloading = ChatTextSpans(L.messages.fileStateFetchingIn2("100"), color: presentation.grayText, font: .normalMonospaced(.text))
        func sizeLabel(action: String, link: String, showsAction: Bool) -> ChatTextSpans {
            var segments = [ChatTextSpans.Segment(.prettySized(with: file.elapsedSize))]
            if showsAction {
                segments.append(.init(" - ", font: .normal(.text)))
                segments.append(.init(action, color: theme.bubbled && !isIncoming ? presentation.grayText : presentation.link, font: .medium(.text), link: link))
            }
            return ChatTextSpans(segments: segments, color: presentation.grayText, font: .normalMonospaced(.text))
        }
        let hasActions = !(file.resource is LocalFileReferenceMediaResource) || isChatRelated
        let finder = sizeLabel(action: L.messages.fileStateLocal, link: "chat://file/finder", showsAction: hasActions && !isCopyProtected)
        let download = sizeLabel(action: L.messages.fileStateRemote, link: "chat://file/download", showsAction: hasActions)
        return (uploading, downloading, finder, download)
    }

    public override func makeLabelsForWidth(_ width: CGFloat) -> CGFloat {
        let inset: CGFloat = hasThumb ? 80 : 50
        let name = LoomCoreTextBackend.LabelLayout.reusing(self.name, .init(fileName, font: .medium(.text), color: presentation.text.cgColor), truncation: .middle, width: width - inset)
        self.name = name
        return max(name.size.width, measureLabels(width: width - inset)) + inset
    }

    private func measureLabels(width: CGFloat) -> CGFloat {
        if let measuredLabels, measuredLabels.inputWidth == width { return measuredLabels.width }
        func label(_ text: ChatTextSpans, replacing previous: TelegramTextLayout?) -> TelegramTextLayout {
            text.paragraph.layout(width: width, lineLimit: 1).selectable(alwaysStaticItems: true, replacing: previous)
        }
        let finder = label(labels.finder, replacing: finderLabel)
        let download = label(labels.download, replacing: downloadLabel)
        let transferWidths = [labels.uploading, labels.downloading].map { $0.paragraph.layout(width: width).size.width }
        let labelsWidth = transferWidths.reduce(max(finder.layoutSize.width, download.layoutSize.width), max)
        finderLabel = finder
        downloadLabel = download
        measuredLabels = (width, labelsWidth)
        return labelsWidth
    }
}

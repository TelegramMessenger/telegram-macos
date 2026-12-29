import Foundation
import TelegramCore
import InAppSettings
import TelegramTheme
import TelegramUtils
import TelegramMedia
import InlineStickerLayer
import InputTextView
import LoomUI

public class ChatMediaMusicLayoutParameters : ChatMediaLayoutParameters {
    public let file: TelegramMediaFile
    public var resource: TelegramMediaResource { file.resource }
    public let title:String?
    public let performer:String?
    public let isWebpage: Bool
    private static let textInset: CGFloat = 50
    private let name: LoomCoreTextBackend.Label
    private let duration: LoomCoreTextBackend.Label
    private let fileSize: LoomCoreTextBackend.Label
    private var labelsWidth: CGFloat?
    private var fileSizeWidth: CGFloat = 0
    public private(set) var nameLayout = TelegramTextLayout(LoomCoreTextBackend.Label.empty)
    public private(set) var durationLayout = TelegramTextLayout(LoomCoreTextBackend.Label.empty)
    public let showPlayer:(APController) -> Void
    public init(name: LoomCoreTextBackend.Label, duration: LoomCoreTextBackend.Label, fileSize: LoomCoreTextBackend.Label,
                isWebpage: Bool, title: String?, performer: String?, showPlayer: @escaping (APController) -> Void,
                presentation: ChatMediaPresentation, media: TelegramMediaFile, automaticDownload: Bool) {
        self.name = name
        self.duration = duration
        self.fileSize = fileSize
        self.showPlayer = showPlayer
        self.isWebpage = isWebpage
        self.title = title
        self.performer = performer
        self.file = media
        super.init(presentation: presentation, media: media, automaticDownload: automaticDownload, autoplayMedia: AutoplayMediaPreferences.defaultSettings, isRevealed: nil)
    }
    
    public override func makeLabelsForWidth(_ width: CGFloat) -> CGFloat {
        let textWidth = width - Self.textInset
        if labelsWidth != textWidth {
            labelsWidth = textWidth
            nameLayout = TelegramTextLayout(name, width: textWidth, lineLimit: 1)
            durationLayout = TelegramTextLayout(duration, width: textWidth, lineLimit: 1)
            fileSizeWidth = TelegramTextLayout(fileSize, width: textWidth, lineLimit: 1, truncation: .middle).size.width
        }
        return max(nameLayout.layoutSize.width, durationLayout.layoutSize.width, fileSizeWidth) + Self.textInset
    }
}

import PlatformServices
import TelegramCore
import InAppSettings
import Postbox
import Colors
import SwiftSignalKit
import TelegramMedia; import OnDeviceSpeech
import TelegramContext
import TelegramTheme
import TelegramUtils
import ChatModeTypes
import LoomUI

open class ChatMediaLayoutParameters : Equatable {
    
    public weak var feedInteraction: ChatInteraction?
    public var showMedia:(Message)->Void = {_ in }
    public var showMessage:(Message)->Void = {_ in }
    
    public let isRevealed: Bool
    public var forceSpoiler: Bool = false
    public var payAmount: Int64? = nil
    public var isProtected: Bool = false
    public var canReveal: Bool = true
    
    public var colors: [LottieColor]


    public var revealMedia:(Message)->Void = { _ in }
    
    public var chatLocationInput:(Message)->ChatLocationInput = { _ in fatalError() }
    public var chatMode:ChatMode = .history

    private var playsSingleAudioResource: Bool {
        if chatMode.customChatContents?.kind.isAIAssistant == true { return true }
        if let voice = self as? ChatMediaVoiceLayoutParameters { return voice.isWebpage }
        if let music = self as? ChatMediaMusicLayoutParameters { return music.isWebpage }
        if let video = self as? ChatMediaVideoMessageLayoutParameters { return video.isWebpage }
        return false
    }
    
    private func singleAudioId(for message: Message) -> AnyHashable {
        if let video = self as? ChatMediaVideoMessageLayoutParameters, video.isWebpage, let file = media as? TelegramMediaFile {
            return AnyHashable(file.fileId)
        }
        return AnyHashable(APEntryId.message(message))
    }

    public func toggleAudio(_ message: Message, resource: MediaResourceId, context: any AccountContextProtocol) -> Bool {
        guard let controller = APController.current(context) else { return false }
        if playsSingleAudioResource {
            guard let song = controller.currentSong, case let .single(wrapper) = song.entry,
                  wrapper.resource.id == resource, wrapper.id == singleAudioId(for: message) else { return false }
            return controller.playOrPause()
        }
        return controller.playOrPause(message.id)
    }

    public func audioController(for message: Message, file: TelegramMediaFile, context: any AccountContextProtocol) -> APController {
        let music = self as? ChatMediaMusicLayoutParameters
        if playsSingleAudioResource {
            let name = music != nil ? music?.title : (file.isInstantVideo ? L.audioController.videoMessage : L.audioController.voiceMessage)
            let wrapper = APSingleWrapper(resource: file.resource, mimeType: file.mimeType, name: name,
                                          performer: music != nil ? music?.performer : message.author?.displayTitle,
                                          duration: file.duration, id: singleAudioId(for: message), file: file)
            return APSingleResourceController(context: context, wrapper: wrapper, streamable: music != nil, volume: (self as? ChatMediaVideoMessageLayoutParameters)?.isWebpage == true ? 1 : FastSettings.volumeRate)
        }
        if music != nil {
            return APChatMusicController(context: context, chatLocationInput: chatLocationInput(message), isScheduled: chatMode == .scheduled, index: MessageIndex(message), volume: FastSettings.volumeRate)
        }
        return APChatVoiceController(context: context, chatLocationInput: chatLocationInput(message), isScheduled: chatMode == .scheduled, index: MessageIndex(message), volume: FastSettings.volumeRate)
    }

    public var getUpdatingMediaProgress:(MessageId)->Signal<Float?, NoError> = { _ in return .single(nil) }
    public var cancelOperation:(Message, Media)->Void = { _, _ in }
    
    public let presentation: ChatMediaPresentation
    public let media: Media
    
    
    public var runEmojiScreenEffect:(String)->Void = { _ in }
    
    public var runPremiumScreenEffect:(Message)->Void = { _ in }
    
    public var markDiceAsPlayed:(Message)->Void = { _ in }
    public var dicePlayed:(Message)->Bool = { _ in return true }
    
    public var mirror: Bool = false
    
    private var _timeCodeInitializer: Double? = nil

    public var timeCodeInitializer:Double? {
        let current = self._timeCodeInitializer
        self._timeCodeInitializer = nil
        return current
    }
    
    public func remove_timeCodeInitializer() {
        self._timeCodeInitializer = nil
    }
    
    public func set_timeCodeInitializer(_ timecode: Double?) {
        self._timeCodeInitializer = timecode
    }
    
    public let automaticDownload: Bool
    
    public let autoplayMedia: AutoplayMediaPreferences
    
    public var autoplay: Bool
    public var preload: Bool {
        return autoplayMedia.preloadVideos
    }
    
    public var automaticDownloadFunc:(Message)->Bool
    
    public var fillContent: Bool? = nil
    public var bubbleCorners: () -> LoomImageOptions? = { nil }

    public init(presentation: ChatMediaPresentation, media: Media, automaticDownload: Bool = true, autoplayMedia: AutoplayMediaPreferences = .defaultSettings, isRevealed: Bool? = nil, colors: [LottieColor] = []) {
        self.automaticDownloadFunc = { _ in
            return automaticDownload
        }
        self.presentation = presentation
        self.media = media
        self.colors = colors
        self.isRevealed = isRevealed ?? false
        self.autoplayMedia = autoplayMedia
        self.automaticDownload = automaticDownload
        if let media = media as? TelegramMediaFile {
            self.autoplay = media.isVideo && media.isAnimated ? autoplayMedia.gifs : autoplayMedia.videos
        } else {
            self.autoplay = false
        }
    }
    
    
    public static func layout(for media:TelegramMediaFile, isWebpage: Bool, chatInteraction:ChatInteraction, presentation: ChatMediaPresentation, automaticDownload: Bool, isIncoming: Bool, isFile: Bool = false, autoplayMedia: AutoplayMediaPreferences, isChatRelated: Bool = false, isCopyProtected: Bool = false, isRevealed: Bool? = nil) -> ChatMediaLayoutParameters {
        layout(for: media, isWebpage: isWebpage, showPlayer: chatInteraction.inlineAudioPlayer, isLogInteraction: chatInteraction.isLogInteraction,
               presentation: presentation, automaticDownload: automaticDownload, isIncoming: isIncoming, isFile: isFile,
               autoplayMedia: autoplayMedia, isChatRelated: isChatRelated, isCopyProtected: isCopyProtected, isRevealed: isRevealed)
    }

    public static func layout(for media: TelegramMediaFile, isWebpage: Bool, showPlayer: @escaping (APController) -> Void, isLogInteraction: Bool, presentation: ChatMediaPresentation, automaticDownload: Bool, isIncoming: Bool, isFile: Bool = false, autoplayMedia: AutoplayMediaPreferences, isChatRelated: Bool = false, isCopyProtected: Bool = false, isRevealed: Bool? = nil) -> ChatMediaLayoutParameters {
        if media.isInstantVideo && !isFile {
            var duration:Double = 0
            for case let .Video(videoDuration, _, _, _, _, _, _) in media.attributes {
                duration = videoDuration
            }
            
            return ChatMediaVideoMessageLayoutParameters(showPlayer:showPlayer, duration: duration, isWebpage: isWebpage || isLogInteraction, presentation: presentation, media: media, automaticDownload: automaticDownload, autoplayMedia: autoplayMedia, isRevealed: isRevealed)
        } else if media.isVoice && !isFile {
            var waveform:AudioWaveform? = nil
            var duration:Double = 0
            for case let .Audio(_, audioDuration, _, _, data) in media.attributes {
                if let data {
                    waveform = AudioWaveform(bitstream: data, bitsPerSample: 5)
                }
                duration = Double(audioDuration)
            }
            
            return ChatMediaVoiceLayoutParameters(showPlayer:showPlayer, waveform:waveform, duration: duration, isMarked: true, isWebpage: isWebpage || isLogInteraction, resource: media.resource, presentation: presentation, media: media, automaticDownload: automaticDownload)
        } else if media.isMusic && !isFile {
            var audioTitle:String?
            var audioPerformer:String?
            
            var duration:Int = 0
            for case let .Audio(_, audioDuration, title, performer, _) in media.attributes {
                duration = audioDuration
                audioTitle = title
                audioPerformer = performer
                break
            }
            
            let name: String?
            if let title = audioTitle, let audioPerformer, !title.isEmpty || !audioPerformer.isEmpty {
                name = title + " - " + audioPerformer
            } else {
                name = media.fileName
                audioTitle = media.fileName
            }
            let title = LoomCoreTextBackend.Label(name ?? "", font: .medium(.title), color: presentation.text.cgColor)
            let durationText = LoomCoreTextBackend.Label(String.durationTransformed(elapsed: duration), font: .normal(.title), color: presentation.grayText.cgColor)
            let fileSize = LoomCoreTextBackend.Label((media.size ?? 0).prettyNumber, font: .normal(.title), color: presentation.grayText.cgColor)
            return ChatMediaMusicLayoutParameters(name: title, duration: durationText, fileSize: fileSize, resource: media.resource, isWebpage: isWebpage,
                                                  title: audioTitle, performer: audioPerformer, showPlayer: showPlayer, presentation: presentation,
                                                  media: media, automaticDownload: automaticDownload)
        } else {
            return ChatFileLayoutParameters(fileName: media.fileName ?? "Unknown.file", hasThumb: !media.previewRepresentations.isEmpty, presentation: presentation, media: media, automaticDownload: automaticDownload, isIncoming: isIncoming, autoplayMedia: autoplayMedia, isChatRelated: isChatRelated, isCopyProtected: isCopyProtected, isRevealed: isRevealed)
        }
    }
    
    @discardableResult open func makeLabelsForWidth(_ width: CGFloat) -> CGFloat {
        return 0
    }
    
}

open class ChatMediaGalleryParameters : ChatMediaLayoutParameters {
    public init(showMedia:@escaping(Message)->Void = { _ in }, showMessage:@escaping(Message)->Void = { _ in }, isWebpage _: Bool, presentation: ChatMediaPresentation = .Empty, media: Media, automaticDownload: Bool, autoplayMedia: AutoplayMediaPreferences = AutoplayMediaPreferences.defaultSettings, isRevealed: Bool? = nil) {
        super.init(presentation: presentation, media: media, automaticDownload: automaticDownload, autoplayMedia: autoplayMedia, isRevealed: isRevealed)
        self.showMedia = showMedia
        self.showMessage = showMessage
    }
}

public func ==(lhs:ChatMediaLayoutParameters, rhs:ChatMediaLayoutParameters) -> Bool {
    return false
}

public extension LoomImageOptions {
    static func chatMedia(_ positionFlags: PlatformCorners?, bubble: LoomImageOptions?, inner: CGFloat = .cornerRadius) -> LoomImageOptions {
        func corner(_ mask: PlatformCorners, _ edge: CGFloat?) -> CGFloat {
            guard let positionFlags, positionFlags.contains(mask) else {
                return inner
            }
            return edge ?? inner * 3 + 2
        }
        return LoomImageOptions(
            topLeft: corner(.topLeft, bubble?.topLeft),
            topRight: corner(.topRight, bubble?.topRight),
            bottomLeft: corner(.bottomLeft, bubble?.bottomLeft),
            bottomRight: corner(.bottomRight, bubble?.bottomRight)
        )
    }
}

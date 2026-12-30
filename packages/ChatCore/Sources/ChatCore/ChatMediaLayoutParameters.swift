import PlatformServices
import TelegramCore
import InAppSettings
import Colors
import SwiftSignalKit
import TelegramMedia; import OnDeviceSpeech
import TelegramMediaResources
import TelegramContext
import TelegramTheme
import TelegramUtils
import ChatModeTypes
import LoomUI

open class ChatMediaLayoutParameters : Equatable {
    
    public weak var feedInteraction: ChatInteraction?
    public var showMedia:(EngineRawMessage)->Void = {_ in }
    public var showMessage:(EngineRawMessage)->Void = {_ in }
    
    public let isRevealed: Bool
    public var forceSpoiler: Bool = false
    public var payAmount: Int64? = nil
    public var isProtected: Bool = false
    
    public var colors: [LottieColor]


    public var revealMedia:(EngineRawMessage)->Void = { _ in }
    
    public var chatLocationInput:(EngineRawMessage)->EngineChatLocationInput = { _ in fatalError() }
    public var chatMode:ChatMode = .history

    private var playsSingleAudioResource: Bool {
        if chatMode.customChatContents?.kind.isAIAssistant == true { return true }
        if let voice = self as? ChatMediaVoiceLayoutParameters { return voice.isWebpage }
        if let music = self as? ChatMediaMusicLayoutParameters { return music.isWebpage }
        if let video = self as? ChatMediaVideoMessageLayoutParameters { return video.isWebpage }
        return false
    }
    
    private func singleAudioId(for message: EngineRawMessage) -> AnyHashable {
        if let video = self as? ChatMediaVideoMessageLayoutParameters, video.isWebpage, let file = media as? TelegramMediaFile {
            return AnyHashable(file.fileId)
        }
        return AnyHashable(APEntryId.message(message))
    }

    public func toggleAudio(_ message: EngineRawMessage, resource: EngineRawMediaResourceId, context: any AccountContextProtocol) -> Bool {
        guard let controller = APController.current(context) else { return false }
        if playsSingleAudioResource {
            guard let song = controller.currentSong, case let .single(wrapper) = song.entry,
                  wrapper.resource.id == resource, wrapper.id == singleAudioId(for: message) else { return false }
            return controller.playOrPause()
        }
        return controller.playOrPause(message.id)
    }

    public func audioController(for message: EngineRawMessage, file: TelegramMediaFile, context: any AccountContextProtocol) -> APController {
        let music = self as? ChatMediaMusicLayoutParameters
        if playsSingleAudioResource {
            let name = music != nil ? music?.title : (file.isInstantVideo ? L.audioController.videoMessage : L.audioController.voiceMessage)
            let wrapper = APSingleWrapper(resource: file.resource, mimeType: file.mimeType, name: name,
                                          performer: music != nil ? music?.performer : message.author?.displayTitle,
                                          duration: file.duration, id: singleAudioId(for: message), file: file)
            return APSingleResourceController(context: context, wrapper: wrapper, streamable: music != nil, volume: (self as? ChatMediaVideoMessageLayoutParameters)?.isWebpage == true ? 1 : DeviceSettings.volumeRate)
        }
        if music != nil {
            return APChatMusicController(context: context, chatLocationInput: chatLocationInput(message), isScheduled: chatMode == .scheduled, index: EngineMessage.Index(message), volume: DeviceSettings.volumeRate)
        }
        return APChatController(context: context, chatLocationInput: chatLocationInput(message), isScheduled: chatMode == .scheduled, index: EngineMessage.Index(message), volume: DeviceSettings.volumeRate, voice: true)
    }

    public var getUpdatingMediaProgress:(EngineMessage.Id)->Signal<Float?, NoError> = { _ in return .single(nil) }
    public var cancelOperation:(EngineRawMessage, EngineRawMedia)->Void = { _, _ in }
    
    public let presentation: ChatMediaPresentation
    public let media: EngineRawMedia
    
    
    public var runEmojiScreenEffect:(String)->Void = { _ in }
    
    public var runPremiumScreenEffect:(EngineRawMessage)->Void = { _ in }
    
    public var markDiceAsPlayed:(EngineRawMessage)->Void = { _ in }
    public var dicePlayed:(EngineRawMessage)->Bool = { _ in return true }
    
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
    
    public var automaticDownloadFunc:(EngineRawMessage)->Bool
    
    public var fillContent: Bool? = nil
    public var bubbleCorners: () -> LoomImageOptions? = { nil }

    public init(presentation: ChatMediaPresentation, media: EngineRawMedia, automaticDownload: Bool = true, autoplayMedia: AutoplayMediaPreferences = .defaultSettings, isRevealed: Bool? = nil, colors: [LottieColor] = []) {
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
            
            return ChatMediaVoiceLayoutParameters(showPlayer:showPlayer, waveform:waveform, duration: duration, isWebpage: isWebpage || isLogInteraction, resource: media.resource, presentation: presentation, media: media, automaticDownload: automaticDownload)
        } else if media.isMusic && !isFile {
            let (title, performer) = media.musicText
            let name = [title, performer].filter { !$0.isEmpty }.joined(separator: " - ")
            let nameText = LoomCoreTextBackend.Label(name.isEmpty ? L.audio.untitledSong : name, font: .medium(.title), color: presentation.text.cgColor)
            let durationText = LoomCoreTextBackend.Label(String.durationTransformed(elapsed: media.duration ?? 0), font: .normal(.title), color: presentation.grayText.cgColor)
            let fileSize = LoomCoreTextBackend.Label((media.size ?? 0).prettyNumber, font: .normal(.title), color: presentation.grayText.cgColor)
            return ChatMediaMusicLayoutParameters(name: nameText, duration: durationText, fileSize: fileSize, isWebpage: isWebpage,
                                                  title: title, performer: performer, showPlayer: showPlayer, presentation: presentation,
                                                  media: media, automaticDownload: automaticDownload)
        } else {
            return ChatFileLayoutParameters(fileName: media.shownFileName, hasThumb: !media.previewRepresentations.isEmpty, presentation: presentation, media: media, automaticDownload: automaticDownload, isIncoming: isIncoming, autoplayMedia: autoplayMedia, isChatRelated: isChatRelated, isCopyProtected: isCopyProtected, isRevealed: isRevealed)
        }
    }
    
    @discardableResult open func makeLabelsForWidth(_ width: CGFloat) -> CGFloat {
        return 0
    }
    
}

open class ChatMediaGalleryParameters : ChatMediaLayoutParameters {
    public init(showMedia:@escaping(EngineRawMessage)->Void = { _ in }, showMessage:@escaping(EngineRawMessage)->Void = { _ in }, presentation: ChatMediaPresentation = .Empty, media: EngineRawMedia, automaticDownload: Bool, autoplayMedia: AutoplayMediaPreferences = AutoplayMediaPreferences.defaultSettings, isRevealed: Bool? = nil) {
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

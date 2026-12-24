import Foundation
import Colors
import ChatInputText
import TelegramCore
import InAppSettings
import Postbox
import TelegramMedia; import OnDeviceSpeech
import TelegramContext
import TelegramTheme
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import InlineStickerLayer
import InputTextView
import LoomCore; import LoomUI

private func safeDuration(_ value: Double?) -> Int? {
    guard let value, value.isFinite else { return nil }
    return Int(min(max(value, 0), 86400))
}


public func canTranscribeMessage(_ message: Message, context: any AccountContextProtocol) -> Bool {
    guard message.id.namespace == Namespaces.Message.Cloud,
          message.id.peerId.namespace != Namespaces.Peer.SecretChat,
          message.autoclearTimeout == nil,
          let file = message.media.first as? TelegramMediaFile else { return false }
    if context.isPremium || (file.isVoice && message.audioTranscription != nil) {
        return true
    }
    let hasTrial = context.appConfiguration.getGeneralValue("transcribe_audio_trial_weekly_number", orElse: 0) > 0
    let maxTrialDuration = context.appConfiguration.getGeneralValue("transcribe_audio_trial_duration_max", orElse: 0)
    return hasTrial && maxTrialDuration > safeDuration(file.duration)
}

public class ChatMediaVoiceLayoutParameters : ChatMediaLayoutParameters {
    
    public enum TranscribeState {
        case possible
        case locked
        case state(TranscribeAudioState)
    }
    
    public struct Transcript {
        public let range: NSRange
        private let text: ChatTextSpans.Paragraph
        private let interactions: TextViewInteractions
        private let mayItems: Bool
        private let selectText: PlatformColor
        private let strokeLinks: Bool

        public init(_ source: String, color: PlatformColor, font: LoomFont, interactions: TextViewInteractions, mayItems: Bool, selectText: PlatformColor, strokeLinks: Bool) {
            let string = source as NSString
            let skipped = source.utf16.first == 0x0A ? 1 : 0
            let range = NSRange(location: skipped, length: string.length - skipped)
            self.init(ChatTextSpans(string.substring(with: range), color: color, font: font), range: range, interactions: interactions, mayItems: mayItems,
                      selectText: selectText, strokeLinks: strokeLinks)
        }

        public init(_ text: ChatTextSpans, range: NSRange? = nil, interactions: TextViewInteractions, mayItems: Bool, selectText: PlatformColor, strokeLinks: Bool) {
            self.range = range ?? NSRange(location: 0, length: text.length)
            self.text = text.paragraph
            self.interactions = interactions
            self.mayItems = mayItems
            self.selectText = selectText
            self.strokeLinks = strokeLinks
        }

        func label(width: CGFloat, lineLimit: Int, replacing previous: TelegramTextLayout?) -> TelegramTextLayout {
            text.layout(width: width, lineLimit: lineLimit).selectable(interactions: interactions, mayItems: mayItems, alwaysStaticItems: true, strokeLinks: strokeLinks, selectText: selectText, replacing: previous)
        }
    }

    public final class TranscribeData {
        public let state: TranscribeState
        private let transcript: Transcript?
        public private(set) var text: TelegramTextLayout?
        private var textWidth: CGFloat?
        public let isPending, isTranslateLoading: Bool
        public let fontColor, backgroundColor: PlatformColor
        private let preview: Bool
        public let timedWords: [LocalVoiceTranscript.TimedWord]
        public init(state: TranscribeState, transcript: Transcript?, isPending: Bool, isTranslateLoading: Bool = false, fontColor: PlatformColor,
                    backgroundColor: PlatformColor, timedWords: [LocalVoiceTranscript.TimedWord] = [], preview: Bool = false) {
            self.preview = preview
            self.state = state
            self.transcript = transcript
            self.isPending = isPending
            self.isTranslateLoading = isTranslateLoading
            self.fontColor = fontColor
            self.backgroundColor = backgroundColor
            self.timedWords = timedWords
        }
        public let dotsSize: NSSize = NSMakeSize(18, 18)

        public func makeSize(_ width: CGFloat) -> NSSize? {
            switch state {
            case .possible, .locked, .state(.loading), .state(.collapsed):
                self.size = nil
            case .state(.revealed):
                if let transcript {
                    let text = label(transcript, width: width)
                    let dotsOverflow = isPending && text.lineCount > 0 && text.lastLineMaxX + dotsSize.width > width
                    let height = text.isTruncated && text.lineCount == 3 ? floor(text.lines[2].frame.minY - text.lines[0].frame.minY) + 38 : text.layoutSize.height
                    self.size = NSMakeSize(width, height + (dotsOverflow ? 10 : 0))
                } else {
                    self.size = dotsSize
                }
            }
            return self.size
        }

        public private(set) var size: NSSize?

        private func label(_ transcript: Transcript, width: CGFloat) -> TelegramTextLayout {
            if let text, textWidth == width { return text }
            let label = transcript.label(width: width, lineLimit: preview && !isPending ? 3 : 0, replacing: text)
            text = label
            textWidth = width
            return label
        }

        public func spokenRange(at time: TimeInterval) -> NSRange? {
            guard let transcript, let word = timedWords.last(where: { $0.start <= time && time < $0.end }),
                  let overlap = word.range.intersection(transcript.range), overlap.length > 0 else { return nil }
            return NSRange(location: overlap.location - transcript.range.location, length: overlap.length)
        }
    }
    
    public let showPlayer:(APController) -> Void
    public let waveform:AudioWaveform?
    private var restingDuration: ChatResizableLabel
    public let isWebpage:Bool
    public let resource: TelegramMediaResource
    public var waveformWidth:CGFloat = 120
    
    public var transcribe:()->Void = {}
    
    public var transcribeData: TranscribeData?
    
    public init(showPlayer:@escaping(APController) -> Void, waveform:AudioWaveform?, duration: Double, isMarked _:Bool, isWebpage: Bool, resource: TelegramMediaResource, presentation: ChatMediaPresentation, media: Media, automaticDownload: Bool) {
        self.showPlayer = showPlayer
        self.waveform = waveform
        self.isWebpage = isWebpage
        self.resource = resource
        restingDuration = .init(Self.durationText(String.durationTransformed(elapsed: duration), presentation: presentation), lineLimit: 1)
        super.init(presentation: presentation, media: media, automaticDownload: automaticDownload, autoplayMedia: AutoplayMediaPreferences.defaultSettings, isRevealed: nil)
    }
    
    public func durationLabel(width: CGFloat) -> TelegramTextLayout {
        restingDuration.measure(width: width)
        return restingDuration.label
    }

    public func elapsedLabel(_ elapsed: TimeInterval, width: CGFloat) -> TelegramTextLayout {
        TelegramTextLayout(Self.durationText(String.durationTransformed(elapsed: Int(round(elapsed))), presentation: presentation), width: width, lineLimit: 1)
    }

    private static func durationText(_ text: String, presentation: ChatMediaPresentation) -> LoomCoreTextBackend.Label {
        LoomCoreTextBackend.Label(text, font: .normal(.text), color: presentation.grayText.cgColor)
    }
}
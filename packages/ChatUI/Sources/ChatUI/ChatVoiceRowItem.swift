import Cocoa

import TGUIKit
import TelegramCore
import InAppSettings
import SwiftSignalKit
import Postbox
import TelegramMedia
import ChatHistoryModel
import InputTextView
import Localization
import TelegramContext
import TelegramMediaUtils
import TelegramTheme


public class ChatVoiceRowItem: ChatMediaItem {
    
    fileprivate var isTranslateLoading: Bool

    
    public override init(_ initialSize:NSSize, _ chatInteraction:ChatInteraction, _ context: any AccountContextProtocol, _ object: ChatHistoryEntry, theme: TelegramPresentationTheme) {
        self.isTranslateLoading = !object.additionalData.usesLocalVoiceTranscription && object.additionalData.transcribeTranslateLoading

        super.init(initialSize, chatInteraction, context, object, theme: theme)
        
        let isIncoming = object.message!.isIncoming(context.account, object.renderType == .bubble)
        
        let file = media as! TelegramMediaFile

        var waveform:AudioWaveform? = nil
        var duration:Double = 0
        for attr in file.attributes {
            switch attr {
            case let .Audio(_, _duration, _, _, _data):
                if let data = _data {
                    waveform = AudioWaveform(bitstream: data, bitsPerSample: 5)
                }
                duration = Double(_duration)
            default:
                break
            }
        }
        if waveform == nil, file.isInstantVideo {
            let waveformBase64 = "DAAOAAkACQAGAAwADwAMABAADQAPABsAGAALAA0AGAAfABoAHgATABgAGQAYABQADAAVABEAHwANAA0ACQAWABkACQAOAAwACQAfAAAAGQAVAAAAEwATAAAACAAfAAAAHAAAABwAHwAAABcAGQAAABQADgAAABQAHwAAAB8AHwAAAAwADwAAAB8AEwAAABoAFwAAAB8AFAAAAAAAHwAAAAAAHgAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAHwAAAAAAAAA="
            waveform = AudioWaveform(bitstream: Data(base64Encoded: waveformBase64)!, bitsPerSample: 5)
        }
        let parameters = ChatMediaVoiceLayoutParameters(showPlayer:chatInteraction.inlineAudioPlayer, waveform: waveform, duration:duration, isMarked: true, isWebpage: chatInteraction.isLogInteraction, resource: file.resource, presentation: .make(for: object.message!, account: context.account, renderType: object.renderType, theme: theme), media: media, automaticDownload: downloadSettings.isDownloable(object.message!))

        
        self.parameters = parameters
        
        
        let usesLocalTranscription = object.additionalData.usesLocalVoiceTranscription
        if let message = object.message, usesLocalTranscription || canTranscribeMessage(message, context: context) {
            let bgColor: NSColor
            if renderType == .list || isIncoming {
                bgColor = theme.colors.accent.withAlphaComponent(0.1)
            } else {
                bgColor = theme.chat.grayText(false, true).withAlphaComponent(0.1)
            }

            let state: TranscribeAudioState?
            var localTranscript: LocalVoiceTranscript?
            var pending = false
            if usesLocalTranscription {
                switch object.additionalData.localVoiceTranscription {
                case .loading:
                    state = .loading
                    pending = true
                case let .running(transcript):
                    state = .revealed(true)
                    localTranscript = transcript
                    pending = true
                case let .revealed(transcript):
                    state = .revealed(true)
                    localTranscript = transcript
                case .collapsed:
                    state = .collapsed(true)
                case .failed:
                    state = .revealed(false)
                case nil:
                    state = LocalVoiceTranscript.hasStored(in: message, resourceId: file.resource.id.stringRepresentation) ? .collapsed(true) : nil
                }
            } else {
                pending = message.audioTranscription?.isPending == true
                state = object.additionalData.transribeState ?? (message.audioTranscription != nil ? .collapsed(true) : nil)
            }

            var textColor = theme.chat.textColor(isIncoming, object.renderType == .bubble)
            var transcribed: String?
            if let state {
                switch state {
                case let .revealed(success):
                    if !success {
                        transcribed = strings().chatVoiceTransribeError
                        textColor = parameters.presentation.grayText
                    } else if usesLocalTranscription {
                        transcribed = localTranscript?.text
                    } else if let translated = object.additionalData.transcribeTranslate, !translated.isEmpty {
                        transcribed = translated
                    } else if let result = message.audioTranscription, !result.text.isEmpty {
                        transcribed = result.text
                    }
                case .loading:
                    pending = true
                case .collapsed:
                    break
                }
            }

            let textLayout = transcribed.map { text in
                let caption: NSAttributedString = .initialize(string: text, color: textColor, font: .normal(theme.fontSize))
                return FoldingTextLayout.make(caption, context: context, revealed: Set(), takeLayout: { attr in
                    let layout = TextViewLayout(attr, alignment: .left, selectText: theme.chat.selectText(isIncoming, object.renderType == .bubble), strokeLinks: theme.chat.strokeLinks(isIncoming, object.renderType == .bubble), alwaysStaticItems: true, disableTooltips: false, mayItems: !message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData))
                    restrictCopying(layout.interactions, message: message, layout: layout, chatInteraction: chatInteraction)
                    return layout
                })
            }

            let controlState: ChatMediaVoiceLayoutParameters.TranscribeState
            if let state {
                controlState = .state(state)
            } else if !usesLocalTranscription, let cooldown = context.audioTranscriptionTrial.cooldownUntilTime, cooldown > Int32(Date().timeIntervalSince1970) {
                controlState = .locked
            } else {
                controlState = .possible
            }
            parameters.transcribeData = .init(state: controlState, text: textLayout, isPending: pending, isTranslateLoading: isTranslateLoading, fontColor: textColor, backgroundColor: bgColor, timedWords: localTranscript?.words ?? [])
            parameters.transcribe = { [weak self] in
                self?.chatInteraction.transcribeAudio(message)
            }
        }
    }
    
    public override func contentNode() -> ChatMediaContentView.Type {
        return ChatVoiceContentView.self
    }
    
    public override var isBubbleFullFilled: Bool {
        return false
    }
    
    public override func canMultiselectTextIn(_ location: NSPoint) -> Bool {
        if let view = view as? ChatMediaView, let content = view.contentNode as? ChatVoiceContentView, content.transcriptionContains(windowPoint: location) {
            return true
        }
        return super.canMultiselectTextIn(location)
    }
    
    public override var isForceRightLine: Bool {
        if let parameters = parameters as? ChatMediaVoiceLayoutParameters {
            if parameters.durationLayout.layoutSize.width + 50 + rightSize.width + insetBetweenContentAndDate > contentSize.width {
                return true
            }
        }
        return super.isForceRightLine
    }
    
    public override var blockWidth: CGFloat {
        if isBubbled {
            return min(super.blockWidth, 200)
        } else {
            return super.blockWidth
        }
    }

    public override func makeContentSize(_ width: CGFloat) -> NSSize {
        if let parameters = parameters as? ChatMediaVoiceLayoutParameters {
            parameters.durationLayout.measure(width: width - 50)
            
            let canTranscribe = parameters.transcribeData != nil

            
            let maxVoiceWidth:CGFloat = min(min(250, blockWidth), width - 50 - (canTranscribe ? 35 : 0))

            parameters.waveformWidth = maxVoiceWidth
            
            let width = parameters.waveformWidth + 50 + (canTranscribe ? 35 : 0)
            
            var addition: CGFloat = 0
            if let height = parameters.transcribeData?.makeSize(width)?.height {
                
                addition += height + 5
                if captionLayouts.isEmpty, renderType == .bubble, reactionsLayout == nil {
                    addition += rightSize.height
                }
            }
            
            if isTranslateLoading {
                parameters.transcribeData?.text?.makeImageBlock(backgroundColor: .blackTransparent)
            }

            return NSMakeSize(parameters.waveformWidth + 50 + (canTranscribe ? 35 : 0), 40 + addition)
        }
        return NSZeroSize
    }
    
    public override var instantlyResize: Bool {
        return true
    }
}

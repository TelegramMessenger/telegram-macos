import FeatureNavigation
import ChatPermissions
import PlatformServices
import TelegramCore
import SwiftSignalKit
import InAppSettings
import MediaRecorder
import ChatModeTypes
import TelegramCallsCore
import TelegramContext
import TelegramUtils
import AppAnalytics
import InputDataUI

extension ChatController {
    func installRecordingActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let customChatContents = chatInteraction.mode.customChatContents
        chatInteraction.onRecordingStart = { [weak self] hold, dictationRequested, via in
            guard let chatInteraction = self?.chatInteraction else {return}
            let analyticsContext = chatInteraction.captureAnalyticsContext()
            let prefersDictation = customChatContents?.prefersDictation == true && ChatVoiceTranscription.isLiveDictationEnabled && chatInteraction.voiceTranscription != nil && chatInteraction.richTextDraft == nil
            let dictate = dictationRequested || prefersDictation
            let recordingMode: RecordingStateSettings = dictate ? .voice : chatInteraction.recordingMode
            if LoomModals.hasDialog(in: context.window) || LoomPopovers.has(in: context.window) {
                return
            }
            let journey: AnalyticsRecordingJourney?
            if customChatContents == nil, chatInteraction.presentation.recordingState == nil, chatInteraction.presentation.state == .normal {
                journey = AnalyticsRecordingJourney(context: analyticsContext, kind: recordingMode == .voice ? .voice : .video, surface: .chat, initialMode: hold ? .locked : .hold, via: via, source: self?.analyticsScreen)
            } else {
                journey = nil
            }
            if !dictate, let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked {
                if let last = slowMode.sendingIds.last {
                    chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty)
                }
                if let anchor = self?.genericView.inputView.currentActionRegion {
                    journey?.fail(.slowMode)
                    showSlowModeTimeoutTooltip(slowMode, at: anchor)
                    return
                }
            }
            
            if !dictate, let cachedData = chatInteraction.presentation.cachedData as? CachedUserData, let peer = chatInteraction.presentation.mainPeer {
                if !cachedData.voiceMessagesAvailable {
                    journey?.fail(.chatPermission)
                    if let text = ChatSendPresentation.output("recordingPrivacy", fields: ["peer": .string(peer.compactDisplayTitle)])?.asString {
                        self?.genericView.inputView.showActionTooltip(text)
                    }
                    return
                }
            }
            
            if chatInteraction.presentation.recordingState != nil || chatInteraction.presentation.state != .normal {
                Platform.current.sounds.beep()
                return
            }
            if let peer = chatInteraction.presentation.peer {
                let flags: TelegramChatBannedRightsFlags
                switch recordingMode {
                case .video:
                    flags = .banSendInstantVideos
                case .voice:
                    flags = dictate ? .banSendText : .banSendVoice
                }
                if let permissionText = permissionText(from: peer, for: flags, cachedData: chatInteraction.presentation.cachedData) {
                    journey?.fail(.chatPermission)
                    LoomAppUI.toast(permissionText, for: context.window)
                    return
                }
                
                let recordingLocation = chatInteraction.chatLocation
                let invoke:()->Void = { [weak self, weak chatInteraction] in
                    guard let self, let chatInteraction else {
                        return
                    }
                    guard chatInteraction.chatLocation == recordingLocation,
                          chatInteraction.presentation.recordingState == nil,
                          chatInteraction.presentation.state == .normal,
                          hold || Platform.current.input.pressedMouseButtons & 1 != 0 else {
                        journey?.discard()
                        return
                    }
                    switch recordingMode {
                    case .voice:
                        let state = ChatRecordingAudioState(context: chatInteraction.interactionContext, liveUpload: !dictate && chatInteraction.peerId.namespace != Namespaces.Peer.SecretChat, autohold: hold)
                        state.inheritAnalyticsContext(analyticsContext)
                        state.analyticsRecordingJourney = journey
                        state.startsDictation = dictate
                        state.start()
                        chatInteraction.update { $0.withRecordingState(state) }
                    case .video:
                        let state = ChatRecordingVideoState(context: chatInteraction.interactionContext, liveUpload: chatInteraction.peerId.namespace != Namespaces.Peer.SecretChat, autohold: hold)
                        state.inheritAnalyticsContext(analyticsContext)
                        state.analyticsRecordingJourney = journey
                        guard let recorder = VideoRecorderModal.present(context, state, { [weak chatInteraction] medias in
                            chatInteraction?.sendMediaObserved(medias, journey: nil, analyticsContext: analyticsContext)
                        }, { [weak chatInteraction] medias, request in
                            guard let chatInteraction else {
                                request?.end()
                                return
                            }
                            chatInteraction.sendRecordingMediaObserved(medias, analyticsContext: analyticsContext, request: request)
                        }, { [weak chatInteraction] in
                            chatInteraction?.update { $0.withoutRecordingState() }
                        }) else { return }
                        self.videoRecorderModal = recorder

                        chatInteraction.update({$0.withRecordingState(state)})
                    }
                }
                
                let checkStars:()->Void = { [weak chatInteraction] in
                    guard let chatInteraction else {
                        return
                    }
                    if dictate {
                        invoke()
                        return
                    }
                    
                    ChatSendPresentation.confirmSingleMessagePayment(chatInteraction, analyticsContext: analyticsContext, saveAfterSending: true, opened: {
                        journey?.step(.openConfirmation)
                    }, cancel: {
                        journey?.step(.cancelConfirmation)
                        journey?.cancel()
                    }, purchase: { price in
                        journey?.discard()
                        context.showStars(.buy(amount: price), analyticsContext: analyticsContext)
                    }, send: invoke)
                }
                
                if chatInteraction.presentation.effectiveInput.inputText.isEmpty || dictate {
                    let request: Signal<Bool, NoError>
                    switch recordingMode {
                    case .voice:
                        request = requestMediaPermission(.audio)
                    case .video:
                        request = combineLatest(requestMediaPermission(.video), requestMediaPermission(.audio)) |> map { $0 && $1 }
                    }
                    let permission: Signal<Bool, NoError> = analyticsContext.preservingPresentation(request |> deliverOnMainQueue)
                    _ = permission.start(next: { access in
                        journey?.permissionResolved(granted: access)
                        if access {
                            checkStars()
                        } else {
                            journey?.fail(.permission)
                            let analyticsPresentation = analyticsContext.beginPresentation()
                            guard let spec = ChatSendPresentation.output("recordingPermission", fields: ["needsCamera": .bool(recordingMode == .video)]),
                                  case .record = spec else {
                                analyticsPresentation.end()
                                return
                            }
                            LoomAsk.present(for: context.window, spec: spec, appName: appName, images: nil) { answer in
                                defer { analyticsPresentation.end() }
                                if case let .record(result) = answer, result["button"] == .string("third") {
                                    Platform.current.workspace.openSettings(Platform.current.capturePermissions.settingsPage(refused: recordingMode == .video ? [.video, .audio] : [.audio]))
                                }
                            }
                        }
                    })
                }
            }
        }
    }
}

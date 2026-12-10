import FeatureNavigation
import ChatPermissions
import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import InAppSettings
import AlertsUI
import MediaRecorder
import MessageTextUtils
import SystemPermissions
import TelegramContext
import TelegramUtils
import AppAnalytics

extension ChatController {
    func installRecordingActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let customChatContents = chatInteraction.mode.customChatContents
        chatInteraction.startRecording = { [weak self] hold, view in
            self?.chatInteraction.startRecordingWithAnalytics?(hold, view, nil)
        }

        chatInteraction.startDictation = { [weak self] in
            self?.pendingDictation = true
            self?.chatInteraction.startRecordingWithAnalytics?(true, nil, nil)
        }

        chatInteraction.startRecordingWithAnalytics = { [weak self] hold, view, via in
            guard let chatInteraction = self?.chatInteraction else {return}
            let analyticsContext = chatInteraction.captureAnalyticsContext()
            let prefersDictation = customChatContents?.prefersDictation == true && ChatVoiceTranscription.isLiveDictationSupported && chatInteraction.voiceTranscription != nil && chatInteraction.richTextDraft == nil
            let dictate = (self?.pendingDictation ?? false) || prefersDictation
            self?.pendingDictation = false
            let recordingMode: RecordingStateSettings = dictate ? .voice : chatInteraction.recordingMode
            if hasModals(context.window) || hasPopover(context.window) {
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
                if let view = self?.genericView.inputView.currentActionView {
                    journey?.fail(.slowMode)
                    showSlowModeTimeoutTooltip(slowMode, for: view)
                    return
                }
            }
            
            if !dictate, let cachedData = chatInteraction.presentation.cachedData as? CachedUserData, let peer = chatInteraction.presentation.mainPeer {
                if !cachedData.voiceMessagesAvailable {
                    journey?.fail(.chatPermission)
                    if let view = self?.genericView.inputView.currentActionView {
                        tooltip(for: view, text: L.chat.sendVoicePrivacyError(peer.compactDisplayTitle))
                    }
                    return
                }
            }
            
            if chatInteraction.presentation.recordingState != nil || chatInteraction.presentation.state != .normal {
                NSSound.beep()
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
                    showModalText(for: context.window, text: permissionText)
                    return
                }
                
                let recordingLocation = chatInteraction.chatLocation
                let requiresHeldButton = !hold && view != nil
                let invoke:()->Void = { [weak self, weak chatInteraction] in
                    guard let self, let chatInteraction else {
                        return
                    }
                    guard chatInteraction.chatLocation == recordingLocation,
                          chatInteraction.presentation.recordingState == nil,
                          chatInteraction.presentation.state == .normal,
                          !requiresHeldButton || NSEvent.pressedMouseButtons & 1 != 0 else {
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
                        guard let recorder = VideoRecorderPresentationHooks.shared.makeModal(context, state, { [weak chatInteraction] medias in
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
                        showModal(with: recorder, for: context.window)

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
                    
                    let presentation = chatInteraction.presentation
                    let messagesCount = 1
                    
                    if let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer, let starsState = presentation.starsState {
                        let starsPrice = Int(payStars.value * Int64(messagesCount))
                        let amount = L.star.listItemCount(starsPrice)
                        
                        if !presentation.alwaysPaidMessage {
                            
                            let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
                            let analyticsPresentation = analyticsContext.beginPresentation()
                            journey?.step(.openConfirmation)
                            
                            verifyAlert(for: chatInteraction.interactionContext.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, L.star.listItemCount(Int(payStars.value)), amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, optionIsSelected: false, successHandler: { [weak chatInteraction] result in
                                guard let chatInteraction = chatInteraction else { return }
                                guard chatPaidMessagePriceIsCurrent(chatInteraction, payStars) else { return }
                                if starsState.balance.value >= starsPrice {
                                    chatInteraction.update({ current in
                                        return current
                                            .withUpdatedAlwaysPaidMessage(result == .thrid)
                                    })
                                    invoke()
                                    if result == .thrid {
                                        FastSettings.toggleCofirmPaid(peer.id, price: Int(payStars.value))
                                    }
                                } else {
                                    journey?.discard()
                                    AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, Int64(starsPrice), analyticsContext))
                                }
                            }, cancelHandler: {
                                journey?.step(.cancelConfirmation)
                                journey?.cancel()
                            }, onDeinit: {
                                analyticsPresentation.end()
                            })
                            
                        } else {
                            if starsState.balance.value >= starsPrice {
                                invoke()
                            } else {
                                journey?.discard()
                                AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, Int64(starsPrice), analyticsContext))
                            }
                        }
                    } else {
                        invoke()
                    }

                }
                
                /*
                 

                 */
                
                if chatInteraction.presentation.effectiveInput.inputText.isEmpty || dictate {
                    switch recordingMode {
                    case .voice:
                        let permission: Signal<Bool, NoError> = analyticsContext.preservingPresentation(requestMediaPermission(.audio) |> deliverOnMainQueue)
                       _ = permission.start(next: { access in
                            journey?.permissionResolved(granted: access)
                            if access {
                                checkStars()
                            } else {
                                journey?.fail(.permission)
                                let analyticsPresentation = analyticsContext.beginPresentation()
                                verifyAlert_button(for: context.window, information: L.requestAcces.errorHaveNotAccessVoiceMessages, ok: L.modal.ok, cancel: "", option: L.requestAcces.errorConirmSettings, successHandler: { result in
                                   switch result {
                                   case .thrid:
                                       openSystemSettings(.none)
                                   default:
                                       break
                                   }
                               }, onDeinit: {
                                   analyticsPresentation.end()
                               })
                            }
                        })
                    case .video:
                        let permission: Signal<Bool, NoError> = analyticsContext.preservingPresentation(combineLatest(requestMediaPermission(.video), requestMediaPermission(.audio)) |> map { $0 && $1 } |> deliverOnMainQueue)
                        _ = permission.start(next: { access in
                            journey?.permissionResolved(granted: access)
                            if access {
                                checkStars()
                            } else {
                                journey?.fail(.permission)
                                let analyticsPresentation = analyticsContext.beginPresentation()
                                verifyAlert_button(for: context.window, information: L.requestAcces.errorHaveNotAccessVideoMessages, ok: L.modal.ok, cancel: "", option: L.requestAcces.errorConirmSettings, successHandler: { result in
                                    switch result {
                                    case .thrid:
                                        openSystemSettings(.none)
                                    default:
                                        break
                                    }
                                }, onDeinit: {
                                    analyticsPresentation.end()
                                })
                            }
                           
                        })
                    }
                }
            }
        }
    }
}

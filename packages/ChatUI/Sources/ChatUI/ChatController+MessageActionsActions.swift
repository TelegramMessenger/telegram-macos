import Foundation
import TelegramTheme
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import InputDataUI
import TelegramContext
import TelegramUtils

extension ChatController {
    private func show(botAnswer text: String, isAlert: Bool = false) {
        if text.isEmpty {
            chatInteraction.removeToaster()
        } else if isAlert {
            LoomAppUI.info(text, for: context.window)
        } else {
            chatInteraction.showToaster(text.fixed)
        }
    }

    func installMessageActionsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.requestMessageActionCallback = { [weak self] messageId, isGame, data in
            if let strongSelf = self {
                switch strongSelf.mode {
                case .history, .thread, .customChatContents:
                    if let contents = strongSelf.mode.customChatContents, contents.keyboardCallback(messageId: messageId, data: data?.data) {
                        return
                    }
                    let applyResult:(MessageActionCallbackResult) -> Void = { [weak strongSelf] result in
                        if let strongSelf = strongSelf {
                            switch result {
                            case .none:
                                strongSelf.show(botAnswer: "")
                            case let .toast(text):
                                strongSelf.show(botAnswer: text)
                            case let .alert(text):
                                strongSelf.show(botAnswer: text, isAlert: true)
                            case let .url(url):
                                if isGame {
                                    ChatNavigationHooks.shared.openBrowserTab(context, .game(url: url, peerId: strongSelf.chatInteraction.peerId, messageId: messageId), nil)
                                } else {
                                    LinkHooks.shared.openExternalLink(url, !(strongSelf.chatInteraction.peer?.isVerified ?? false))
                                }
                            }
                        }
                    }
                    strongSelf.show(botAnswer: L.chat.inlineRequestLoading)
                    strongSelf.run(.buttonCallback, (context.engine.messages.requestMessageActionCallback(messageId: messageId, isGame:isGame, password: nil, data: data?.data) |> deliverOnMainQueue).start(next: applyResult, error: { [weak strongSelf] error in
                        
                        strongSelf?.show(botAnswer: "")
                        if let data = data, data.requiresPassword {
                            var errorText: String? = nil
                            var install2Fa = false
                            switch error {
                            case .invalidPassword:
                                let check: (String) -> Signal<Never, String> = { pwd in
                                    context.engine.messages.requestMessageActionCallback(messageId: messageId, isGame: isGame, password: pwd, data: data.data)
                                        |> deliverOnMainQueue |> beforeNext(applyResult) |> ignoreValues
                                        |> mapError { error in
                                            if case .invalidPassword = error { return "wrong" }
                                            if case .limitExceeded = error { return "limitExceeded" }
                                            return ""
                                        }
                                }
                                LoomScreens.present("input.password", context: context, state: ["promptTitle": .record(["text": .string(L.bot.transferOwnershipPasswordTitle)]), "description": .string(L.bot.transferOwnershipPasswordDesc)], native: ["check": check])
                            case .authSessionTooFresh, .twoStepAuthTooFresh:
                                errorText = L.bot.transferOwnerErrorText
                            case .twoStepAuthMissing:
                                errorText = L.bot.transferOwnerErrorText
                                install2Fa = true
                            default:
                                break
                            }
                            if let errorText = errorText {
                                LoomAppUI.ask(errorText, title: L.bot.transferOwnerErrorTitle, ok: L.modal.ok, cancel: L.modal.cancel, third: install2Fa ? L.bot.transferOwnerErrorEnable2FA : nil, for: context.window) { answer in
                                    if answer.third {
                                        let reset: () -> Void = { context.bindings.rootNavigation().removeUntil { ChatController.binding($0) != nil } }
                                        LoomScreens.open("settings.twostep", context: context, native: ["resetRoot": reset], presentation: .push)
                                    }
                                }
                            }
                        }
                        
                    }))
                case .scheduled, .pinned, .customLink, .preview:
                    break
                }
                
            }
        }

        chatInteraction.revealMedia = { [weak self] message in
            let reveal: () -> Void = {
                self?.mutateState { current in
                    current.mediaRevealed.insert(message.id)
                }
            }
            
            if message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) {
                
                if !context.contentConfig.sensitiveContentEnabled, context.contentConfig.canAdjustSensitiveContent {
                    let need_verification = context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false)
                    
                    if need_verification {
                        LoomScreens.open(
                            "account.verifyage",
                            context: context,
                            state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))],
                            presentation: .modal
                        )
                        return
                    }
                }
                if context.contentConfig.sensitiveContentEnabled {
                    reveal()
                } else {
                    LoomAppUI.ask(L.chat.sensitiveContentConfirm, title: L.chat.sensitiveContent, ok: L.chat.sensitiveContentConfirmOk, option: context.contentConfig.canAdjustSensitiveContent ? L.chat.sensitiveContentConfirmThird : nil, for: context.window) { answer in
                        guard answer.ok else { return }
                        reveal()
                        if answer.checked {
                            let _ = updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: true).start()
                            let messages = self?.historyView?.originalView?.entries.compactMap { $0.message } ?? []
                            self?.mutateState { current in
                                for message in messages {
                                    current.mediaRevealed.insert(message.id)
                                }
                            }
                        }
                    }

                }
            } else {
                reveal()
            }
            
        }

        chatInteraction.transcribeAudio = { [weak self] message, tap in
            guard let strongSelf = self else { return }
            let messageId = message.id
            if tap == .fold {
                strongSelf.mutateState { state in
                    state.transribe[messageId] = nil
                    if case let .revealed(text)? = state.localVoiceTranscriptions[messageId] { state.localVoiceTranscriptions[messageId] = .preview(text) }
                }
                return
            }
            let voiceFile = LocalVoiceTranscript.voiceFile(in: message)
            if #available(macOS 10.15, *), let file = voiceFile,
               LocalVoiceTranscript.canOpenOnDevice(in: message, resourceId: file.resource.id.stringRepresentation,
                                                    preferred: strongSelf.uiState.prefersLocalVoiceTranscription, enabled: strongSelf.uiState.useLocalVoiceTranscription) {
                strongSelf.transcribeVoiceMessageLocally(message, file: file, expand: tap == .expand)
                return
            }

            guard strongSelf.mode.customChatContents?.kind.isAIAssistant != true,
                  messageId.namespace == Namespaces.Message.Cloud,
                  messageId.peerId.namespace != Namespaces.Peer.SecretChat,
                  message.autoclearTimeout == nil else { return }

            let current = strongSelf.uiState.transribe[messageId]
            let finished = message.audioTranscription.map { !$0.isPending && $0.error == nil && !$0.text.isEmpty } == true
            let resting: TranscribeAudioState = tap == .expand || voiceFile?.isInstantVideo == true ? .collapsed(true) : .revealed(true)
            if let value = current ?? (finished ? resting : nil) {
                strongSelf.mutateState { state in
                    switch value {
                    case let .revealed(success):
                        state.transribe[messageId] = .collapsed(success)
                    case let .collapsed(success):
                        state.transribe[messageId] = .revealed(success)
                    case .loading:
                        break
                    }
                }
            } else {
                
                let currentTime = Int32(Date().timeIntervalSince1970)
                if !context.isPremium, message.audioTranscription == nil {
                    if let cooldownUntilTime = context.audioTranscriptionTrial.cooldownUntilTime, cooldownUntilTime > currentTime {
                        let trialCount = context.appConfiguration.getGeneralValue("transcribe_audio_trial_weekly_number", orElse: 0)
                        let fullString = ChatControllerToasts.text(["kind": .string("transcriptionCooldown"), "trialCount": .int(Int(trialCount)), "until": .int(Int(cooldownUntilTime)), "now": .int(Int(currentTime)), "dates": LoomDateSettings.value]) ?? ""
                        LoomAppUI.toast(fullString, for: context.window, callback: { _ in
                            context.showPremium(.translations)
                        })
                        return
                    } else {
                        let remainingCount = context.audioTranscriptionTrial.remainingCount
                        if let text = ChatControllerToasts.text(["kind": .string("transcriptionLimit"), "remaining": .int(Int(remainingCount))]) {
                            LoomAppUI.toast(text, for: context.window)
                        }
                    }
                }
                
                strongSelf.mutateState { state in
                    state.transribe[messageId] = .loading
                }
                
                let signal = context.engine.messages.transcribeAudio(messageId: messageId)
                |> mapToSignal { result -> Signal<EngineAudioTranscriptionResult, NoError> in
                    guard case .success = result, let resourceId = voiceFile?.resource.id.stringRepresentation else { return .single(result) }
                    return context.engine.messages.storeLocallyDerivedData(messageId: messageId, key: LocalVoiceTranscript.derivedDataKey(resourceId: resourceId), value: nil)
                    |> map { _ -> EngineAudioTranscriptionResult in }
                    |> then(.single(result))
                }
                |> deliverOnMainQueue

                strongSelf.run(.transcription(messageId), signal.start(next: { [weak strongSelf] result in
                    guard let strongSelf = strongSelf else { return }
                    strongSelf.mutateState { state in
                        guard state.transribe[messageId] == .loading else { return }
                        switch result {
                        case .success:
                            state.transribe[messageId] = .revealed(true)
                        case .error:
                            state.transribe[messageId] = .revealed(false)
                        }
                    }
                    
                }))
            }

        }
    }
}

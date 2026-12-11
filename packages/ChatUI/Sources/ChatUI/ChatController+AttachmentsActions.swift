import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import FilePanelHooks
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramMediaUtils
import AppAnalytics

extension ChatController {
    func installAttachmentsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.attachFile = { [weak self] asMedia in
            let analyticsContext = self?.chatInteraction.captureAnalyticsContext()
            if let `self` = self, let window = self.window {
                let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .attachFile, mode: asMedia ? .media : .file, source: self.analyticsScreen)
                let selectionAction = self.chatInteraction.captureDeferredSendAction()
                if let slowMode = self.chatInteraction.presentation.slowMode, let errorText = slowMode.errorText {
                    journey?.fail(.slowMode)
                    tooltip(for: self.genericView.inputView.attachMorphSource ?? self.genericView.inputView, text: errorText)
                    if let last = slowMode.sendingIds.last {
                        self.chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty)
                    }
                } else if self.chatInteraction.peer != nil {
                    let picker: ChatAttachmentPicker = asMedia ? .media : .files
                    if self.chatInteraction.presentation.canAttach(picker) {
                        FeatureFilePanelsHooks.filePanel(allowMultiple: true, canChooseDirectories: true, for: window, analyticsContext: analyticsContext, cancelled: {
                            guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                            journey?.cancel()
                        }, completion: { [weak self] result in
                            guard let self else {
                                journey?.discard()
                                return
                            }
                            guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                            if let result = result {
                                guard !result.isEmpty else {
                                    journey?.fail(.emptySelection)
                                    return
                                }
                                
                                let previous = result.count
                                var exceedSize: Int64?
                                var rejectedForSize = false
                                let result = result.filter { path -> Bool in
                                    if let size = fileSize(path) {
                                        let exceed = AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
                                        if !exceed { rejectedForSize = true }
                                        if exceed {
                                            exceedSize = size
                                        }
                                        return exceed
                                    }
                                    return false
                                }
                                
                                let afterSizeCheck = result.count
                                if afterSizeCheck > 0 && afterSizeCheck < previous {
                                    journey?.blocked(rejectedForSize ? .sizeLimit : .fileUnavailable)
                                }
                                
                                if afterSizeCheck == 0 && previous != afterSizeCheck {
                                    journey?.fail(rejectedForSize ? .sizeLimit : .fileUnavailable)
                                    AppActions.perform(.featureShowFileLimit, context, exceedSize)
                                } else {
                                    self.chatInteraction.showPreviewSender(result.map{URL(fileURLWithPath: $0)}, asMedia, nil, analyticsContext: analyticsContext, journey: journey)
                                }
                                
                            } else {
                                journey?.discard()
                            }
                        })
                    } else {
                        journey?.fail(.permission)
                        if let text = self.chatInteraction.presentation.attachRestrictionText(picker) {
                            showModalText(for: window, text: text)
                        }
                    }
                }
            }
            
        }

        chatInteraction.attachPhotoOrVideo = { [weak self] type in
            let analyticsContext = self?.chatInteraction.captureAnalyticsContext()
            if let `self` = self, let window = self.window {
                let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .attachPhotoVideo, mode: .media, source: self.analyticsScreen)
                let selectionAction = self.chatInteraction.captureDeferredSendAction()
                if let slowMode = self.chatInteraction.presentation.slowMode, let errorText = slowMode.errorText {
                    journey?.fail(.slowMode)
                    tooltip(for: self.genericView.inputView.attachMorphSource ?? self.genericView.inputView, text: errorText)
                    if let last = slowMode.sendingIds.last {
                        self.chatInteraction.focusMessageId(nil, .init(messageId: last, string: nil), .CenterEmpty)
                    }
                } else {
                    var exts:[String]? = nil
                    var picker: ChatAttachmentPicker = .photosAndVideos
                    if let type = type {
                        switch type {
                        case .photo:
                            exts = FeatureFilePanelsHooks.photoExts
                            picker = .photos
                        case .video:
                            exts = FeatureFilePanelsHooks.videoExts
                            picker = .videos
                        }
                    }
                    guard self.chatInteraction.presentation.canAttach(picker) else {
                        journey?.fail(.permission)
                        if let text = self.chatInteraction.presentation.attachRestrictionText(picker) {
                            showModalText(for: window, text: text)
                        }
                        return
                    }
                                        
                    FeatureFilePanelsHooks.filePanel(with: exts, allowMultiple: true, canChooseDirectories: true, for: window, analyticsContext: analyticsContext, cancelled: {
                        guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                        journey?.cancel()
                    }, completion: { [weak self] result in
                        guard let self else {
                            journey?.discard()
                            return
                        }
                        guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                        if let result = result {
                            guard !result.isEmpty else {
                                journey?.fail(.emptySelection)
                                return
                            }
                            let previous = result.count
                            
                            var exceedSize: Int64?
                            var rejectedForSize = false
                            let result = result.filter { path -> Bool in
                                if let size = fileSize(path) {
                                    let exceed = AppActions.perform(.featureFileSizeLimitExceed, context, size) ?? true
                                    if !exceed { rejectedForSize = true }
                                    if exceed {
                                        exceedSize = size
                                    }
                                    return exceed
                                }
                                return false
                            }
                            
                            let afterSizeCheck = result.count
                            if afterSizeCheck > 0 && afterSizeCheck < previous {
                                journey?.blocked(rejectedForSize ? .sizeLimit : .fileUnavailable)
                            }
                            
                            if afterSizeCheck == 0 && previous != afterSizeCheck {
                                journey?.fail(rejectedForSize ? .sizeLimit : .fileUnavailable)
                                AppActions.perform(.featureShowFileLimit, context, exceedSize)
                            } else {
                                self.chatInteraction.showPreviewSender(result.map{URL(fileURLWithPath: $0)}, true, nil, analyticsContext: analyticsContext, journey: journey)
                            }
                        } else {
                            journey?.discard()
                        }
                    })
                }
            }
        }

        chatInteraction.attachPicture = { [weak self] in
            let analyticsContext = self?.chatInteraction.captureAnalyticsContext()
            guard let `self` = self else {return}
            if let window = self.window {
                let journey = self.chatInteraction.makeMediaAnalyticsJourney(context: analyticsContext, entry: .imagePicker, mode: .media, source: self.analyticsScreen)
                guard self.chatInteraction.presentation.canAttach(.photos) else {
                    journey?.fail(.permission)
                    if let text = self.chatInteraction.presentation.attachRestrictionText(.photos) {
                        showModalText(for: window, text: text)
                    }
                    return
                }
                let selectionAction = self.chatInteraction.captureDeferredSendAction()
                FeatureFilePanelsHooks.pickImage(for: window, analyticsContext: analyticsContext, completion: { [weak self] image in
                    guard let self else {
                        journey?.discard()
                        return
                    }
                    guard selectionAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                    if let image = image {
                        journey?.preparing()
                        let preparedAction = self.chatInteraction.captureDeferredSendAction()
                        let signal = putToTemp(image: image) |> deliverOnMainQueue
                        _ = (analyticsContext ?? Analytics.shared.unresolvedContext()).preservingPresentation(signal).start(next: { [weak self] path in
                            guard let self else {
                                journey?.discard()
                                return
                            }
                            guard preparedAction.takeIfCurrent(onInvalidated: { journey?.discard() }) else { return }
                            self.chatInteraction.showPreviewSender([URL(fileURLWithPath: path)], true, nil, analyticsContext: analyticsContext, journey: journey)
                        })
                    } else {
                        journey?.discard()
                    }
                })
            }
        }

        chatInteraction.attachLocation = { [weak self] morphSource in
            guard let `self` = self else {return}
            ChatNavigationHooks.shared.showLocationPicker(self.chatInteraction, context.window, morphSource)
        }

        chatInteraction.attachAudio = { [weak self] morphSource in
            guard let `self` = self else { return }
            guard self.chatInteraction.presentation.canAttach(.music) else {
                if let text = self.chatInteraction.presentation.attachRestrictionText(.music) {
                    showModalText(for: context.window, text: text)
                }
                return
            }
            guard let modal = ChatUIHooks.shared.makeSendAudioModal(context, self.chatInteraction) else { return }
            showModal(with: modal, for: context.window, morphSource: morphSource)
        }
    }
}

import ImageDecodeXPC
import Cocoa
import Postbox
import TelegramCore

import SwiftSignalKit
import HostedRows
import TGUIKit
import AlertsUI
import AvatarEditorUI
import ChatUI
import CommunityUI
import FilePanels
import InAppSettings
import InputDataUI
import LocalAnimations
import Localization
import ReportUI
import ShareUI
import SelectPeersUI
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import AppAnalytics

extension AddGroupMemberError {
    var channelError: AddChannelMemberError {
        switch self {
        case .generic:
            return .generic
        case .groupFull:
            return .generic
        case let .privacy(result):
            return .restricted(result?.forbiddenPeers.first)
        case .notMutualContact:
            return .notMutualContact
        case .tooManyChannels:
            return .tooMuchJoined
        }
    }
}

enum TopicsLimitedReason : Equatable {
    case participants(Int)
    case discussion
}



private func valuesRequiringUpdate(state: GroupInfoState, view: PeerView) -> (title: String?, description: String?) {
    if let peer = view.peers[view.peerId] as? TelegramGroup {
        var titleValue: String?
        var descriptionValue: String?
        if let editingState = state.editingState {
            if let title = editingState.editingName, title != peer.title {
                titleValue = title
            }
            if let cachedData = view.cachedData as? CachedGroupData {
                if let about = cachedData.about {
                    if about != editingState.editingDescriptionText {
                        descriptionValue = editingState.editingDescriptionText
                    }
                } else if !editingState.editingDescriptionText.isEmpty {
                    descriptionValue = editingState.editingDescriptionText
                }
            }
        }
        
        return (titleValue, descriptionValue)
    } else if let peer = view.peers[view.peerId] as? TelegramChannel {
        var titleValue: String?
        var descriptionValue: String?
        if let editingState = state.editingState {
            if let title = editingState.editingName, title != peer.title {
                titleValue = title
            }
            if let cachedData = view.cachedData as? CachedChannelData {
                if let about = cachedData.about {
                    if about != editingState.editingDescriptionText {
                        descriptionValue = editingState.editingDescriptionText
                    }
                } else if !editingState.editingDescriptionText.isEmpty {
                    descriptionValue = editingState.editingDescriptionText
                }
            }
        }
        
        return (titleValue, descriptionValue)
    } else {
        return (nil, nil)
    }
}

struct GroupInfoEditingState: Equatable {
    let editingName: String?
    let editingDescriptionText: String
    
    init(editingName:String? = nil, editingDescriptionText:String = "") {
        self.editingName = editingName
        self.editingDescriptionText = editingDescriptionText
    }
    
    func withUpdatedEditingDescriptionText(_ editingDescriptionText: String) -> GroupInfoEditingState {
        return GroupInfoEditingState(editingName: self.editingName, editingDescriptionText: editingDescriptionText)
    }
}

public func selectForumMembers<Context: AccountContextProtocol>(context: Context, peerId: PeerId) -> Disposable {
    let arguments = GroupInfoArguments(context: context, peerId: peerId, state: GroupInfoState(), isAd: false, pushViewController: { context.bindings.rootNavigation().push($0) }, pullNavigation: { context.bindings.rootNavigation() }, mediaController: { nil })
    arguments.addMember(true)
    return ActionDisposable { withExtendedLifetime(arguments) {} }
}

private struct Result {
    let success:[PeerId]
    let failed:[(PeerId, AddChannelMemberError)]
}

final class GroupInfoArguments<Context: AccountContextProtocol> : PeerInfoArguments<Context> {
    
    private let addMemberDisposable = MetaDisposable()
    private let updatePeerNameDisposable = MetaDisposable()
    private let updatePhotoDisposable = MetaDisposable()
    private let reportPeerDisposable = MetaDisposable()
    private let visibilitySetupDisposable = MetaDisposable()
        
    func updateState(refreshRows: Bool = true, _ f: (GroupInfoState) -> GroupInfoState) -> Void {
        updateInfoState(refreshRows: refreshRows) { state -> PeerInfoState in
            let result = f(state as! GroupInfoState)
            return result
        }
    }
    
    
    var loadMore: (()->Void)? = nil
    
    private var _linksManager: PeerInfoInviteLinksManagerHandle?
    var linksManager: PeerInfoInviteLinksManagerHandle {
        if let _linksManager = _linksManager {
            return _linksManager
        } else {
            let created = AppActions.perform(.peerInfoMakeInviteLinksManager, context, peerId) ?? nil
            let handle = PeerInfoInviteLinksManagerHandle(raw: created?.raw, effectiveCount: created?.effectiveCount ?? .single(0))
            _linksManager = handle
            return handle
        }
    }
    
    private var _requestManager:PeerInvitationImportersContext?
    var requestManager: PeerInvitationImportersContext {
        if let _requestManager = _requestManager {
            return _requestManager
        } else {
            let importersContext = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .requests(query: nil))
            _requestManager = importersContext
            _requestManager!.loadMore()
            return _requestManager!
        }
    }
    
    override func updateEditable(_ editable:Bool, peerView:PeerView, controller: PeerInfoController<Context>) -> Bool {
        
        let context = self.context
        let peerId = self.peerId
        let updateState:((GroupInfoState)->GroupInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        if editable {
            let ownsDraft = ownedLoomEditSession != nil
            if let peer = peerViewMainPeer(peerView) {
                 if peer.isSupergroup, let cachedData = peerView.cachedData as? CachedChannelData {
                    updateState { state -> GroupInfoState in
                        let state = ownsDraft ? state.withUpdatedSavingData(false) : state
                        return state.withUpdatedEditingState(GroupInfoEditingState(editingName: peer.displayTitle, editingDescriptionText: cachedData.about ?? ""))
                    }
                } else if let cachedData = peerView.cachedData as? CachedGroupData {
                    updateState { state -> GroupInfoState in
                        let state = ownsDraft ? state.withUpdatedSavingData(false) : state
                        return state.withUpdatedEditingState(GroupInfoEditingState(editingName: peer.displayTitle, editingDescriptionText: cachedData.about ?? ""))
                    }
                }
            }
        } else {
            
          
            
            var updateValues: (title: String?, description: String?) = (nil, nil)
            updateState { state in
                updateValues = valuesRequiringUpdate(state: state, view: peerView)
                return state
            }
            
            if let titleValue = updateValues.title, titleValue.isEmpty {
                return false
            }
            
            let hasChanges = updateValues.title != nil || updateValues.description != nil
            let saveSession = hasChanges ? ownedLoomEditSession : nil
            let submittedSession = saveSession?.id
            saveSession?.hasPendingLoomSubmission = true
            updateState { state in
                if hasChanges {
                    return state.withUpdatedSavingData(true)
                } else {
                    return state.withUpdatedEditingState(nil)
                }
            }
            
            
            let updateTitle: Signal<Void, NoError>
            if let titleValue = updateValues.title {
                updateTitle = context.engine.peers.updatePeerTitle(peerId: peerId, title: titleValue)
                     |> `catch` {_ in return .complete()}
            } else {
                updateTitle = .complete()
            }
            
            let updateDescription: Signal<Void, NoError>
            if let descriptionValue = updateValues.description {
                updateDescription = context.engine.peers.updatePeerDescription(peerId: peerId, description: descriptionValue.isEmpty ? nil : descriptionValue)
                     |> `catch` {_ in return .complete()}
            } else {
                updateDescription = .complete()
            }
            
            if let saveSession {
                controller.releaseLoomEditFocus(for: saveSession)
            }
            let done: () -> Void = { [weak self] in
                if let submittedSession {
                    self?.clearSubmittedLoomDraft(session: submittedSession)
                } else {
                    updateState { $0.withUpdatedSavingData(false).withUpdatedEditingState(nil) }
                }
            }
            let signal = combineLatest(updateTitle, updateDescription)
            let operation = saveSession?.observeCancellation(signal, cancelled: done) ?? (signal |> deliverOnMainQueue)
            updatePeerNameDisposable.set(showModalProgress(signal: operation, for: context.window).start(completed: done))
        }
        
        return true
    }
    
    override func dismissEdition() {
        updateState { state in
            return state.withUpdatedSavingData(false).withUpdatedEditingState(nil)
        }
    }
    
    func updateEditingName(_ name: String, refreshRows: Bool = true) -> Void {
        guard !isLoomEditSaving else { return }
        manageStep?(.changeTitle)
        updateState(refreshRows: refreshRows) { state in
            if let editingState = state.editingState {
                return state.withUpdatedEditingState(GroupInfoEditingState(editingName: name, editingDescriptionText: editingState.editingDescriptionText))
            } else {
                return state
            }
        }
    }
    func updateEditingDescriptionText(_ text: String, refreshRows: Bool = true) -> Void {
        guard !isLoomEditSaving else { return }
        manageStep?(.changeDescription)
        updateState(refreshRows: refreshRows) { state in
            if let editingState = state.editingState {
                return state.withUpdatedEditingState(editingState.withUpdatedEditingDescriptionText(text))
            }
            return state
        }
    }
    
    func visibilitySetup() {
        manageStep?(.changeType)
        guard let setup = AppActions.perform(.peerInfoMakeChannelVisibilityController, context, (peerId, false, linksManager.raw)) ?? nil else { return }
        let context = context
        let signal: Signal<Peer?, NoError> = setup.onComplete |> take(1) |> mapToSignal { peerId in
            if let peerId = peerId {
                return context.account.postbox.loadedPeerWithId(peerId) |> map(Optional.init)
            } else {
                return .single(nil)
            }
        } |> deliverOnMainQueue
        
        visibilitySetupDisposable.set(signal.start(next: { [weak self] peer in
            self?.changeControllers(peer)
            self?.pullNavigation()?.back()
        }))
        pushViewController(setup.controller)

    }

    func autoremoveController() {
        //pushViewController(AutoremoveMessagesController(context: context, peerId: peerId))
    }
    
    func openInviteLinks() {
        manageStep?(.openInviteLinks)
        var native: [String: Any] = ["peerId": peerId, "isChannel": false]
        if let raw = linksManager.raw {
            native["manager"] = raw
        }
        if let controller = LoomScreens.controller("invite.links", context: context, native: native) {
            pushViewController(controller)
        }
    }
    func openRequests() {
        let openInviteLinks: () -> Void = { [weak self] in
            self?.openInviteLinks()
        }
        if let controller = LoomScreens.controller("invitelinks.joinrequests", context: context, native: [
            "peerId": peerId,
            "manager": requestManager,
            "openInviteLinks": openInviteLinks,
        ]) {
            pushViewController(controller)
        }
    }
    func openReactions(allowedReactions: PeerAllowedReactions?, availableReactions: AvailableReactions?) {
        manageStep?(.openReactions)
        if let controller = AppActions.perform(.peerInfoMakeGroupReactionsSettingsController, context, (peerId, allowedReactions, availableReactions)) {
            pushViewController(controller)
        }
    }

    private func changeControllers(_ peer: Peer?) {
        guard let navigationController = self.pullNavigation() else {
            return
        }
        if let peer = peer {
            let peerId = peer.id
            var chatController: ChatController<Context>? = ChatController(context: context, chatLocation: .peer(peerId))
            
            navigationController.removeAll()
            
            chatController!.navigationController = navigationController
            chatController!.loadViewIfNeeded(navigationController.bounds)
            
            var signal = chatController!.ready.get() |> filter {$0} |> take(1) |> ignoreValues
            
            var controller: PeerInfoController<Context>? = PeerInfoController(context: context, peer: peer)
            
            
            controller!.navigationController = navigationController
            controller!.loadViewIfNeeded(navigationController.bounds)
            
            let mainSignal = controller!.ready.get() |> filter {$0} |> take(1) |> ignoreValues
            
            signal = combineLatest(queue: .mainQueue(), signal, mainSignal) |> ignoreValues
            
            _ = signal.start(completed: { [weak navigationController] in
                guard let navigationController = navigationController else { return }
                
                
                navigationController.stackInsert(navigationController.empty, at: 0)
                navigationController.stackInsert(chatController!, at: 1)
                navigationController.stackInsert(controller!, at: 2)
                navigationController.stackInsert(navigationController.controller, at: 3)
                navigationController.back()
                chatController = nil
                controller = nil
            })
        } else {
            navigationController.back()
        }
        
        
    }
    
    func report() -> Void {
        let context = self.context
        let peerId = self.peerId

        let report = reportReasonSelector(context: context) |> map { value -> (ChatController<Context>?, ReportReasonValue) in
            switch value.reason {
            case .fake:
                return (nil, value)
            default:
                return (ChatController(context: context, chatLocation: .peer(peerId), initialAction: .selectToReport(reason: value)), value)
            }
        } |> deliverOnMainQueue

        reportPeerDisposable.set(report.start(next: { [weak self] controller, value in
            if let controller = controller {
                self?.pullNavigation()?.push(controller)
            } else {
                LoomScreens.open("report.details", context: context, state: ["comment": .string(value.comment)], presentation: .modal, onResult: { result in
                    guard let comment = result.asString else { return }
                    _ = showModalProgress(signal: context.engine.peers.reportPeer(peerId: peerId, reason: value.reason, message: comment), for: context.window).start(completed: {
                        showModalText(for: context.window, text: L.peerInfo.channelReported)
                    })
                })
               
            }
        }))
    }
    
    func preHistorySetup() {
        manageStep?(.toggleHistoryVisible)
        let context = self.context
        guard let setup = PreHistorySettingsController(context: context, peerId: peerId, onComplete: { [weak self] resultPeerId in
            let signal: Signal<Peer?, NoError>
            if let resultPeerId = resultPeerId {
                signal = context.account.postbox.loadedPeerWithId(resultPeerId) |> map(Optional.init)
            } else {
                signal = .single(nil)
            }
            _ = (signal |> deliverOnMainQueue).start(next: { [weak self] peer in
                self?.changeControllers(peer)
            })
        }) else {
            return
        }
        pushViewController(setup)
    }
    func toggleForum(_ enabled: Bool, _ convert: Bool, _ limit: TopicsLimitedReason?) {
        
        
        let context = self.context
        if let limit = limit {
            let text: String
            switch limit {
            case let .participants(minimum):
                text = L.peerInfo.topicsLimitedParticipantCountText(minimum)
            case .discussion:
                text = L.peerInfo.topicsLimitedDiscussionGroups
            }
            showModalText(for: context.window, text: text)
        } else {
            manageStep?(.toggleForum)
            if convert {
                let upgrade = upgradeToSupergroup()
                
                _ = showModalProgress(signal: context.engine.peers.convertGroupToSupergroup(peerId: peerId), for: context.window).start(next: { [weak self] peerId in
                    upgrade(peerId, {
                        if let self, let controller = LoomScreens.controller("forum.settings", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) {
                            self.pushViewController(controller)
                        }
                    })
                }, error: { error in
                    switch error {
                    case .tooManyChannels:
                        AppActions.perform(.featureShowInactiveChannels, context, (.upgrade, nil))
                    case .generic:
                        alert(for: context.window, info: L.unscoped.unknownError)
                    }
                })
                
            } else if let controller = LoomScreens.controller("forum.settings", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) {
                pushViewController(controller)
            }
        }
    }
    
    func blacklist() {
        manageStep?(.openPermissions)
        if let controller = LoomScreens.controller("peer.permissions", context: context, native: ["peerId": peerId]) { pushViewController(controller) }
    }
    func admins() {
        manageStep?(.openAdmins)
        if let controller = LoomScreens.controller("channel.admins", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) {
            pushViewController(controller)
        }
    }
    func members() {
        manageStep?(.openMembers)
        if let controller = LoomScreens.controller("peer.members", context: context, native: ["peerId": peerId]) { pushViewController(controller) }
    }
    func addToCommunity() {
        if let controller = LoomScreens.controller("community.intro", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) {
            pushViewController(controller)
        }
    }

    func openCommunity(_ communityId: PeerId) {
        showCommunityView(context, communityId: communityId)
    }

    func removeFromCommunity(_ communityId: PeerId) {
        let context = self.context
        let peerId = self.peerId
        verifyAlert(for: context.window, header: L.groupInfo.removeGroupFromCommunity, information: L.groupInfo.removeGroupFromCommunityConfirm, ok: L.groupInfo.remove, successHandler: { _ in
            _ = (context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: peerId, action: .unlink) |> deliverOnMainQueue).start(error: { _ in
                alert(for: context.window, info: L.groupInfo.somethingWentWrong)
            }, completed: {
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
            })
        })
    }
    
    func invation() {
        var native: [String: Any] = ["peerId": peerId, "isChannel": false]
        if let raw = linksManager.raw {
            native["manager"] = raw
        }
        if let controller = LoomScreens.controller("invite.links", context: context, native: native) {
            pushViewController(controller)
        }
    }
    
    func stats(_ datacenterId: Int32) {
        if self.peer?.isSupergroup == true {
            if let controller = LoomScreens.controller(
                "stats.sections",
                context: context,
                native: [
                    "peerId": peerId,
                    "isChannel": false,
                    "analyticsContext": captureAnalyticsContext(),
                ]
            ) {
                self.pushViewController(controller)
            }
        } else if let controller = AppActions.perform(.peerInfoMakeGroupStatsController, context, (peerId, captureAnalyticsContext())) ?? nil {
            self.pushViewController(controller)
        }
    }
    
    func showMore() {
        let updateState:((GroupInfoState)->GroupInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        updateState {
            return $0.withUpdatedHasShowMoreButton(nil)
        }
    }
    
    func updatePhoto(_ path:String) -> Void {
        manageStep?(.changePhoto)
        
        let updateState:((GroupInfoState)->GroupInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        let cancel = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            updateState { state -> GroupInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }
        
        let context = self.context
        let peerId = self.peerId
        
        let updateSignal = isolatedImageSignal(URL(fileURLWithPath: path)) |> beforeNext { image in
                
                updateState { (state) -> GroupInfoState in
                    return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                        return PeerInfoUpdatingPhotoState(progress: 0, image: image?._cgImage, cancel: cancel)
                    }
                }
                
            } |> map { _ -> TelegramMediaResource in
            return LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64())
        } |> castError(UploadPeerPhotoError.self) |> mapToSignal { resource -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(resource)), mapResourceToAvatarSizes: { resource, representations in
                    return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                })
        }
        
        
        updatePhotoDisposable.set((updateSignal |> deliverOnMainQueue).start(next: { status in
            updateState { state -> GroupInfoState in
                switch status {
                case .complete:
                    return state
                case let .progress(progress):
                    return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                        return previous?.withUpdatedProgress(progress)
                    }
                }
            }
        }, error: { error in
            updateState { (state) -> GroupInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }, completed: {
            updateState { (state) -> GroupInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }))
        
        
    }
    
    func updateVideo(_ signal:Signal<VideoAvatarGeneratorState, NoError>) -> Void {
        manageStep?(.changePhoto)
        
        let updateState:((GroupInfoState)->GroupInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        let cancel = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            updateState { state -> GroupInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }
        
        let context = self.context
        let peerId = self.peerId
        
        
        let updateSignal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> = prepareAvatarVideoImages(signal, includeCompleted: false)
            |> castError(UploadPeerPhotoError.self)
            |> mapToSignal { state, image in
                switch state {
                case .error:
                    return .fail(.generic)
                case .start:
                    updateState { (state) -> GroupInfoState in
                        return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                            return PeerInfoUpdatingPhotoState(progress: 0, image: image?._cgImage, cancel: cancel)
                        }
                    }
                    return .next(.progress(0))
                case let .progress(value):
                    return .next(.progress(value * 0.2))
                case let .complete(thumb, video, keyFrame):
                    let (thumbResource, videoResource) = (LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true),
                                                          LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true))
                                        
                    return context.engine.peers.updatePeerPhoto(peerId: peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(thumbResource)), video: context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource(videoResource)) |> map(Optional.init), videoStartTimestamp: keyFrame, mapResourceToAvatarSizes: { resource, representations in
                        return mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    }) |> map { result in
                        switch result {
                        case let .progress(current):
                            return .progress(0.2 + (current * 0.8))
                        default:
                            return result
                        }
                    }
                }
        }

        updatePhotoDisposable.set((updateSignal |> deliverOnMainQueue).start(next: { status in
            updateState { state -> GroupInfoState in
                switch status {
                case .complete:
                    return state.withoutUpdatingPhotoState()
                case let .progress(progress):
                    return state.withUpdatedUpdatingPhotoState { previous -> PeerInfoUpdatingPhotoState? in
                        return previous?.withUpdatedProgress(progress)
                    }
                }
            }
        }, error: { error in
            updateState { (state) -> GroupInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }, completed: {
            updateState { (state) -> GroupInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }))

        
    }
    
    private func upgradeToSupergroup(needChat: Bool = true) -> (PeerId, @escaping () -> Void) -> Void {
        return { [weak self] upgradedPeerId, f in
            guard let `self` = self, let navigationController = self.pullNavigation() else {
                return
            }
            let context = self.context
            
            let signal = context.account.postbox.loadedPeerWithId(upgradedPeerId) |> deliverOnMainQueue
            
            _ = signal.start(next: { [navigationController] peer in
                var chatController: ChatController<Context>? = ChatController(context: context, chatLocation: .peer(upgradedPeerId))
                
                chatController!.navigationController = navigationController
                chatController!.loadViewIfNeeded(navigationController.bounds)
                
                var signal = chatController!.ready.get() |> filter {$0} |> take(1) |> ignoreValues
                
                var controller: PeerInfoController<Context>? = PeerInfoController(context: context, peer: peer)
                
                controller!.navigationController = navigationController
                controller!.loadViewIfNeeded(navigationController.bounds)
                
                let mainSignal = combineLatest(controller!.ready.get(), controller!.ready.get()) |> map { $0 && $1 } |> filter {$0} |> take(1) |> ignoreValues
                
                signal = combineLatest(queue: .mainQueue(), signal, mainSignal) |> ignoreValues
                
                _ = signal.start(completed: { [weak navigationController] in
                    navigationController?.removeAll()
                    navigationController?.push(chatController!, false, style: ViewControllerStyle.none)
                    navigationController?.push(controller!, false, style: ViewControllerStyle.none)
                    
                    chatController = nil
                    controller = nil
                    f()
                })
            })
        }
    }
    
    func addMember(_ canInviteByLink: Bool) -> Void {
        
        let upgradeToSupergroup = self.upgradeToSupergroup()
        
        let context = self.context
        let peerId = self.peerId
        let updateState:((GroupInfoState)->GroupInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        let confirmationImpl:([PeerId])->Signal<Bool, NoError> = { peerIds in
            if let first = peerIds.first, peerIds.count == 1 {
                return context.account.postbox.loadedPeerWithId(first) |> deliverOnMainQueue |> mapToSignal { peer in
                    return verifyAlertSignal(for: context.window, information: L.peerInfo.confirmAddMember(peer.displayTitle), ok: L.peerInfo.confirmAdd) |> map { $0 == .basic }
                }
            }
            return verifyAlertSignal(for: context.window, information: L.peerInfo.confirmAddMembers1(peerIds.count), ok: L.peerInfo.confirmAdd) |> map { $0 == .basic }
        }

        
        
        let addMember = getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> take(1) |> deliverOnMainQueue |> mapToSignal{ [self] cachedData -> Signal<Result, NoError> in
            
            var excludePeerIds:[PeerId] = []
            if let cachedData = cachedData as? CachedChannelData {
                excludePeerIds = Array(cachedData.peerIds)
            } else if let cachedData = cachedData as? CachedGroupData {
                excludePeerIds = Array(cachedData.peerIds)
            }
            
            var linkInvation: ((Int)->Void)? = nil
            if canInviteByLink {
                linkInvation = { [weak self] _  in
                    self?.invation()
                }
            }
            
            
            return selectModalPeers(window: context.window, context: context, title: L.peerInfo.addMember, settings: [.contacts, .remote], excludePeerIds:excludePeerIds, limit: peerId.namespace == Namespaces.Peer.CloudGroup ? 1 : 100, confirmation: confirmationImpl, linkInvation: linkInvation)
                |> deliverOnMainQueue
                |> mapToSignal { memberIds -> Signal<Result, NoError> in
                    return context.account.postbox.multiplePeersView(memberIds + [peerId])
                        |> take(1)
                        |> deliverOnMainQueue
                        |> mapToSignal { view -> Signal<Result, NoError> in
                            updateState { state in
                                var state = state
                                for (memberId, peer) in view.peers {
                                    var found = false
                                    for participant in state.temporaryParticipants {
                                        if participant.peer.id == memberId {
                                            found = true
                                            break
                                        }
                                    }
                                    if !found {
                                        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
                                        var temporaryParticipants = state.temporaryParticipants
                                        temporaryParticipants.append(TemporaryParticipant(peer: peer, presence: view.presences[memberId], timestamp: timestamp))
                                        state = state.withUpdatedTemporaryParticipants(temporaryParticipants)
                                    }
                                }
                                
                                return state
                                
                            }
                            
                            if let peer = view.peers[peerId] {
                                if peer.isGroup, let memberId = memberIds.first {
                                    return context.engine.peers.addGroupMember(peerId: peerId, memberId: memberId)
                                        |> deliverOnMainQueue
                                        |> map { _ in return .init(success: [memberId], failed: []) }
                                        |> `catch` { error -> Signal<Result, NoError> in
                                            return .single(.init(success: [], failed: [(memberId, error.channelError)]))
                                    }
                                    
                                } else if peer.isSupergroup {
                                    return context.peerChannelMemberCategoriesContextsManager.addMembersAllowPartial(peerId: peerId, memberIds: memberIds) |> map { failed in
                                        let success = memberIds.filter { memberId in
                                            return !failed.contains(where: { $0.0 == memberId })
                                        }
                                        return .init(success: success, failed: failed)
                                    } |> deliverOnMainQueue
                                }
                            }
                            
                            return .complete()
                    }
            }
        }
        
        addMemberDisposable.set(addMember.start(next: { result in
            updateState { state in
                var successfullyAddedParticipantIds = state.successfullyAddedParticipantIds

                for memberId in result.success {
                    successfullyAddedParticipantIds.insert(memberId)
                }
                return state.withUpdatedTemporaryParticipants([]).withUpdatedSuccessfullyAddedParticipantIds(successfullyAddedParticipantIds)
            }
            var forbidden: [TelegramForbiddenInvitePeer] = []
            
            for (_, failed) in result.failed {
                switch failed {
                case let .restricted(peer):
                    if let peer {
                        forbidden.append(peer)
                    }
                default:
                    break
                }
            }
            
            let failed = result.failed.filter {
                switch $0.1 {
                case .notMutualContact, .limitExceeded, .tooMuchJoined, .generic, .kicked, .restricted:
                    return true
                default:
                    return false
                }
            }
            let botFailed = result.failed.filter {
                switch $0.1 {
                case .bot:
                    return true
                default:
                    return false
                }
            }
            if !failed.isEmpty {
                LoomScreens.open("invite.privacyLimited", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "ids": .list(failed.map { .int(Int($0.0.toInt64())) })], native: ["forbidden": forbidden], presentation: .modal)
            } else if let first = botFailed.first {
                if case let .bot(memberId) = first.1 {
                    let _ = (context.account.postbox.transaction { transaction in
                        return transaction.getPeer(peerId)
                        }
                        |> deliverOnMainQueue).start(next: { peer in
                            guard let peer = peer as? TelegramChannel else {
                                alert(for: context.window, info: L.unscoped.unknownError)
                                return
                            }
                            if peer.hasPermission(.addAdmins) {
                                verifyAlert_button(for: context.window, information: L.channel.addBotErrorHaveRights, ok: L.channel.addBotAsAdmin, successHandler: { _ in
                                    let upgraded: (PeerId, @escaping () -> Void) -> Void = upgradeToSupergroup
                                    if let controller = LoomScreens.modal("channel.admin", context: context, native: ["peerId": peerId, "adminId": memberId, "upgradedToSupergroup": upgraded]) {
                                        showModal(with: controller, for: context.window)
                                    }
                                })
                            } else {
                                alert(for: context.window, info: L.channel.addBotErrorHaveRights)
                            }
                        })
                }
            }
        }))
        
    }
    
    
    func setGroupStickerset() {
        manageStep?(.openStickers)
        if let controller = LoomScreens.controller("channel.groupstickerset", context: context, native: ["peerId": peerId]) {
            pullNavigation()?.push(controller)
        }
    }
    
    func updateGroupPhoto(_ custom: NSImage?, control: Control?) {
        let context = self.context
        let updatePhoto:(Signal<NSImage, NoError>) -> Void = { [weak self] image in
            let signal = image |> mapToSignal { image in
                return putToTemp(image: image, compress: true)
            } |> deliverOnMainQueue
            _ = signal.start(next: { [weak self] path in
                loadEditImageModalController(URL(fileURLWithPath: path), context: context, settings: .disableSizes(dimensions: .square, circle: true), onResult: { [weak self] url, _ in
                    self?.updatePhoto(url.path)
                }, onClose: {
                    removeFile(at: path)
                }) { [weak self] controller in
                    guard self != nil, let controller else { return }
                    showModal(with: controller, for: context.window, animationType: .scaleCenter)
                }
            })
        }
        if let image = custom {
            updatePhoto(.single(image))
        } else {
            
            let context = self.context
            let updateVideo = self.updateVideo
                        
            let makeVideo:(MediaObjectToAvatar)->Void = { object in
                makeAvatarVideo(object, updatePhoto: updatePhoto, updateVideo: updateVideo)
            }

            
            var items:[ContextMenuItem] = []
            
            items.append(.init(L.editAvatar.photoOrVideo, handler: {
                filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { paths in
                    if let path = paths?.first {
                        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                            if let image {
                                updatePhoto(.single(image))
                            } else {
                                selectVideoAvatar(context: context, path: path, localize: L.videoAvatar.chooseDescGroup, signal: { signal in
                                    updateVideo(signal)
                                })
                            }
                        }
                    }
                })
            }, itemImage: MenuAnimation.menu_shared_media.value))
            
            items.append(.init(L.editAvatar.customize, handler: {
                if let controller = AvatarConstructorController(context, target: .avatar, videoSignal: makeVideo) {
                    showModal(with: controller, for: context.window)
                }
            }, itemImage: MenuAnimation.menu_view_sticker_set.value))
            
            if let control = control, let event = control.interactionEvent {
                let menu = ContextMenu()
                for item in items {
                    menu.addItem(item)
                }
                let value = AppMenu(menu: menu)
                value.show(event: event, view: control)
            } else {
                filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { paths in
                    if let path = paths?.first {
                        isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                            if let image {
                                updatePhoto(.single(image))
                            } else {
                                selectVideoAvatar(context: context, path: path, localize: L.videoAvatar.chooseDescGroup, signal: { signal in
                                    updateVideo(signal)
                                })
                            }
                        }
                    }
                })
            }
        }
    }
    
    deinit {
        addMemberDisposable.dispose()
        updatePeerNameDisposable.dispose()
        updatePhotoDisposable.dispose()
        reportPeerDisposable.dispose()
        visibilitySetupDisposable.dispose()
    }
    
}

class GroupInfoState: PeerInfoState {
    
    let editingState: GroupInfoEditingState?
    let updatingName: String?
    let temporaryParticipants: [TemporaryParticipant]
    let successfullyAddedParticipantIds: Set<PeerId>
    let updatingPhotoState:PeerInfoUpdatingPhotoState?
    
    let savingData: Bool
    
    let hasShowMoreButton: Bool?
    
    init(editingState: GroupInfoEditingState?, updatingName:String?, temporaryParticipants:[TemporaryParticipant], successfullyAddedParticipantIds:Set<PeerId>, savingData: Bool, updatingPhotoState:PeerInfoUpdatingPhotoState?, hasShowMoreButton: Bool?) {
        self.editingState = editingState
        self.updatingName = updatingName
        self.temporaryParticipants = temporaryParticipants
        self.successfullyAddedParticipantIds = successfullyAddedParticipantIds
        self.savingData = savingData
        self.updatingPhotoState = updatingPhotoState
        self.hasShowMoreButton = hasShowMoreButton
    }
    
    override init() {
        self.editingState = nil
        self.updatingName = nil
        self.temporaryParticipants = []
        self.successfullyAddedParticipantIds = Set()
        self.savingData = false
        self.updatingPhotoState = nil
        self.hasShowMoreButton = true
    }
    
    func isEqual(to: PeerInfoState) -> Bool {
        if let to = to as? GroupInfoState {
            return self == to
        }
        return false
    }
    
    func withUpdatedEditingState(_ editingState: GroupInfoEditingState?) -> GroupInfoState {
        return GroupInfoState(editingState: editingState, updatingName: self.updatingName, temporaryParticipants: self.temporaryParticipants, successfullyAddedParticipantIds: self.successfullyAddedParticipantIds, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, hasShowMoreButton: self.hasShowMoreButton)
    }
    
    
    func withUpdatedTemporaryParticipants(_ temporaryParticipants: [TemporaryParticipant]) -> GroupInfoState {
        return GroupInfoState(editingState: self.editingState, updatingName: self.updatingName, temporaryParticipants: temporaryParticipants, successfullyAddedParticipantIds: self.successfullyAddedParticipantIds, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, hasShowMoreButton: self.hasShowMoreButton)
    }
    
    func withUpdatedSuccessfullyAddedParticipantIds(_ successfullyAddedParticipantIds: Set<PeerId>) -> GroupInfoState {
        return GroupInfoState(editingState: self.editingState, updatingName: self.updatingName, temporaryParticipants: self.temporaryParticipants, successfullyAddedParticipantIds: successfullyAddedParticipantIds, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, hasShowMoreButton: self.hasShowMoreButton)
    }
    
    func withUpdatedSavingData(_ savingData: Bool) -> GroupInfoState {
        return GroupInfoState(editingState: self.editingState, updatingName: self.updatingName, temporaryParticipants: self.temporaryParticipants, successfullyAddedParticipantIds: self.successfullyAddedParticipantIds, savingData: savingData, updatingPhotoState: self.updatingPhotoState, hasShowMoreButton: self.hasShowMoreButton)
    }
    
    func withUpdatedUpdatingPhotoState(_ f: (PeerInfoUpdatingPhotoState?) -> PeerInfoUpdatingPhotoState?) -> GroupInfoState {
        return GroupInfoState(editingState: self.editingState, updatingName: self.updatingName, temporaryParticipants: self.temporaryParticipants, successfullyAddedParticipantIds: self.successfullyAddedParticipantIds, savingData: self.savingData, updatingPhotoState: f(self.updatingPhotoState), hasShowMoreButton: self.hasShowMoreButton)
    }
    func withoutUpdatingPhotoState() -> GroupInfoState {
        return GroupInfoState(editingState: self.editingState, updatingName: self.updatingName, temporaryParticipants: self.temporaryParticipants, successfullyAddedParticipantIds: self.successfullyAddedParticipantIds, savingData: self.savingData, updatingPhotoState: nil, hasShowMoreButton: self.hasShowMoreButton)
    }
    func withUpdatedHasShowMoreButton(_ hasShowMoreButton: Bool?) -> GroupInfoState {
        return GroupInfoState(editingState: self.editingState, updatingName: self.updatingName, temporaryParticipants: self.temporaryParticipants, successfullyAddedParticipantIds: self.successfullyAddedParticipantIds, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState, hasShowMoreButton: hasShowMoreButton)
    }
    
}


enum GroupInfoMemberStatus : Equatable {
    case member
    case creator(rank: String)
    case admin(rank: String)
    case memberTag(rank: String)
}

enum GroupInfoEntry<Context: AccountContextProtocol>: PeerInfoEntry {
    case info(section:Int, view: PeerView, editingState: Bool, updatingPhotoState:PeerInfoUpdatingPhotoState?, mutedByDefault: Bool, viewType: PeerInfoViewType)
    case setTitle(section:Int, text: String, viewType: PeerInfoViewType)
    case scam(section:Int, title: String, text: String, viewType: PeerInfoViewType)
    case about(section:Int, text: String, viewType: PeerInfoViewType)
    case addressName(section:Int, name:[UserInfoAddress], viewType: PeerInfoViewType)
    case verifiedInfo(sectionId: Int, value: PeerVerification?, viewType: PeerInfoViewType)
    case peerId(section:Int, value: String, viewType: PeerInfoViewType)
    case balance(section: Int, stars: String, canSeeStars: Bool, viewType: PeerInfoViewType)
    case groupTypeSetup(section:Int, isPublic: Bool, viewType: PeerInfoViewType)
    case autoDeleteMessages(section:Int, timer: CachedPeerAutoremoveTimeout?, viewType: PeerInfoViewType)
    case inviteLinks(section:Int, count: Int32, viewType: PeerInfoViewType)
    case requests(section:Int, count: Int32, viewType: PeerInfoViewType)
    case linkedChannel(section:Int, channel: Peer, subscribers: Int32?, viewType: PeerInfoViewType)
    case reactions(section:Int, text: String, allowedReactions: PeerAllowedReactions?, availableReactions: AvailableReactions?, viewType: PeerInfoViewType)
    case welcomeMessages(section: Int, enabled: Bool, viewType: PeerInfoViewType)
    case color(section: Int, peer: PeerEquatable, viewType: PeerInfoViewType)
    case groupDescriptionSetup(section:Int, text: String, viewType: PeerInfoViewType)
    case groupAboutDescription(section:Int, viewType: PeerInfoViewType)
    case groupStickerset(section:Int, packName: String, viewType: PeerInfoViewType)
    case preHistory(section:Int, enabled: Bool, viewType: PeerInfoViewType)
    case toggleForum(section:Int, enabled: Bool, convert: Bool, limit: TopicsLimitedReason?, viewType: PeerInfoViewType)
    case forumInfo(section:Int, text: String, viewType: PeerInfoViewType)
    case groupManagementInfoLabel(section:Int, text: String, viewType: PeerInfoViewType)
    case members(section:Int, count: Int32, viewType: PeerInfoViewType)
    case administrators(section:Int, count: String, viewType: PeerInfoViewType)
    case recentActions(section:Int, viewType: PeerInfoViewType)
    case permissions(section:Int, count: String, viewType: PeerInfoViewType)
    case blocked(section:Int, count:Int32?, viewType: PeerInfoViewType)
    case leave(section:Int, text: String, viewType: PeerInfoViewType)
    case media(section:Int, controller: PeerMediaControllerHandle, isVisible: Bool, viewType: PeerInfoViewType)
    case addToCommunity(section: Int, viewType: PeerInfoViewType)
    case community(section: Int, communityId: PeerId, viewType: PeerInfoViewType)
    case removeFromCommunity(section: Int, communityId: PeerId, viewType: PeerInfoViewType)
    case section(Int)
    
    func withUpdatedViewType(_ viewType: PeerInfoViewType) -> GroupInfoEntry {
        switch self {
        case let .info(section, view, editingState, updatingPhotoState, mutedByDefault, _): return .info(section: section, view: view, editingState: editingState, updatingPhotoState: updatingPhotoState, mutedByDefault: mutedByDefault, viewType: viewType)
        case let .setTitle(section, text, _): return .setTitle(section: section, text: text, viewType: viewType)
        case let .scam(section, title, text, _): return .scam(section: section, title: title, text: text, viewType: viewType)
        case let .about(section, text, _): return .about(section: section, text: text, viewType: viewType)
        case let .addressName(section, name, _): return .addressName(section: section, name: name, viewType: viewType)
        case let .peerId(section, value, _): return .peerId(section: section, value: value, viewType: viewType)
        case let .balance(section, stars, canSeeStars, _): return .balance(section: section, stars: stars, canSeeStars: canSeeStars, viewType: viewType)
        case let .verifiedInfo(sectionId, verification, _): return .verifiedInfo(sectionId: sectionId, value: verification, viewType: viewType)
        case let .groupTypeSetup(section, isPublic, _): return .groupTypeSetup(section: section, isPublic: isPublic, viewType: viewType)
        case let .autoDeleteMessages(section, timer, _): return .autoDeleteMessages(section: section, timer: timer, viewType: viewType)
        case let .inviteLinks(section, count, _): return .inviteLinks(section: section, count: count, viewType: viewType)
        case let .requests(section, count, _): return .requests(section: section, count: count, viewType: viewType)
        case let .reactions(section, text, allowedReactions, availableReactions, _): return .reactions(section: section, text: text, allowedReactions: allowedReactions, availableReactions: availableReactions, viewType: viewType)
        case let .welcomeMessages(section, enabled, _): return .welcomeMessages(section: section, enabled: enabled, viewType: viewType)
        case let .color(section, peer, _): return .color(section: section, peer: peer, viewType: viewType)
        case let .linkedChannel(section, channel, subscriber, _): return .linkedChannel(section: section, channel: channel, subscribers: subscriber, viewType: viewType)
        case let .groupDescriptionSetup(section, text, _): return .groupDescriptionSetup(section: section, text: text, viewType: viewType)
        case let .groupAboutDescription(section, _): return .groupAboutDescription(section: section, viewType: viewType)
        case let .groupStickerset(section, packName, _): return .groupStickerset(section: section, packName: packName, viewType: viewType)
        case let .preHistory(section, enabled, _): return .preHistory(section: section, enabled: enabled, viewType: viewType)
        case let .toggleForum(section, enabled, convert, limit, _): return .toggleForum(section: section, enabled: enabled, convert: convert, limit: limit, viewType: viewType)
        case let .forumInfo(section, text, _): return .forumInfo(section: section, text: text, viewType: viewType)
        case let .groupManagementInfoLabel(section, text, _): return .groupManagementInfoLabel(section: section, text: text, viewType: viewType)
        case let .members(section, count, _): return .members(section: section, count: count, viewType: viewType)
        case let .administrators(section, count, _): return .administrators(section: section, count: count, viewType: viewType)
        case let .recentActions(section, _): return .recentActions(section: section, viewType: viewType)
        case let .permissions(section, count, _): return .permissions(section: section, count: count, viewType: viewType)
        case let .blocked(section, count, _): return .blocked(section: section, count: count, viewType: viewType)
        case let .leave(section, text, _): return  .leave(section: section, text: text, viewType: viewType)
        case let .media(section, controller, isVisible, _): return  .media(section: section, controller: controller, isVisible: isVisible, viewType: viewType)
        case let .addToCommunity(section, _): return .addToCommunity(section: section, viewType: viewType)
        case let .community(section, communityId, _): return .community(section: section, communityId: communityId, viewType: viewType)
        case let .removeFromCommunity(section, communityId, _): return .removeFromCommunity(section: section, communityId: communityId, viewType: viewType)
        case .section: return self
        }
    }
    
    func isEqual(to: PeerInfoEntry) -> Bool {
        guard let entry = to as? GroupInfoEntry else {
            return false
        }
        
        switch self {
        case let .info(lhsSection, lhsPeerView, lhsEditingState, lhsUpdatingPhotoState, lhsMutedByDefault, lhsViewType):
            switch entry {
            case let .info(rhsSection, rhsPeerView, rhsEditingState, rhsUpdatingPhotoState, rhsMutedByDefault, rhsViewType):
                
                if lhsUpdatingPhotoState != rhsUpdatingPhotoState {
                    return false
                }
                if lhsMutedByDefault != rhsMutedByDefault {
                    return false
                }
                if lhsSection != rhsSection {
                    return false
                }
                if lhsViewType != rhsViewType {
                    return false
                }
                
                if lhsEditingState != rhsEditingState {
                    return false
                }
                
                let lhsPeer = peerViewMainPeer(lhsPeerView)
                let lhsCachedData = lhsPeerView.cachedData
                let lhsNotificationSettings = lhsPeerView.notificationSettings
                
                let rhsPeer = peerViewMainPeer(rhsPeerView)
                let rhsCachedData = rhsPeerView.cachedData
                let rhsNotificationSettings = rhsPeerView.notificationSettings
                if let lhsPeer = lhsPeer, let rhsPeer = rhsPeer {
                    if !lhsPeer.isEqual(rhsPeer) {
                        return false
                    }
                } else if (lhsPeer == nil) != (rhsPeer != nil) {
                    return false
                }
                
                if let lhsNotificationSettings = lhsNotificationSettings, let rhsNotificationSettings = rhsNotificationSettings {
                    if !lhsNotificationSettings.isEqual(to: rhsNotificationSettings) {
                        return false
                    }
                } else if (lhsNotificationSettings == nil) != (rhsNotificationSettings == nil) {
                    return false
                }
                if let lhsCachedData = lhsCachedData, let rhsCachedData = rhsCachedData {
                    if !lhsCachedData.isEqual(to: rhsCachedData) {
                        return false
                    }
                } else if (lhsCachedData != nil) != (rhsCachedData != nil) {
                    return false
                }
                return true
            default:
                return false
            }
        case let .setTitle(section, text, viewType):
            if case .setTitle(section, text, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .addressName(section, addressName, viewType):
            if case .addressName(section, addressName, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .peerId(section, value, viewType):
            if case .peerId(section, value, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .scam(section, title, text, viewType):
            if case .scam(section, title, text, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .about(section, text, viewType):
            if case .about(section, text, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .verifiedInfo(sectionId, value, viewType):
            if case .verifiedInfo(sectionId, value, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .balance(section, stars, canSeeStars, viewType):
            if case .balance(section, stars, canSeeStars, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .preHistory(sectionId, enabled, viewType):
            if case .preHistory(sectionId, enabled, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .toggleForum(sectionId, enabled, convert, limit, viewType):
            if case .toggleForum(sectionId, enabled, convert, limit, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .forumInfo(sectionId, text, viewType):
            if case .forumInfo(sectionId, text, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .members(section, count, viewType):
            if case .members(section, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .administrators(section, count, viewType):
            if case .administrators(section, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .recentActions(section, viewType):
            if case .recentActions(section, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .permissions(section, count, viewType):
            if case .permissions(section, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .blocked(section, count, viewType):
            if case .blocked(section, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .groupStickerset(sectionId, packName, viewType):
            if case .groupStickerset(sectionId, packName, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .groupTypeSetup(sectionId, isPublic, viewType):
            if case .groupTypeSetup(sectionId, isPublic, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .autoDeleteMessages(sectionId, value, viewType):
            if case .autoDeleteMessages(sectionId, value, viewType) = entry {
                return true
            } else {
                return false
            }

        case let .inviteLinks(sectionId, count, viewType):
            if case .inviteLinks(sectionId, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .reactions(sectionId, text, allowedReactions, availableReactions, viewType):
            if case .reactions(sectionId, text, allowedReactions, availableReactions, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .welcomeMessages(sectionId, enabled, viewType):
            if case .welcomeMessages(sectionId, enabled, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .color(sectionId, peer, viewType):
            if case .color(sectionId, peer, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .requests(sectionId, count, viewType):
            if case .requests(sectionId, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .linkedChannel(sectionId, lhsChannel, subscribers, viewType):
            if case .linkedChannel(sectionId, let rhsChannel, subscribers, viewType) = entry {
                return lhsChannel.isEqual(rhsChannel)
            } else {
                return false
            }
        case let .groupDescriptionSetup(section, text, viewType):
            if case .groupDescriptionSetup(section, text, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .groupAboutDescription(section, viewType):
            if case .groupAboutDescription(section, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .groupManagementInfoLabel(section, text, viewType):
            if case .groupManagementInfoLabel(section, text, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .leave(sectionId, text, viewType):
            if case .leave(sectionId, text, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .media(sectionId, _, isVisible, viewType):
            if case .media(sectionId, _, isVisible, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .addToCommunity(section, viewType):
            if case .addToCommunity(section, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .community(section, communityId, viewType):
            if case .community(section, communityId, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .removeFromCommunity(section, communityId, viewType):
            if case .removeFromCommunity(section, communityId, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .section(lhsId):
            switch entry {
            case let .section(rhsId):
                return lhsId == rhsId
            default:
                return false
            }
        }
    }
    
    var stableId: PeerInfoEntryStableId {
        return IntPeerInfoEntryStableId(value: stableIndex)
    }
    
    private var stableIndex: Int {
        switch self {
        case .info:
            return 0
        case .setTitle:
            return 1
        case .scam:
            return 2
        case .about:
            return 3
        case .addressName:
            return 4
        case .peerId:
            return 5
        case .groupDescriptionSetup:
            return 6
        case .groupAboutDescription:
            return 7
        case .verifiedInfo:
            return 9
        case .balance:
            return 11
        case .groupTypeSetup:
            return 12
        case .members:
            return 13
        case .inviteLinks:
            return 14
        case .requests:
            return 15
        case .reactions:
            return 16
        case .color:
            return 17
        case .linkedChannel:
            return 19
        case .preHistory:
            return 20
        case .groupStickerset:
            return 21
        case .autoDeleteMessages:
            return 22
        case .groupManagementInfoLabel:
            return 23
        case .permissions:
            return 24
        case .blocked:
            return 25
        case .administrators:
            return 26
        case .recentActions:
            return 27
        case .toggleForum:
            return 28
        case .forumInfo:
            return 29
        case .leave:
            return 33
        case .media:
            return 34
        case .addToCommunity:
            return 35
        case .community:
            return 36
        case .removeFromCommunity:
            return 37
        case .welcomeMessages:
            return 18
        case let .section(id):
            return (id + 1) * 100000 - id
        }
    }
    
    var sectionId: Int {
        switch self {
        case let .info(sectionId, _, _, _, _, _):
            return sectionId
        case let .scam(sectionId, _, _, _):
            return sectionId
        case let .about(sectionId, _, _):
            return sectionId
        case let .addressName(sectionId, _, _):
            return sectionId
        case let .peerId(sectionId, _, _):
            return sectionId
        case let .setTitle(sectionId, _, _):
            return sectionId
        case let .verifiedInfo(sectionId, _, _):
            return sectionId
        case let .balance(sectionId, _, _, _):
            return sectionId
        case let .groupTypeSetup(sectionId, _, _):
            return sectionId
        case let .autoDeleteMessages(sectionId, _, _):
            return sectionId
        case let .inviteLinks(sectionId, _, _):
            return sectionId
        case let .requests(sectionId, _, _):
            return sectionId
        case let .reactions(sectionId, _, _, _, _):
            return sectionId
        case let .welcomeMessages(sectionId, _, _):
            return sectionId
        case let .color(sectionId, _, _):
            return sectionId
        case let .linkedChannel(sectionId, _, _, _):
            return sectionId
        case let .preHistory(sectionId, _, _):
            return sectionId
        case let .toggleForum(sectionId, _, _, _, _):
            return sectionId
        case let .forumInfo(sectionId, _, _):
            return sectionId
        case let .groupStickerset(sectionId, _, _):
            return sectionId
        case let .administrators(sectionId, _, _):
            return sectionId
        case let .recentActions(sectionId, _):
            return sectionId
        case let .members(sectionId, _, _):
            return sectionId
        case let .permissions(sectionId, _, _):
            return sectionId
        case let .blocked(sectionId, _, _):
            return sectionId
        case let .groupDescriptionSetup(sectionId, _, _):
            return sectionId
        case let .groupAboutDescription(sectionId, _):
            return sectionId
        case let .groupManagementInfoLabel(sectionId, _, _):
            return sectionId
        case let .leave(sectionId, _, _):
            return sectionId
        case let .media(sectionId, _, _, _):
            return sectionId
        case let .addToCommunity(sectionId, _):
            return sectionId
        case let .community(sectionId, _, _):
            return sectionId
        case let .removeFromCommunity(sectionId, _, _):
            return sectionId
        case let .section(sectionId):
            return sectionId
        }
    }

    var sortIndex: Int {
        switch self {
        case let .info(sectionId, _, _, _, _, _):
            return (sectionId * 100000) + stableIndex
        case let .scam(sectionId, _, _, _):
            return (sectionId * 100000) + stableIndex
        case let .about(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .addressName(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .peerId(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .setTitle(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .verifiedInfo(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .balance(sectionId, _, _, _):
            return (sectionId * 100000) + stableIndex
        case let .groupTypeSetup(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .autoDeleteMessages(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .inviteLinks(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .requests(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .reactions(sectionId, _, _, _, _):
            return (sectionId * 100000) + stableIndex
        case let .welcomeMessages(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .color(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .linkedChannel(sectionId, _, _, _):
            return (sectionId * 100000) + stableIndex
        case let .preHistory(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .toggleForum(sectionId, _, _, _, _):
            return (sectionId * 100000) + stableIndex
        case let .forumInfo(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .groupStickerset(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .members(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .administrators(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .recentActions(sectionId, _):
            return (sectionId * 100000) + stableIndex
        case let .permissions(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .blocked(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .groupDescriptionSetup(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .groupAboutDescription(sectionId, _):
            return (sectionId * 100000) + stableIndex
        case let .groupManagementInfoLabel(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .leave(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .media(sectionId, _, _, _):
            return (sectionId * 100000) + stableIndex
        case let .addToCommunity(sectionId, _):
            return (sectionId * 100000) + stableIndex
        case let .community(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .removeFromCommunity(sectionId, _, _):
            return (sectionId * 100000) + stableIndex
        case let .section(sectionId):
            return (sectionId + 1) * 100000 - sectionId
        }
    }

    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool {
        if let block = entry as? PeerInfoLoomRowsEntry, let first = block.rows.first {
            return isOrderedBefore(first)
        }
        guard let other = entry as? GroupInfoEntry else {
            return false
        }
        
        return self.sortIndex < other.sortIndex
    }
    
    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        let arguments = arguments as! GroupInfoArguments<Context>
        let actionCardTheme: PeerInfoRowTheme? = (arguments.state as! GroupInfoState).editingState == nil ? .init(cardLayout: PeerInfoCardAppearance.cardLayout) : nil
        switch self {
        case let .info(_, peerView, editable, updatingPhotoState, mutedByDefault, viewType):
            return PeerInfoProfileHeader(initialSize, stableId: stableId.hashValue, context: arguments.context, arguments: arguments, peerView: peerView, threadData: nil, threadId: nil, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: arguments.updateGroupPhoto, giftsContext: arguments.getStarGiftsContext?(), mutedByDefault: mutedByDefault)
        case let .scam(_, title, text, viewType):
            return TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: title, copyMenuText: L.text.copy, labelColor: theme.colors.redUI, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks:false)
        case let .about(_, text, viewType):
            return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.info, copyMenuText: L.text.copyLabelAbout, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks: true, openInfo: { [weak arguments] peerId, toChat, postId, _ in
                if toChat {
                    arguments?.peerChat(peerId, postId: postId)
                } else {
                    arguments?.peerInfo(peerId)
                }
            }, hashtag: { hashtag in
                arguments.context.bindings.globalSearch(hashtag, arguments.peerId, nil)
            }, canTranslate: true)
        case let .addressName(_, value, viewType):
            let link = "@\(value[0].username)"
            
            let text: String
            if value.count > 1 {
                text = L.peerInfo.usernamesList("@\(value[0].username)", value.suffix(value.count - 1).map { "@\($0.username)" }.joined(separator: ", "))
            } else {
                text = "@\(value[0].username)"
            }
            let interactions = TextViewInteractions()
            interactions.processURL = { link in
                if let link = link as? ChatHistoryInAppLinkValue {
                    let found = value.first(where: {  $0.username == link.link.replacingOccurrences(of: "@", with: "") })
                    if let found {
                        arguments.openFragment(.username(found.username))
                    } else {
                        arguments.copy(link.link)
                    }
                }
            }
            interactions.localizeLinkCopy = LinkHooks.shared.globalLinkExecutor().localizeLinkCopy
            
            return  TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.sharelink, copyMenuText: L.text.copyLabelShareLink, labelColor: theme.colors.text, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks: true, isTextSelectable: value.count > 1, callback:{
                if let modal = ShareModalController(ShareLinkObject(arguments.context, link: link)) {
                    showModal(with: modal, for: arguments.context.window)
                }
            }, selectFullWord: true, _copyToClipboard: {
                arguments.copy(link)
            }, linkInteractions: interactions, qrCode: { control in
                arguments.openQrStudio(from: control)
            })
        case let .peerId(_, value, viewType):
            return  TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: "PEER ID", copyMenuText: L.text.copyText, text: value, context: arguments.context, viewType: viewType, profileStyle: true, canCopy: true, _copyToClipboard: {
                arguments.copy(value)
            })
        case .setTitle:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: stableId.hashValue, field: editField, arguments: arguments)
        case let .verifiedInfo(_, value, viewType):
            let attr = NSMutableAttributedString()

            let text: String
            if let value {
                text = "\(clown) \(value.description)"
            } else {
                text = clown + " " + L.peerInfo.verificationInfoGroup
            }
            
            attr.append(string: text, color: theme.colors.listGrayText, font: .normal(.text))
            if let value {
                InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: [.init(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: value.iconFileId))], isPremium: true)
            } else {
                attr.insertEmbedded(.embedded(name: "Icon_Verified_Telegram", color: theme.colors.grayIcon, resize: false), for: clown)
            }
            ChatHistoryLink.detectLinks(attr, type: [.Links], color: theme.colors.listGrayText)

            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .attributed(attr), viewType: viewType)
        case let .balance(_, stars, canSeeStars, viewType):
            let icon = generateTonAndStarBalanceIcon(ton: nil, stars: stars)
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditBalance, icon: theme.icons.peerInfoBalance, type: .nextImage(icon), viewType: viewType, action: {
                arguments.openStats(canSeeTon: false, canSeeStars: canSeeStars)
            }, customTheme: actionCardTheme)
        case .groupDescriptionSetup:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: stableId.hashValue, field: editField, arguments: arguments)
        case let .preHistory(_, enabled, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.preHistory, icon: theme.icons.profile_group_discussion, type: .context(enabled ? L.peerInfo.preHistoryVisible : L.peerInfo.preHistoryHidden), viewType: viewType, action: arguments.preHistorySetup)
        case let .toggleForum(_, enabled, convert, limit, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.forum, icon: theme.icons.profile_group_topics, type: .nextContext(""), viewType: viewType, action: {
                arguments.toggleForum(!enabled, convert, limit)
            }, enabled: limit == nil, disabledAction: {
                arguments.toggleForum(!enabled, convert, limit)
            })
        case let .forumInfo(_, text, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: text, viewType: viewType)
        case let .groupAboutDescription(_, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: L.peerInfo.setAboutDescription, viewType: viewType)
        case let .groupTypeSetup(section: _, isPublic: isPublic, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.groupType, icon: theme.icons.profile_group_type, type: .nextContext(isPublic ? L.peerInfo.groupTypePublic : L.peerInfo.groupTypePrivate), viewType: viewType, action: arguments.visibilitySetup)
        case let .autoDeleteMessages(section: _, timer, viewType):

            let text: String
            if let timer = timer {
                switch timer {
                case let .known(timer):
                    if let timer = timer?.effectiveValue {
                        text = autoremoveLocalized(Int(timer))
                    } else {
                        text = L.peerInfo.groupTimerNever
                    }
                case .unknown:
                    text = ""
                }
            } else {
                text = ""
            }

            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.groupAutoDeleteMessages, icon: theme.icons.profile_group_destruct, type: .nextContext(text), viewType: viewType, action: arguments.autoremoveController)
        case let .inviteLinks(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.inviteLinks, icon: theme.icons.profile_links, type: .nextContext(count > 0 ? "\(count)" : ""), viewType: viewType, action: arguments.openInviteLinks)
        case let .requests(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.membersRequest, icon: theme.icons.profile_requests, type: .badge(count > 0 ? "\(count)" : "", theme.colors.redUI), viewType: viewType, action: arguments.openRequests)
        case let .reactions(_, text, allowedReactions, availableReactions, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.reactions, icon: theme.icons.profile_reactions, type: .nextContext(text), viewType: viewType, action: {
                arguments.openReactions(allowedReactions: allowedReactions, availableReactions: availableReactions)
            })
        case let .welcomeMessages(_, enabled, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.welcomeMessage.title, icon: theme.icons.profile_group_welcome, type: .nextContext(enabled ? L.peerInfo.directMessagesOn : L.peerInfo.directMessagesOff), viewType: viewType, action: arguments.openWelcomeMessages)
        case let .linkedChannel(_, channel, _, viewType):
            let title: String
            if let address = channel.addressName {
                title = "@\(address)"
            } else {
                title = channel.displayTitle
            }
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.linkedChannel, icon: theme.icons.profile_group_discussion, type: .nextContext(title), viewType: viewType, action: arguments.setupDiscussion)
        case let .color(_, peer, viewType):
            let level = (peer.peer as? TelegramChannel)?.approximateBoostLevel ?? 0
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.channelAppearance, icon: theme.icons.profile_channel_color, type: .imageContext(PeerInfoAppActions.peerColorsLabelIcon(peer.peer, context: arguments.context), ""), viewType: viewType, action: {
                arguments.openNameColor(peer: peer.peer)
            }, afterNameImage: level == 0 ? generateDisclosureActionBoostLevelBadgeImage(text: L.boost.badgeLevelPLus(1)) : nil)
        case let .groupStickerset(_, name, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.setGroupStickersSet, icon: theme.icons.settingsStickers, type: .nextContext(name), viewType: viewType, action: arguments.setGroupStickerset)
        case let .permissions(section: _, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.permissions, icon: theme.icons.peerInfoPermissions, type: .nextContext(count), viewType: viewType, action: arguments.blacklist)
        case let .blocked(section: _, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.blackList, icon: theme.icons.peerInfoBanned, type: .nextContext(count != nil && count! > 0 ? "\(count!)" : ""), viewType: viewType, action: arguments.blocked)
        case let .members(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.members, icon: theme.icons.peerInfoMembers, type: .nextContext("\(count)"), viewType: viewType, action: arguments.members)
        case let .administrators(section: _, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.administrators, icon: theme.icons.peerInfoAdmins, type: .nextContext(count), viewType: viewType, action: arguments.admins)
        case let .recentActions(section: _, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.recentActions, icon: theme.icons.peerInfoRecentActions, type: .next, viewType: viewType, action: arguments.eventLog)
        case let .leave(_, text, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: text, nameStyle: redActionButton, type: .none, viewType: viewType, action: {
                arguments.delete()
            })
        case let .media(_, controller, isVisible, viewType):
            return PeerMediaBlockRowItem<Context>(initialSize, stableId: stableId.hashValue, controller: controller.controller, isVisible: isVisible, viewType: viewType)
        case let .addToCommunity(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.groupInfo.addGroupToCommunity, nameStyle: blueActionButton, type: .none, viewType: viewType, action: { [weak arguments] in
                arguments?.addToCommunity()
            })
        case let .community(_, communityId, viewType):
            return CommunityInfoRowItem(initialSize, stableId: stableId.hashValue, context: arguments.context, communityId: communityId, viewType: viewType, action: { [weak arguments] in
                arguments?.openCommunity(communityId)
            }, customTheme: actionCardTheme)
        case let .removeFromCommunity(_, communityId, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.groupInfo.removeGroupFromCommunity, nameStyle: redActionButton, type: .none, viewType: viewType, action: { [weak arguments] in
                arguments?.removeFromCommunity(communityId)
            }, customTheme: actionCardTheme)
        case .section:
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: stableId.hashValue, viewType: .separator, backgroundColor: .clear)
        default:
            preconditionFailure()
        }
    }
}

enum GroupInfoSection : Int {
    case header = 1
    case info = 2
    case desc = 3
    case action = 4
    case addition = 5
    case type = 6
    case admin = 7
    case members = 8
    case destruct = 9
    case media = 10
}


func groupInfoEntries<Context: AccountContextProtocol>(view: PeerView, arguments: PeerInfoArguments<Context>, inputActivities: [PeerId: PeerInputActivity], channelMembers: [RenderedChannelParticipant] = [], mediaTabsData: PeerMediaTabsData, inviteLinksCount: Int32, joinRequestsCount: Int32, availableReactions: AvailableReactions?, revenueState: StarsRevenueStatsContextState?, mutedByDefault: Bool) -> [PeerInfoEntry] {
    var entries: [GroupInfoEntry<Context>] = []
    var loomBlock: [GroupInfoEntry<Context>] = []
    if let group = peerInfoMainPeer(view, context: arguments.context), let arguments = arguments as? GroupInfoArguments<Context>, let state = arguments.state as? GroupInfoState {
        
        let access = group.groupAccess
        let canChangeInfo: Bool
        if let legacyGroup = group as? TelegramGroup {
            switch legacyGroup.role {
            case .creator:
                canChangeInfo = true
            case let .admin(rights, _):
                canChangeInfo = rights.rights.contains(.canChangeInfo)
            case .member:
                canChangeInfo = access.canEditGroupInfo
            }
        } else {
            canChangeInfo = access.canEditGroupInfo
        }
        
        
        var infoBlock: [GroupInfoEntry<Context>] = []
        @discardableResult func applyBlock(_ block:[GroupInfoEntry<Context>]) -> [GroupInfoEntry<Context>] {
            var block = block.sorted { (p1, p2) -> Bool in
                return p1.isOrderedBefore(p2)
            }
            for (i, item) in block.enumerated() {
                block[i] = item.withUpdatedViewType(bestPeerInfoViewType(block, for: i))
            }
            entries.append(contentsOf: block)
            return block
        }
        
        entries.append(.info(section: GroupInfoSection.header.rawValue, view: view, editingState: state.editingState != nil, updatingPhotoState: state.updatingPhotoState, mutedByDefault: mutedByDefault, viewType: .singleItem))
        
        
        if let editingState = state.editingState {
            if canChangeInfo {
                infoBlock.append(GroupInfoEntry<Context>.setTitle(section: GroupInfoSection.header.rawValue, text: editingState.editingName ?? group.displayTitle, viewType: .singleItem))
                
                infoBlock.append(GroupInfoEntry<Context>.groupDescriptionSetup(section: GroupInfoSection.header.rawValue, text: editingState.editingDescriptionText, viewType: .singleItem))
                applyBlock(infoBlock)
               
                entries.append(GroupInfoEntry<Context>.groupAboutDescription(section:  GroupInfoSection.header.rawValue, viewType: .textBottomItem))

               
            } else {
                applyBlock(infoBlock)
            }
            
            
            if let group = peerInfoMainPeer(view, context: arguments.context) as? TelegramGroup {
                let hasAccess: Bool
                switch group.role {
                case .admin:
                    hasAccess = true
                case .creator:
                    hasAccess = true
                default:
                    hasAccess = false
                }
                if case .creator = group.role {

                }
                var actionBlock:[GroupInfoEntry<Context>] = []

                switch group.role {
                case .admin, .creator:
                    if case .creator = group.role {
                        actionBlock.append(.groupTypeSetup(section: GroupInfoSection.type.rawValue, isPublic: group.usernames.first(where: { $0.isActive }) != nil || group.username != nil, viewType: .singleItem))
                    }
                   
                    if case .creator = group.role {
                        actionBlock.append(.preHistory(section: GroupInfoSection.type.rawValue, enabled: false, viewType: .singleItem))
                    }
                    
                    let cachedGroupData = view.cachedData as? CachedGroupData
                                        
                    let text: String
                    if let allowed = cachedGroupData?.reactionSettings.knownValue?.allowedReactions, let availableReactions = availableReactions {
                        switch allowed {
                        case .all:
                            text = L.peerInfo.reactionsAll
                        case let .limited(count):
                            text = L.peerInfo.reactionsPart("\(count.count)", "\(availableReactions.enabled.count)")
                        case .empty:
                            text = L.peerInfo.reactionsDisabled
                        }
                    } else {
                        text = L.peerInfo.reactionsAll
                    }
                    
                    
                    if canChangeInfo {
                        actionBlock.append(.reactions(section: GroupInfoSection.type.rawValue, text: text, allowedReactions: cachedGroupData?.reactionSettings.knownValue?.allowedReactions, availableReactions: availableReactions, viewType: .singleItem))
                    }
                    if group.hasPermission(.manageWelcomeMessages) {
                        actionBlock.append(.welcomeMessages(section: GroupInfoSection.type.rawValue, enabled: cachedGroupData?.flags.contains(.hasWelcomeMessages) == true, viewType: .singleItem))
                    }
                    
                default:
                    break
                }

                if hasAccess {
                    let permissionList = internal_allPossibleGroupPermissionList
                    var activePermissionCount: Int?
                    if let defaultBannedRights = group.defaultBannedRights {
                        var count = 0
                        for (right, _) in permissionList {
                            if !defaultBannedRights.flags.contains(right) {
                                count += 1
                            }
                        }
                        activePermissionCount = count
                    }
                    
                    actionBlock.append(.inviteLinks(section: GroupInfoSection.type.rawValue, count: inviteLinksCount, viewType: .firstItem))
                    
                    
                    
                    if joinRequestsCount > 0 {
                        actionBlock.append(.requests(section: GroupInfoSection.type.rawValue, count: joinRequestsCount, viewType: .singleItem))
                    }

                    actionBlock.append(.permissions(section: GroupInfoSection.type.rawValue, count: activePermissionCount.flatMap({ "\($0 - 2)/\(permissionList.count - 2)" }) ?? "", viewType: .singleItem))
                    actionBlock.append(.administrators(section: GroupInfoSection.type.rawValue, count: "", viewType: .singleItem))
                    
                    
                    if access.isCreator, let cachedData = view.cachedData as? CachedGroupData {
                        
                        var minParticipants = 200
                        if let data = arguments.context.appConfiguration.data, let value = data["forum_upgrade_participants_min"] as? Double {
                            minParticipants = Int(value)
                        }
                        var topicsLimitedReason: TopicsLimitedReason?
                        let count = cachedData.participants?.participants.count ?? 0
                        if count < minParticipants {
                            topicsLimitedReason = .participants(minParticipants)
                        }
                        actionBlock.append(.toggleForum(section: GroupInfoSection.type.rawValue, enabled: false, convert: true, limit: topicsLimitedReason, viewType: .singleItem))
                    }
                    
                }
                
                applyBlock(actionBlock)
                
                if access.isCreator {
                    entries.append(.forumInfo(section: GroupInfoSection.type.rawValue, text: L.peerInfo.forumInfo, viewType: .textBottomItem))
                }

            } else if let channel = peerInfoMainPeer(view, context: arguments.context) as? TelegramChannel, let cachedChannelData = view.cachedData as? CachedChannelData {
                
                var actionBlock:[GroupInfoEntry<Context>] = []
                
                if access.isCreator {
                    actionBlock.append(.groupTypeSetup(section: GroupInfoSection.type.rawValue, isPublic: group.addressName != nil, viewType: .singleItem))
                }
                
                if access.canEditGroupInfo {
                                        
                    let text: String
                    if let allowed = cachedChannelData.reactionSettings.knownValue?.allowedReactions, let availableReactions = availableReactions {
                        switch allowed {
                        case .all:
                            text = L.peerInfo.reactionsAll
                        case let .limited(count):
                            text = L.peerInfo.reactionsPart("\(count.count)", "\(availableReactions.enabled.count)")
                        case .empty:
                            text = L.peerInfo.reactionsDisabled
                        }
                    } else {
                        text = L.peerInfo.reactionsAll
                    }
                    actionBlock.append(.color(section: GroupInfoSection.type.rawValue, peer: PeerEquatable(peer: channel), viewType: .singleItem))

                    actionBlock.append(.reactions(section: GroupInfoSection.type.rawValue, text: text, allowedReactions: cachedChannelData.reactionSettings.knownValue?.allowedReactions, availableReactions: availableReactions, viewType: .singleItem))
                }
                if channel.hasPermission(.manageWelcomeMessages) {
                    actionBlock.append(.welcomeMessages(section: GroupInfoSection.type.rawValue, enabled: cachedChannelData.flags.contains(.hasWelcomeMessages), viewType: .singleItem))
                }
                

                if (channel.adminRights != nil || channel.flags.contains(.isCreator)), let linkedDiscussionPeerId = cachedChannelData.linkedDiscussionPeerId.peerId, let peer = view.peers[linkedDiscussionPeerId] {
                    actionBlock.append(.linkedChannel(section: GroupInfoSection.type.rawValue, channel: peer, subscribers: cachedChannelData.participantsSummary.memberCount, viewType: .singleItem))
                } else if channel.hasPermission(.banMembers) {
                    if !access.isPublic {
                        actionBlock.append(.preHistory(section: GroupInfoSection.type.rawValue, enabled: cachedChannelData.flags.contains(.preHistoryEnabled), viewType: .singleItem))
                    }
                }

                if cachedChannelData.flags.contains(.canSetStickerSet) && access.canEditGroupInfo {
                    actionBlock.append(.groupStickerset(section: GroupInfoSection.type.rawValue, packName: cachedChannelData.stickerPack?.title ?? "", viewType: .singleItem))
                }
                var minParticipants = 200
                if let data = arguments.context.appConfiguration.data, let value = data["forum_upgrade_participants_min"] as? Double {
                    minParticipants = Int(value)
                }

                var canSetupTopics = false
                var topicsLimitedReason: TopicsLimitedReason?
                if channel.flags.contains(.isForum) {
                    canSetupTopics = true
                } else if case let .known(value) = cachedChannelData.linkedDiscussionPeerId, value != nil {
                    canSetupTopics = true
                    topicsLimitedReason = .discussion
                } else if let memberCount = cachedChannelData.participantsSummary.memberCount {
                    canSetupTopics = true
                    if Int(memberCount) < minParticipants {
                        topicsLimitedReason = .participants(minParticipants)
                    }
                }

                
                if access.isCreator, canSetupTopics {
                    actionBlock.append(.toggleForum(section: GroupInfoSection.type.rawValue, enabled: TelegramUtilsHooks.shared.peerIsForum(channel), convert: false, limit: topicsLimitedReason, viewType: .singleItem))
                }
                applyBlock(actionBlock)
                
                if access.isCreator, canSetupTopics {
                    entries.append(.forumInfo(section: GroupInfoSection.type.rawValue, text: L.peerInfo.forumInfo, viewType: .textBottomItem))
                }
                
                var canViewAdminsAndBanned = false
                if let channel = peerInfoMainPeer(view, context: arguments.context) as? TelegramChannel {
                    if let _ = channel.adminRights {
                        canViewAdminsAndBanned = true
                    } else if channel.flags.contains(.isCreator) {
                        canViewAdminsAndBanned = true
                    }
                }
                
                if canViewAdminsAndBanned {
                    var block: [GroupInfoEntry<Context>] = []
                    var activePermissionCount: Int?
                    
                    let permissionList = internal_allPossibleGroupPermissionList
                    if let defaultBannedRights = channel.defaultBannedRights {
                        var count = 0
                        for (right, _) in permissionList {
                            if !defaultBannedRights.flags.contains(right) {
                                count += 1
                            }
                        }
                        activePermissionCount = count
                    }
                    
                    if !channel.flags.contains(.isGigagroup) {
                        if access.canEditMembers {
                            block.append(.members(section: GroupInfoSection.admin.rawValue, count: cachedChannelData.participantsSummary.memberCount ?? 0, viewType: .singleItem))
                        }
                    }
                                        
                    if (access.isCreator || access.canCreateInviteLink) {
                        block.append(.inviteLinks(section: GroupInfoSection.admin.rawValue, count: inviteLinksCount, viewType: .singleItem))
                        if joinRequestsCount > 0 {
                            block.append(.requests(section: GroupInfoSection.admin.rawValue, count: joinRequestsCount, viewType: .singleItem))
                        }
                    }
                    

                    if !channel.flags.contains(.isGigagroup) {
                        if access.canEditMembers {
                            block.append(.permissions(section: GroupInfoSection.admin.rawValue, count: activePermissionCount.flatMap({ "\(max(0, $0 - 2))/\(permissionList.count - 2)" }) ?? "", viewType: .singleItem))
                        }
                    } else {
                        block.append(.blocked(section: GroupInfoSection.admin.rawValue, count: cachedChannelData.participantsSummary.kickedCount, viewType: .singleItem))
                    }
                    block.append(.administrators(section: GroupInfoSection.admin.rawValue, count: cachedChannelData.participantsSummary.adminCount.flatMap { "\($0)" } ?? "", viewType: .lastItem))
                    
                    block.append(.recentActions(section: GroupInfoSection.admin.rawValue, viewType: .singleItem))

                    
                    applyBlock(block)

                }

                if channel.linkedCommunityId == nil, (channel.adminRights != nil || channel.flags.contains(.isCreator)) {
                    entries.append(.addToCommunity(section: GroupInfoSection.members.rawValue, viewType: .singleItem))
                }
            }

        } else {
            
            applyBlock(infoBlock)
            
            
            
            var aboutBlock:[GroupInfoEntry<Context>] = []
            
            if group.isScam {
                aboutBlock.append(GroupInfoEntry<Context>.scam(section: GroupInfoSection.desc.rawValue, title: L.peerInfo.scam, text: L.groupInfo.scamWarning, viewType: .singleItem))
            } else if group.isFake {
                aboutBlock.append(GroupInfoEntry<Context>.scam(section: GroupInfoSection.desc.rawValue, title: L.peerInfo.fake, text: L.groupInfo.fakeWarning, viewType: .singleItem))
            }
            
            if let cachedChannelData = view.cachedData as? CachedChannelData {
                if let about = cachedChannelData.about, !about.isEmpty, !group.isScam && !group.isFake {
                    aboutBlock.append(GroupInfoEntry<Context>.about(section: GroupInfoSection.desc.rawValue, text: about, viewType: .singleItem))
                }
            }
            
            if let cachedGroupData = view.cachedData as? CachedGroupData {
                if let about = cachedGroupData.about, !about.isEmpty, !group.isScam {
                    aboutBlock.append(GroupInfoEntry<Context>.about(section: GroupInfoSection.desc.rawValue, text: about, viewType: .singleItem))
                }
            }
            var usernames:[UserInfoAddress] = group.usernames.filter { $0.isActive }.map {
                .init(username: $0.username)
            }
            if usernames.isEmpty, let address = group.addressName {
                usernames.append(.init(username: address))
            }
            if !usernames.isEmpty {
                aboutBlock.append(GroupInfoEntry<Context>.addressName(section: GroupInfoSection.desc.rawValue, name: usernames, viewType: .singleItem))
            }
            if FastSettings.canViewPeerId {
                aboutBlock.append(GroupInfoEntry<Context>.peerId(section: GroupInfoSection.desc.rawValue, value: "\(group.id.id._internalGetInt64Value())", viewType: .singleItem))
            }

            loomBlock = applyBlock(aboutBlock)

            if let channel = peerInfoMainPeer(view, context: arguments.context) as? TelegramChannel, let communityId = channel.linkedCommunityId {
                var communityBlock: [GroupInfoEntry<Context>] = []
                communityBlock.append(.community(section: GroupInfoSection.type.rawValue, communityId: communityId, viewType: .singleItem))
                if channel.adminRights != nil || channel.flags.contains(.isCreator) {
                    communityBlock.append(.removeFromCommunity(section: GroupInfoSection.type.rawValue, communityId: communityId, viewType: .singleItem))
                }
                applyBlock(communityBlock)
            }
            
            if group.isVerified || (view.cachedData as? CachedChannelData)?.verification != nil {
                entries.append(GroupInfoEntry<Context>.verifiedInfo(sectionId: GroupInfoSection.desc.rawValue, value: (view.cachedData as? CachedChannelData)?.verification, viewType: .textBottomItem))
            }
            
            if let cachedData = (view.cachedData as? CachedChannelData), cachedData.flags.contains(.canViewStarsRevenue) {
                if let stars = revenueState?.stats?.balances.availableBalance.fullyFormatted {
                    entries.append(.balance(section: GroupInfoSection.action.rawValue, stars: stars, canSeeStars: cachedData.flags.contains(.canViewStarsRevenue), viewType: .singleItem))
                }
            }
            


        }
                
        var destructBlock:[GroupInfoEntry<Context>] = []

        if let channel = peerInfoMainPeer(view, context: arguments.context) as? TelegramChannel {
            if case .member = channel.participationStatus {
                if state.editingState != nil, access.isCreator {
                    destructBlock.append(GroupInfoEntry<Context>.leave(section: GroupInfoSection.destruct.rawValue, text: L.peerInfo.deleteGroup, viewType: .singleItem))
                }
            }
        }

        applyBlock(destructBlock)

        if mediaTabsData.loaded && !mediaTabsData.collections.isEmpty, let controller = arguments.mediaController() {
            entries.append(.media(section: GroupInfoSection.media.rawValue, controller: PeerMediaControllerHandle(controller), isVisible: state.editingState == nil, viewType: .singleItem))
        }
        
        var items:[GroupInfoEntry<Context>] = []
        var sectionId:Int = 0
        for (i, entry) in entries.enumerated() {
            if entry.sectionId != sectionId, i != 0 {
                if case .media(_, _, true, _) = entry {
                } else {
                    items.append(.section(sectionId))
                }
                sectionId = entry.sectionId
            }
            items.append(entry)
        }
        
        entries = items
        
    }
    
    
    let sorted: [PeerInfoEntry] = entries.sorted(by: { p1, p2 -> Bool in
        return p1.isOrderedBefore(p2)
    })
    return PeerInfoLoomRowsEntry.replaceProfileSections(in: sorted, infoBlock: loomBlock, infoBlockId: -2, descriptionSectionId: GroupInfoSection.desc.rawValue, arguments: arguments, sectionId: {
        if case .section = $0 { return nil }
        return $0.sectionId
    }, supports: { PeerInfoLoomRowsEntry.supports($0, kinds: .all) })
}

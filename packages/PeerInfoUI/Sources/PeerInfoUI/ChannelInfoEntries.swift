import ImageDecodeXPC
import HiddenChats
import Cocoa
import Postbox
import TelegramCore
import HostedRows
import TGUIKit
import SwiftSignalKit
import InAppSettings
import AlertsUI
import AvatarEditorUI
import BoostUI
import ChatUI
import FilePanels
import InputDataUI
import LocalAnimations
import Localization
import ReportUI
import ShareUI
import StarsUI
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import AppAnalytics

struct ChannelInfoEditingState: Equatable {
    let editingName: String?
    let editingDescriptionText: String
    
    init(editingName:String? = nil, editingDescriptionText:String = "") {
        self.editingName = editingName
        self.editingDescriptionText = editingDescriptionText
    }
    
    func withUpdatedEditingDescriptionText(_ editingDescriptionText: String) -> ChannelInfoEditingState {
        return ChannelInfoEditingState(editingName: self.editingName, editingDescriptionText: editingDescriptionText)
    }
    
    static func ==(lhs: ChannelInfoEditingState, rhs: ChannelInfoEditingState) -> Bool {
        if lhs.editingName != rhs.editingName {
            return false
        }
        if lhs.editingDescriptionText != rhs.editingDescriptionText {
            return false
        }
        return true
    }
}


class ChannelInfoState: PeerInfoState {
    
    let editingState: ChannelInfoEditingState?
    let savingData: Bool
    let updatingPhotoState:PeerInfoUpdatingPhotoState?
    
    init(editingState: ChannelInfoEditingState?, savingData: Bool, updatingPhotoState: PeerInfoUpdatingPhotoState?) {
        self.editingState = editingState
        self.savingData = savingData
        self.updatingPhotoState = updatingPhotoState
    }
    
    override init() {
        self.editingState = nil
        self.savingData = false
        self.updatingPhotoState = nil
    }
    
    func isEqual(to: PeerInfoState) -> Bool {
        if let to = to as? ChannelInfoState {
            return self == to
        }
        return false
    }
    
    static func ==(lhs: ChannelInfoState, rhs: ChannelInfoState) -> Bool {
        if lhs.editingState != rhs.editingState {
            return false
        }
        if lhs.savingData != rhs.savingData {
            return false
        }
        
        return lhs.updatingPhotoState == rhs.updatingPhotoState
        

    }
    
    func withUpdatedEditingState(_ editingState: ChannelInfoEditingState?) -> ChannelInfoState {
        return ChannelInfoState(editingState: editingState, savingData: self.savingData, updatingPhotoState: self.updatingPhotoState)
    }
    
    func withUpdatedSavingData(_ savingData: Bool) -> ChannelInfoState {
        return ChannelInfoState(editingState: self.editingState, savingData: savingData, updatingPhotoState: self.updatingPhotoState)
    }
    
    func withUpdatedUpdatingPhotoState(_ f: (PeerInfoUpdatingPhotoState?) -> PeerInfoUpdatingPhotoState?) -> ChannelInfoState {
        return ChannelInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: f(self.updatingPhotoState))
    }
    func withoutUpdatingPhotoState() -> ChannelInfoState {
        return ChannelInfoState(editingState: self.editingState, savingData: self.savingData, updatingPhotoState: nil)
    }
}

private func valuesRequiringUpdate(state: ChannelInfoState, view: PeerView) -> (title: String?, description: String?) {
    if let peer = view.peers[view.peerId] as? TelegramChannel {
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

class ChannelInfoArguments<Context: AccountContextProtocol> : PeerInfoArguments<Context> {
    
    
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
    
    
    
    private let updatePeerNameDisposable = MetaDisposable()
    private let updatePhotoDisposable = MetaDisposable()
    private let visibilitySetupDisposable = MetaDisposable()
    func updateState(refreshRows: Bool = true, _ f: (ChannelInfoState) -> ChannelInfoState) -> Void {
        updateInfoState(refreshRows: refreshRows) { state -> PeerInfoState in
            return f(state as! ChannelInfoState)
        }
    }
    
    override func dismissEdition() {
        updateState { state in
            return state.withUpdatedSavingData(false).withUpdatedEditingState(nil)
        }
    }
    
    override func updateEditable(_ editable:Bool, peerView:PeerView, controller: PeerInfoController<Context>) -> Bool {
        
        let context = self.context
        let peerId = self.peerId
        let updateState:((ChannelInfoState)->ChannelInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        if editable {
            let ownsDraft = ownedLoomEditSession != nil
            if let peer = peerViewMainPeer(peerView), let cachedData = peerView.cachedData as? CachedChannelData {
                updateState { state -> ChannelInfoState in
                    let state = ownsDraft ? state.withUpdatedSavingData(false) : state
                    return state.withUpdatedEditingState(ChannelInfoEditingState(editingName: peer.displayTitle, editingDescriptionText: cachedData.about ?? ""))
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
                    |> `catch` { _ in return .complete() }
            } else {
                updateTitle = .complete()
            }
            
            let updateDescription: Signal<Void, NoError>
            if let descriptionValue = updateValues.description {
                updateDescription = context.engine.peers.updatePeerDescription(peerId: peerId, description: descriptionValue.isEmpty ? nil : descriptionValue)
                    |> `catch` { _ in return .complete() }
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
    
    func giftPremium() {
        if let gifting = GiftingController(context: context, peerId: self.peerId, isBirthday: false, starGiftsContext: getStarGiftsContext?()) {
            showModal(with: gifting, for: context.window)
        }
    }
    
    func visibilitySetup() {
        manageStep?(.changeType)
        guard let setup = AppActions.perform(.peerInfoMakeChannelVisibilityController, context, (peerId, true, nil)) ?? nil else { return }
        visibilitySetupDisposable.set((setup.onComplete |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.pullNavigation()?.back()
        }))
        pushViewController(setup.controller)
    }
    func openInviteLinks() {
        manageStep?(.openInviteLinks)
        var native: [String: Any] = ["peerId": peerId, "isChannel": true]
        if let raw = linksManager.raw {
            native["manager"] = raw
        }
        if let controller = LoomScreens.controller("invite.links", context: context, native: native) {
            pushViewController(controller)
        }
    }
    func openPostSuggestions() {
        if let controller = LoomScreens.controller("channel.suggestpost", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) {
            pushViewController(controller)
        }
    }
    
    func toggleAutoTranslate(value: Bool) {
        _ = context.engine.peers.toggleAutoTranslation(peerId: peerId, enabled: value).start()
    }
    
    func openBoostInfo() {
        
        let context = self.context
        let targetLevel = (AppActions.perform(.peerInfoPremiumConfiguration, context) ?? PeerInfoPlaceholderPremiumConfiguration()).minChannelAutotranslationLevel

        
        let signal: Signal<(Peer, ChannelBoostStatus?, MyBoostStatus?)?, NoError> = context.account.postbox.loadedPeerWithId(peerId) |> mapToSignal { value in
            return combineLatest(context.engine.peers.getChannelBoostStatus(peerId: value.id), context.engine.peers.getMyBoostStatus()) |> map {
                (value, $0, $1)
            }
        }
        _ = showModalProgress(signal: signal, for: context.window).start(next: { value in
            if let value = value, let boosts = value.1 {
                if let controller = BoostChannelModalController(context: context, peer: value.0, boosts: boosts, myStatus: value.2, infoOnly: true, source: .autotranslation(targetLevel)) {
                    showModal(with: controller, for: context.window)
                }
            } else {
                alert(for: context.window, info: L.unscoped.unknownError)
            }
        })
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
    func openReactions(allowedReactions: PeerAllowedReactions?, availableReactions: AvailableReactions?, reactionsCount: Int32?, starsAllowed: Bool?) {
        manageStep?(.openReactions)
        if let availableReactions = availableReactions {
            AppActions.perform(.peerInfoShowChannelReactions, context, (peerId, allowedReactions, availableReactions, reactionsCount, starsAllowed))
        }
    }

    func members() -> Void {
        manageStep?(.openMembers)
        if let controller = LoomScreens.controller("peer.members", context: context, native: ["peerId": peerId]) { pushViewController(controller) }
    }
    
    func admins() -> Void {
        manageStep?(.openAdmins)
        if let controller = LoomScreens.controller("channel.admins", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) {
            pushViewController(controller)
        }
    }
    func updateChannelPhoto(_ custom: NSImage?, control: Control?) {
        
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
                                selectVideoAvatar(context: context, path: path, localize: L.videoAvatar.chooseDescChannel, signal: { signal in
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
                                selectVideoAvatar(context: context, path: path, localize: L.videoAvatar.chooseDescChannel, signal: { signal in
                                    updateVideo(signal)
                                })
                            }
                        }
                    }
                })
            }
        }
    }
    
    func updateVideo(_ signal:Signal<VideoAvatarGeneratorState, NoError>) -> Void {
        manageStep?(.changePhoto)
        
        let updateState:((ChannelInfoState)->ChannelInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        let cancel = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            updateState { state -> ChannelInfoState in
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
                    updateState { (state) -> ChannelInfoState in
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
            updateState { state -> ChannelInfoState in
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
            updateState { (state) -> ChannelInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }, completed: {
            updateState { (state) -> ChannelInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }))
        
        
    }
    
    func updatePhoto(_ path:String) -> Void {
        manageStep?(.changePhoto)
        
        let updateState:((ChannelInfoState)->ChannelInfoState)->Void = { [weak self] f in
            self?.updateState(f)
        }
        
        let cancel = { [weak self] in
            self?.updatePhotoDisposable.set(nil)
            updateState { state -> ChannelInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }
        
        let context = self.context
        let peerId = self.peerId

        let updateSignal = isolatedImageSignal(URL(fileURLWithPath: path)) |> beforeNext { image in
            
            updateState { (state) -> ChannelInfoState in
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
            updateState { state -> ChannelInfoState in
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
            updateState { (state) -> ChannelInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }, completed: { 
            updateState { (state) -> ChannelInfoState in
                return state.withoutUpdatingPhotoState()
            }
        }))
        

    }
    
    func stats(_ datacenterId: Int32, monetization: Bool, stars: Bool) {
        let origin = captureAnalyticsContext()
        let lifetime = origin.beginPresentation()
        defer { lifetime.end() }
        if datacenterId == 0 {
            guard let controller = LoomScreens.controller("channel.booststats", context: context, native: ["peerId": peerId]) else { return }
            if let current = controller.analyticsContext, current.isExcluded || current.scope?.isValid != true {
                controller.analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: current)
            } else {
                controller.analyticsContext = origin
            }
            self.pushViewController(controller)
        } else {
            if let controller = LoomScreens.controller(
                "stats.sections",
                context: context,
                native: [
                    "peerId": peerId,
                    "isChannel": true,
                    "monetization": monetization,
                    "stars": stars && !monetization,
                    "analyticsContext": origin,
                ]
            ) {
                self.pushViewController(controller)
            }
        }
    }
    
    func share() {
        let peer = context.account.postbox.peerView(id: peerId) |> take(1) |> deliverOnMainQueue
        let context = self.context
        
        _ = peer.start(next: { peerView in
            if let peer = peerViewMainPeer(peerView) {
                var link: String = context.meUrlPrefix + "c/\(peer.id.id)"
                if let address = peer.addressName, !address.isEmpty {
                    link = context.meUrlPrefix + "\(address)"
                } else if let cachedData = peerView.cachedData as? CachedChannelData, case let .link(exportedLink, _, _, _, _, _, _, _, _, _, _, _, _)? = cachedData.exportedInvitation {
                    link = exportedLink
                }
                if let modal = ShareModalController(ShareLinkObject(context, link: link)) {
                    showModal(with: modal, for: context.window)
                }
            }
           
        })
        
    }
    
    func report() -> Void {
        let context = self.context
        let peerId = self.peerId
        
        guard let peer = peer else {
            return
        }
        
        reportComplicated(context: context, subject: .peer(peerId), title: L.report.complicatedPeerTitle(peer.displayTitle))

//        let report = reportReasonSelector(context: context) |> map { value -> (ChatController?, ReportReasonValue) in
//            switch value.reason {
//            case .fake:
//                return (nil, value)
//            default:
//                return (ChatController(context: context, chatLocation: .peer(peerId), initialAction: .selectToReport(reason: value)), value)
//            }
//        } |> deliverOnMainQueue
//
//        reportPeerDisposable.set(report.start(next: { [weak self] controller, value in
//            if let controller = controller {
//                self?.pullNavigation()?.push(controller)
//            } else {
//                showModal(with: ReportDetailsController(context: context, reason: value, updated: { value in
//                    _ = showModalProgress(signal: context.engine.peers.reportPeer(peerId: peerId, reason: value.reason, message: value.comment), for: context.window).start(completed: {
//                        showModalText(for: context.window, text: strings().peerInfoChannelReported)
//                    })
//                }), for: context.window)
//            }
//        }))
    }
    
    func join_channel() {
        let context = self.context
        let peerId = self.peerId
        if HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(peerId) {
            _ = HiddenChatsContext.context(for: context.account).releaseFromMain(peerId).start()
            _ = (context.account.postbox.transaction { $0.getPeer(peerId) } |> deliverOnMainQueue).start(next: { [weak self] peer in
                if let channel = peer as? TelegramChannel, channel.participationStatus != .member {
                    joinChannel(context: context, peerId: peerId)
                }
                self?.pushViewController(ChatController(context: context, chatLocation: .peer(peerId)))
            })
            return
        }
        joinChannel(context: context, peerId: peerId)
        pushViewController(ChatController(context: context, chatLocation: .peer(peerId)))
    }
    
    func open_channel() {
        pushViewController(ChatController(context: context, chatLocation: .peer(peerId)))
    }
    
    func open_chat(_ peerId: PeerId) {
        pushViewController(ChatController(context: context, chatLocation: .peer(peerId)))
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
    
    func updateEditingName(_ name: String, refreshRows: Bool = true) -> Void {
        guard !isLoomEditSaving else { return }
        manageStep?(.changeTitle)
        updateState(refreshRows: refreshRows) { state in
            if let editingState = state.editingState {
                return state.withUpdatedEditingState(ChannelInfoEditingState(editingName: name, editingDescriptionText: editingState.editingDescriptionText))
            } else {
                return state
            }
        }
    }

    
    deinit {
        updatePeerNameDisposable.dispose()
        updatePhotoDisposable.dispose()
        visibilitySetupDisposable.dispose()
    }
}

enum ChannelInfoEntry<Context: AccountContextProtocol>: PeerInfoEntry {
    case info(sectionId: ChannelInfoSection, peerView: PeerView, editable:Bool, updatingPhotoState:PeerInfoUpdatingPhotoState?, stories: PeerExpiringStoryListContext.State?, mutedByDefault: Bool, viewType: PeerInfoViewType)
    case scam(sectionId: ChannelInfoSection, title: String, text: String, viewType: PeerInfoViewType)
    case about(sectionId: ChannelInfoSection, text: String, viewType: PeerInfoViewType)
    case userName(sectionId: ChannelInfoSection, value: [UserInfoAddress], viewType: PeerInfoViewType)
    case peerId(sectionId: ChannelInfoSection, value: String, viewType: PeerInfoViewType)
    case setTitle(sectionId: ChannelInfoSection, text: String, viewType: PeerInfoViewType)
    case admins(sectionId: ChannelInfoSection, count:Int32?, viewType: PeerInfoViewType)
    case recent(sectionId: ChannelInfoSection, viewType: PeerInfoViewType)
    case blocked(sectionId: ChannelInfoSection, count:Int32?, viewType: PeerInfoViewType)
    case members(sectionId: ChannelInfoSection, count:Int32?, viewType: PeerInfoViewType)
    case link(sectionId: ChannelInfoSection, addressName:String, viewType: PeerInfoViewType)
    case inviteLinks(section: ChannelInfoSection, count: Int32, viewType: PeerInfoViewType)
    case requests(section: ChannelInfoSection, count: Int32, viewType: PeerInfoViewType)
    case reactions(section: ChannelInfoSection, text: String, allowedReactions: PeerAllowedReactions?, availableReactions: AvailableReactions?, reactionsCount: Int32?, starsAllowed: Bool?, viewType: PeerInfoViewType)
    case welcomeMessages(section: ChannelInfoSection, enabled: Bool, viewType: PeerInfoViewType)
    case color(section: ChannelInfoSection, peer: PeerEquatable, viewType: PeerInfoViewType)
    case postSuggestion(section: ChannelInfoSection, enabled: Bool, amount: StarsAmount?, viewType: PeerInfoViewType)
    case autotranslate(section: ChannelInfoSection, peer: PeerEquatable, enabled: Bool, viewType: PeerInfoViewType)
    case stats(section: ChannelInfoSection, datacenterId: Int32, monetization: Bool, stars: Bool, viewType: PeerInfoViewType)
    case balance(section: ChannelInfoSection, ton: String?, stars: String?, canSeeTon: Bool, canSeeStars: Bool, viewType: PeerInfoViewType)
    case discussion(sectionId: ChannelInfoSection, group: Peer?, participantsCount: Int32?, viewType: PeerInfoViewType)
    case discussionDesc(sectionId: ChannelInfoSection, viewType: PeerInfoViewType)
    case aboutInput(sectionId: ChannelInfoSection, description:String, viewType: PeerInfoViewType)
    case aboutDesc(sectionId: ChannelInfoSection, viewType: PeerInfoViewType)
    case verifiedInfo(sectionId: ChannelInfoSection, value: PeerVerification?, viewType: PeerInfoViewType)

    case leave(sectionId: ChannelInfoSection, isCreator: Bool, viewType: PeerInfoViewType)
    
    case media(sectionId: ChannelInfoSection, controller: PeerMediaControllerHandle, isVisible: Bool, viewType: PeerInfoViewType)
    case section(Int)
    
    func withUpdatedViewType(_ viewType: PeerInfoViewType) -> ChannelInfoEntry {
        switch self {
        case let .info(sectionId, peerView, editable, updatingPhotoState, stories, mutedByDefault, _): return .info(sectionId: sectionId, peerView: peerView, editable: editable, updatingPhotoState: updatingPhotoState, stories: stories, mutedByDefault: mutedByDefault, viewType: viewType)
        case let .scam(sectionId, title, text, _): return .scam(sectionId: sectionId, title: title, text: text, viewType: viewType)
        case let .about(sectionId, text, _): return .about(sectionId: sectionId, text: text, viewType: viewType)
        case let .userName(sectionId, value, _): return .userName(sectionId: sectionId, value: value, viewType: viewType)
        case let .peerId(sectionId, value, _): return .peerId(sectionId: sectionId, value: value, viewType: viewType)
        case let .setTitle(sectionId, text, _): return .setTitle(sectionId: sectionId, text: text, viewType: viewType)
        case let .admins(sectionId, count, _): return .admins(sectionId: sectionId, count: count, viewType: viewType)
        case let .recent(sectionId, _): return .recent(sectionId: sectionId, viewType: viewType)
        case let .blocked(sectionId, count, _): return .blocked(sectionId: sectionId, count: count, viewType: viewType)
        case let .members(sectionId, count, _): return .members(sectionId: sectionId, count: count, viewType: viewType)
        case let .link(sectionId, addressName, _): return .link(sectionId: sectionId, addressName: addressName, viewType: viewType)
        case let .inviteLinks(section, count, _): return .inviteLinks(section: section, count: count, viewType: viewType)
        case let .requests(section, count, _): return .requests(section: section, count: count, viewType: viewType)
        case let .discussion(sectionId, group, participantsCount, _): return .discussion(sectionId: sectionId, group: group, participantsCount: participantsCount, viewType: viewType)
        case let .reactions(section, text, allowedReactions, availableReactions, reactionsCount, starsAllowed, _): return .reactions(section: section, text: text, allowedReactions: allowedReactions, availableReactions: availableReactions, reactionsCount: reactionsCount, starsAllowed: starsAllowed, viewType: viewType)
        case let .welcomeMessages(section, enabled, _): return .welcomeMessages(section: section, enabled: enabled, viewType: viewType)
        case let .color(section, peer, _): return .color(section: section, peer: peer, viewType: viewType)
        case let .postSuggestion(section, enabled, amount, _): return .postSuggestion(section: section, enabled: enabled, amount: amount, viewType: viewType)
        case let .autotranslate(section, peer, enabled, _): return .autotranslate(section: section, peer: peer, enabled: enabled, viewType: viewType)
        case let .stats(section, datacenterId, monetization, stars, _): return .stats(section: section, datacenterId: datacenterId, monetization: monetization, stars: stars, viewType: viewType)
        case let .balance(section, ton, stars, canSeeTon, canSeeStars, _): return .balance(section: section, ton: ton, stars: stars, canSeeTon: canSeeTon, canSeeStars: canSeeStars, viewType: viewType)
        case let .discussionDesc(sectionId, _): return .discussionDesc(sectionId: sectionId, viewType: viewType)
        case let .aboutInput(sectionId, description, _): return .aboutInput(sectionId: sectionId, description: description, viewType: viewType)
        case let .verifiedInfo(sectionId, verification, _): return .verifiedInfo(sectionId: sectionId, value: verification, viewType: viewType)
        case let .aboutDesc(sectionId, _): return .aboutDesc(sectionId: sectionId, viewType: viewType)
        case let .leave(sectionId, isCreator, _): return .leave(sectionId: sectionId, isCreator: isCreator, viewType: viewType)
        case let .media(sectionId, controller, isVisible, _): return .media(sectionId: sectionId, controller: controller, isVisible: isVisible, viewType: viewType)
        case .section: return self
        }
    }
    
    var stableId: PeerInfoEntryStableId {
        return IntPeerInfoEntryStableId(value: self.stableIndex)
    }
    
    func isEqual(to: PeerInfoEntry) -> Bool {
        guard let entry = to as? ChannelInfoEntry else {
            return false
        }
        switch self {
        case let .info(sectionId, lhsPeerView, editable, updatingPhotoState, stories, mutedByDefault, viewType):
            switch entry {
            case .info(sectionId, let rhsPeerView, editable, updatingPhotoState, stories, mutedByDefault, viewType):
                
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
                } else if (lhsPeer != nil) != (rhsPeer != nil) {
                    return false
                }
                
                if let lhsNotificationSettings = lhsNotificationSettings, let rhsNotificationSettings = rhsNotificationSettings {
                    if !lhsNotificationSettings.isEqual(to: rhsNotificationSettings) {
                        return false
                    }
                } else if (lhsNotificationSettings != nil) != (rhsNotificationSettings != nil) {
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
        case  let .scam(sectionId, title, text, viewType):
            switch entry {
            case .scam(sectionId, title, text, viewType):
                return true
            default:
                return false
            }
        case  let .about(sectionId, text, viewType):
            switch entry {
            case .about(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .userName(sectionId, value, viewType):
            switch entry {
            case .userName(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .peerId(sectionId, value, viewType):
            switch entry {
            case .peerId(sectionId, value, viewType):
                return true
            default:
                return false
            }
        case let .setTitle(sectionId, text, viewType):
            switch entry {
            case .setTitle(sectionId, text, viewType):
                return true
            default:
                return false
            }
        case let .admins(sectionId, count, viewType):
            if case .admins(sectionId, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .recent(sectionId, viewType):
            if case .recent(sectionId, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .blocked(sectionId, count, viewType):
            if case .blocked(sectionId, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .members(sectionId, count, viewType):
            if case .members(sectionId, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .link(sectionId, addressName, viewType):
            if case .link(sectionId, addressName, viewType) = entry {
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
        case let .requests(sectionId, count, viewType):
            if case .requests(sectionId, count, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .discussion(sectionId, lhsGroup, participantsCount, viewType):
            if case .discussion(sectionId, let rhsGroup, participantsCount, viewType) = entry {
                if let lhsGroup = lhsGroup, let rhsGroup = rhsGroup {
                    return lhsGroup.isEqual(rhsGroup)
                } else if (lhsGroup != nil) != (rhsGroup != nil) {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .reactions(sectionId, text, allowedReactions, availableReactions, reactionsCount, starsAllowed, viewType):
            if case .reactions(sectionId, text, allowedReactions, availableReactions, reactionsCount, starsAllowed, viewType) = entry {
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
        case let .postSuggestion(sectionId, enabled, amount, viewType):
            if case .postSuggestion(sectionId, enabled, amount, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .autotranslate(sectionId, peer, enabled, viewType):
            if case .autotranslate(sectionId, peer, enabled, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .stats(sectionId, datacenterId, monetization, stars, viewType):
            if case .stats(sectionId, datacenterId, monetization, stars, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .balance(sectionId, ton, stars, canSeeTon, canSeeStars, viewType):
            if case .balance(sectionId, ton, stars, canSeeTon, canSeeStars, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .discussionDesc(sectionId, viewType):
            if case .discussionDesc(sectionId, viewType) = entry {
                return true
            } else {
                return false
            }
        case let .aboutInput(sectionId, text, viewType):
            if case .aboutInput(sectionId, text, viewType) = entry {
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
        case let .aboutDesc(sectionId, viewType):
            if case .aboutDesc(sectionId, viewType) = entry {
                return true
            } else {
                return false
            }

        case let .leave(sectionId, isCreator, viewType):
            switch entry {
            case .leave(sectionId, isCreator, viewType):
                return true
            default:
                return false
            }
        case let .section(lhsId):
            switch entry {
            case let .section(rhsId):
                return lhsId == rhsId
            default:
                return false
            }
        case let .media(sectionId, _, isVisible, viewType):
            switch entry {
            case .media(sectionId, _, isVisible, viewType):
                return true
            default:
                return false
            }
        }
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
        case .userName:
            return 4
        case .peerId:
            return 5
        case .admins:
            return 8
        case .balance:
            return 9
        case .members:
            return 10
        case .stats:
            return 11
        case .blocked:
            return 12
        case .recent:
            return 13
        case .link:
            return 14
        case .inviteLinks:
            return 15
        case .requests:
            return 16
        case .color:
            return 17
        case .postSuggestion:
            return 18
        case .autotranslate:
            return 19
        case .reactions:
            return 20
        case .discussion:
            return 22
        case .discussionDesc:
            return 23
        case .aboutInput:
            return 24
        case .aboutDesc:
            return 25
        case .verifiedInfo:
            return 26
        case .leave:
            return 28
        case .media:
            return 29
        case .welcomeMessages:
            return 21
        case let .section(id):
            return (id + 1) * 1000 - id
        }
    }
    
    fileprivate var sectionId: Int {
        switch self {
        case let .info(sectionId, _, _, _, _, _, _):
            return sectionId.rawValue
        case let .setTitle(sectionId, _, _):
            return sectionId.rawValue
        case let .scam(sectionId, _, _, _):
            return sectionId.rawValue
        case let .about(sectionId, _, _):
            return sectionId.rawValue
        case let .userName(sectionId, _, _):
            return sectionId.rawValue
        case let .peerId(sectionId, _, _):
            return sectionId.rawValue
        case let .admins(sectionId, _, _):
            return sectionId.rawValue
        case let .recent(sectionId, _):
            return sectionId.rawValue
        case let .blocked(sectionId, _, _):
            return sectionId.rawValue
        case let .members(sectionId, _, _):
            return sectionId.rawValue
        case let .link(sectionId, _, _):
            return sectionId.rawValue
        case let .inviteLinks(sectionId, _, _):
            return sectionId.rawValue
        case let .requests(sectionId, _, _):
            return sectionId.rawValue
        case let .discussion(sectionId, _, _, _):
            return sectionId.rawValue
        case let .reactions(sectionId, _, _, _, _, _, _):
            return sectionId.rawValue
        case let .welcomeMessages(sectionId, _, _):
            return sectionId.rawValue
        case let .color(sectionId, _, _):
            return sectionId.rawValue
        case let .postSuggestion(sectionId, _, _, _):
            return sectionId.rawValue
        case let .autotranslate(sectionId, _, _, _):
            return sectionId.rawValue
        case let .stats(sectionId, _, _, _, _):
            return sectionId.rawValue
        case let .balance(sectionId, _, _, _, _, _):
            return sectionId.rawValue
        case let .discussionDesc(sectionId, _):
            return sectionId.rawValue
        case let .aboutInput(sectionId, _, _):
            return sectionId.rawValue
        case let .verifiedInfo(sectionId, _, _):
            return sectionId.rawValue
        case let .aboutDesc(sectionId, _):
            return sectionId.rawValue
        case let .leave(sectionId, _, _):
            return sectionId.rawValue
        case let .media(sectionId, _, _, _):
            return sectionId.rawValue
        case let .section(sectionId):
            return sectionId
        }
    }
    
    private var sortIndex: Int {
        switch self {
        case let .info(sectionId, _, _, _, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .setTitle(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .scam(sectionId, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .about(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .userName(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .peerId(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .admins(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .recent(sectionId, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .blocked(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .members(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .link(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .inviteLinks(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .requests(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .discussion(sectionId, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .reactions(sectionId, _, _, _, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .welcomeMessages(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .color(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .postSuggestion(sectionId, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .autotranslate(sectionId, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .stats(sectionId, _, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .balance(sectionId, _, _, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .discussionDesc(sectionId, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .aboutInput(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .verifiedInfo(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .aboutDesc(sectionId, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .leave(sectionId, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .media(sectionId, _, _, _):
            return (sectionId.rawValue * 1000) + stableIndex
        case let .section(sectionId):
            return (sectionId + 1) * 1000 - sectionId
        }
    }
    
    func isOrderedBefore(_ entry: PeerInfoEntry) -> Bool {
        if let block = entry as? PeerInfoLoomRowsEntry, let first = block.rows.first {
            return isOrderedBefore(first)
        }
        guard let entry = entry as? ChannelInfoEntry else {
            return false
        }
        return self.sortIndex < entry.sortIndex
    }
    
    func item<C: AccountContextProtocol>(initialSize: NSSize, arguments: PeerInfoArguments<C>) -> HostedRowItem {
        let arguments = arguments as! ChannelInfoArguments<Context>
        let actionCardTheme: PeerInfoRowTheme? = (arguments.state as! ChannelInfoState).editingState == nil ? .init(cardLayout: PeerInfoCardAppearance.cardLayout) : nil
        switch self {
        case let .info(_, peerView, editable, updatingPhotoState, stories, mutedByDefault, viewType):
            return PeerInfoProfileHeader(initialSize, stableId: stableId.hashValue, context: arguments.context, arguments: arguments, peerView: peerView, threadData: nil, threadId: nil, stories: stories, viewType: viewType, editing: editable, updatingPhotoState: updatingPhotoState, updatePhoto: arguments.updateChannelPhoto, giftsContext: arguments.getStarGiftsContext?(), mutedByDefault: mutedByDefault)
        case let .scam(_, title, text, viewType):
            return TextAndLabelItem(initialSize, stableId:stableId.hashValue, label: title, copyMenuText: L.text.copy, labelColor: theme.colors.redUI, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks:false)
        case let .about(_, text, viewType):
            return TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.info, copyMenuText: L.text.copyLabelAbout, text:text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks:true, openInfo: { peerId, toChat, postId, _ in
                if toChat {
                    arguments.peerChat(peerId, postId: postId)
                } else {
                    arguments.peerInfo(peerId)
                }
            }, hashtag: { hashtag in
                arguments.context.bindings.globalSearch(hashtag, arguments.peerId, nil)
            }, canTranslate: true)
        case let .verifiedInfo(_, value, viewType):
            let attr = NSMutableAttributedString()
            
            let text: String
            if let value {
                text = "\(clown) \(value.description)"
            } else {
                text = clown + " " + L.peerInfo.verificationInfoChannel
            }
            
            attr.append(string: text, color: theme.colors.listGrayText, font: .normal(.text))
            if let value {
                InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: [.init(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: value.iconFileId))], isPremium: true)
            } else {
                attr.insertEmbedded(.embedded(name: "Icon_Verified_Telegram", color: theme.colors.grayIcon, resize: false), for: clown)
            }
            ChatHistoryLink.detectLinks(attr, type: [.Links], color: theme.colors.listGrayText)

            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: .attributed(attr), viewType: viewType)
        case let .userName(_, value, viewType):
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

            
            return  TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: L.peerInfo.sharelink, copyMenuText: L.text.copyLabelShareLink, labelColor: theme.colors.text, text: text, context: arguments.context, viewType: viewType, profileStyle: true, detectLinks: true, isTextSelectable: value.count > 1, callback: arguments.share, selectFullWord: true, _copyToClipboard: {
                arguments.copy(link)
            }, linkInteractions: interactions, qrCode: { control in
                arguments.openQrStudio(from: control)
            })
        case let .peerId(_, value, viewType):
            return  TextAndLabelItem(initialSize, stableId: stableId.hashValue, label: "PEER ID", copyMenuText: L.text.copyText, text: value, context: arguments.context, viewType: viewType, profileStyle: true, canCopy: true, _copyToClipboard: {
                arguments.copy(value)
            })
        case let .members(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.subscribers, icon: theme.icons.peerInfoMembers, type: .nextContext(count != nil && count! > 0 ? "\(count!)" : ""), viewType: viewType, action: arguments.members, customTheme: actionCardTheme)
        case let .admins(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.administrators, icon: theme.icons.peerInfoAdmins, type: .nextContext(count != nil && count! > 0 ? "\(count!)" : ""), viewType: viewType, action: arguments.admins, customTheme: actionCardTheme)
        case let .recent(_, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.recentActions, icon: theme.icons.peerInfoRecentActions, type: .next, viewType: viewType, action: arguments.eventLog, customTheme: actionCardTheme)
        case let .blocked(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.removedUsers, icon: theme.icons.profile_removed, type: .nextContext(count != nil && count! > 0 ? "\(count!)" : ""), viewType: viewType, action: arguments.blocked, customTheme: actionCardTheme)
        case let .link(_, addressName: addressName, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.channelType, icon: theme.icons.profile_channel_type, type: .context(addressName.isEmpty ? L.channel.`private` : L.channel.`public`), viewType: viewType, action: arguments.visibilitySetup)
        case let .inviteLinks(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.inviteLinks, icon: theme.icons.profile_links, type: .nextContext(count > 0 ? "\(count)" : ""), viewType: viewType, action: arguments.openInviteLinks)
        case let .requests(_, count, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.membersRequest, icon: theme.icons.profile_requests, type: .badge(count > 0 ? "\(count)" : "", theme.colors.redUI), viewType: viewType, action: arguments.openRequests)
        case let .discussion(_, group, _, viewType):
            let title: String
            if let group = group {
                if let address = group.addressName {
                    title = "@\(address)"
                } else {
                    title = group.displayTitle
                }
            } else {
                title = L.peerInfo.discussionAdd
            }
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.discussion, icon: theme.icons.profile_group_discussion, type: .nextContext(title), viewType: viewType, action: arguments.setupDiscussion)
        case let .discussionDesc(_, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: L.peerInfo.discussionDesc, viewType: viewType)
        case let .reactions(_, _, allowedReactions, availableReactions, reactionsCount, starsAllowed, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.reactions, icon: theme.icons.profile_reactions, type: .nextContext(""), viewType: viewType, action: {
                arguments.openReactions(allowedReactions: allowedReactions, availableReactions: availableReactions, reactionsCount: reactionsCount, starsAllowed: starsAllowed)
            })
        case let .welcomeMessages(_, enabled, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.welcomeMessage.title, icon: theme.icons.profile_group_welcome, type: .nextContext(enabled ? L.peerInfo.directMessagesOn : L.peerInfo.directMessagesOff), viewType: viewType, action: arguments.openWelcomeMessages)
        case let .color(_, peer, viewType):
            let level = (peer.peer as? TelegramChannel)?.approximateBoostLevel ?? 0
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.channelAppearance, icon: theme.icons.profile_channel_color, type: .imageContext(PeerInfoAppActions.peerColorsLabelIcon(peer.peer, context: arguments.context), ""), viewType: viewType, action: {
                arguments.openNameColor(peer: peer.peer)
            }, afterNameImage: level == 0 ? generateDisclosureActionBoostLevelBadgeImage(text: L.boost.badgeLevelPLus(1)) : nil)
        case let .postSuggestion(_, enabled, _, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.directMessagesText, icon: TelegramThemeHooks.shared.image(.iconPeerInfoPostSuggestion).precomposed(flipVertical: true), type: .nextContext(enabled ? L.peerInfo.directMessagesOn : L.peerInfo.directMessagesOff), viewType: viewType, action: arguments.openPostSuggestions)
        case let .autotranslate(_, peer, enabled, viewType):
            
            let level = (peer.peer as? TelegramChannel)?.approximateBoostLevel ?? 0
            let targetLevel = (AppActions.perform(.peerInfoPremiumConfiguration, arguments.context) ?? PeerInfoPlaceholderPremiumConfiguration()).minChannelAutotranslationLevel
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.autoTranslateMessages, icon: TelegramThemeHooks.shared.image(.iconAutoTranslate).precomposed(flipVertical: true), type: .switchable(enabled), viewType: viewType, action: {
                arguments.toggleAutoTranslate(value: !enabled)
            }, enabled: level >= targetLevel, disabledAction: arguments.openBoostInfo, afterNameImage: level >= targetLevel ? nil : generateDisclosureActionBoostLevelBadgeImage(text: L.boost.badgeLevelPLus(Int(targetLevel))))
        case let .stats(_, datacenterId, monetization, stars, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.statAndBoosts, icon: theme.icons.profile_channel_stats, type: .next, viewType: viewType, action: {
                arguments.stats(datacenterId, monetization: monetization, stars: stars)
            }, customTheme: actionCardTheme)
        case let .balance(_, ton, stars, canSeeTon, canSeeStars, viewType):
            let icon = generateTonAndStarBalanceIcon(ton: ton, stars: stars)
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: L.peerInfo.botEditBalance, icon: theme.icons.peerInfoBalance, type: .nextImage(icon), viewType: viewType, action: {
                arguments.openStats(canSeeTon: canSeeTon, canSeeStars: canSeeStars)
            }, customTheme: actionCardTheme)
        case .setTitle:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: stableId.hashValue, field: editField, arguments: arguments)
        case .aboutInput:
            return PeerInfoLoomEditEntry.fieldItem(initialSize, stableId: stableId.hashValue, field: editField, arguments: arguments)
        case let .aboutDesc(_, viewType):
            return PeerInfoSectionTextItem.make(initialSize, stableId: stableId.hashValue, text: L.channel.descriptionHolderDescrpiton, viewType: viewType)
        case let .leave(_, isCreator, viewType):
            return PeerInfoActionRowItem(initialSize, stableId: stableId.hashValue, name: isCreator ? L.peerInfo.deleteChannel : L.peerInfo.leaveChannel, nameStyle:redActionButton, type: .none, viewType: viewType, action: arguments.delete)
        case let .media(_, controller, isVisible, viewType):
            return PeerMediaBlockRowItem<Context>(initialSize, stableId: stableId.hashValue, controller: controller.controller, isVisible: isVisible, viewType: viewType)
        case .section(_):
            return PeerInfoRowItem(initialSize, height: PeerInfoView<Context>.profileSectionSpacing, stableId: stableId.hashValue, viewType: .separator)
        }
    }
}

enum ChannelInfoSection : Int {
    case header = 1
    case desc = 2
    case info = 3
    case type = 4
    case manage = 6
    case addition = 7
    case destruct = 8
    case media = 9
}

func channelInfoEntries<Context: AccountContextProtocol>(view: PeerView, arguments:PeerInfoArguments<Context>, mediaTabsData: PeerMediaTabsData, inviteLinksCount: Int32, joinRequestsCount: Int32, availableReactions: AvailableReactions?, stories: PeerExpiringStoryListContext.State?, revenueState: StarsRevenueStatsContextState?, tonRevenueState: StarsRevenueStatsContextState?, mutedByDefault: Bool) -> [PeerInfoEntry] {
    
    let arguments = arguments as! ChannelInfoArguments<Context>
    var state:ChannelInfoState {
        return arguments.state as! ChannelInfoState
    }
    var entries: [ChannelInfoEntry<Context>] = []
    
    entries.append(.info(sectionId: .header, peerView: view, editable: state.editingState != nil, updatingPhotoState: state.updatingPhotoState, stories: stories, mutedByDefault: mutedByDefault, viewType: .singleItem))

    
    var infoBlock:[ChannelInfoEntry<Context>] = []
    
    
    var loomBlock: [ChannelInfoEntry<Context>] = []

    @discardableResult func applyBlock(_ block:[ChannelInfoEntry<Context>]) -> [ChannelInfoEntry<Context>] {
        var block = block.sorted { (p1, p2) -> Bool in
            return p1.isOrderedBefore(p2)
        }
        for (i, item) in block.enumerated() {
            block[i] = item.withUpdatedViewType(bestPeerInfoViewType(block, for: i))
        }
        entries.append(contentsOf: block)
        return block
    }

    
    if let channel = peerInfoMainPeer(view, context: arguments.context) as? TelegramChannel {
        
        if let editingState = state.editingState {
            if channel.hasPermission(.changeInfo) {
                infoBlock.append(.setTitle(sectionId: .header, text: editingState.editingName ?? "", viewType: .singleItem))
            }
            
            if channel.hasPermission(.changeInfo) && !channel.isScam && !channel.isFake {
                infoBlock.append(.aboutInput(sectionId: .header, description: editingState.editingDescriptionText, viewType: .singleItem))
            }
            applyBlock(infoBlock)
            entries.append(.aboutDesc(sectionId: .header, viewType: .textBottomItem))

            if channel.adminRights != nil || channel.flags.contains(.isCreator) {
                var block: [ChannelInfoEntry<Context>] = []
                if channel.flags.contains(.isCreator) {
                    block.append(.link(sectionId: .type, addressName: channel.usernames.first(where: { $0.isActive })?.username ?? channel.username ?? "", viewType: .singleItem))
                }
               
                let group: Peer?
                if let cachedData = view.cachedData as? CachedChannelData, let linkedDiscussionPeerId = cachedData.linkedDiscussionPeerId.peerId {
                    group = view.peers[linkedDiscussionPeerId]
                } else {
                    group = nil
                }
                if channel.canInviteUsers {
                    block.append(.inviteLinks(section: .type, count: inviteLinksCount, viewType: .singleItem))
                    if joinRequestsCount > 0 {
                        block.append(.requests(section: .type, count: joinRequestsCount, viewType: .singleItem))
                    }
                }
                if channel.groupAccess.canEditGroupInfo {
                    let cachedData = view.cachedData as? CachedChannelData
                                        
                    let text: String
                    if let allowed = cachedData?.reactionSettings.knownValue?.allowedReactions, let availableReactions = availableReactions {
                        switch allowed {
                        case .all:
                            text = L.peerInfo.reactionsAll
                        case let .limited(count):
                            if count.count != availableReactions.enabled.count {
                                text = L.peerInfo.reactionsPart("\(count.count)", "\(availableReactions.enabled.count)")
                            } else {
                                text = L.peerInfo.reactionsAll
                            }
                        case .empty:
                            text = L.peerInfo.reactionsDisabled
                        }
                    } else {
                        text = L.peerInfo.reactionsAll
                    }
                    
                    block.append(.color(section: .type, peer: PeerEquatable(peer: channel), viewType: .singleItem))
                    
                    block.append(.postSuggestion(section: .type, enabled: channel.linkedMonoforumId != nil, amount: nil, viewType: .singleItem))
                    block.append(.autotranslate(section: .type, peer: PeerEquatable(peer: channel), enabled: channel.flags.contains(.autoTranslateEnabled), viewType: .singleItem))

                    block.append(.reactions(section: .type, text: text, allowedReactions: cachedData?.reactionSettings.knownValue?.allowedReactions, availableReactions: availableReactions, reactionsCount: cachedData?.reactionSettings.knownValue?.maxReactionCount, starsAllowed: cachedData?.reactionSettings.knownValue?.starsAllowed, viewType: .singleItem))
                    block.append(.discussion(sectionId: .type, group: group, participantsCount: nil, viewType: .singleItem))
                }
                if channel.hasPermission(.manageWelcomeMessages) {
                    let cachedData = view.cachedData as? CachedChannelData
                    block.append(.welcomeMessages(section: .type, enabled: cachedData?.flags.contains(.hasWelcomeMessages) == true, viewType: .singleItem))
                }
                applyBlock(block)
                
                if channel.adminRights?.rights.contains(.canChangeInfo) == true {
                    entries.append(.discussionDesc(sectionId: .type, viewType: .textBottomItem))
                }

            }
            
            if channel.flags.contains(.isCreator) {
                entries.append(.leave(sectionId: .destruct, isCreator: channel.flags.contains(.isCreator), viewType: .singleItem))
            }
            
        } else {
            
            applyBlock(infoBlock)
            
            
            var aboutBlock:[ChannelInfoEntry<Context>] = []
            if channel.isScam {
                aboutBlock.append(.scam(sectionId: .desc, title: L.peerInfo.scam, text: L.channelInfo.scamWarning, viewType: .singleItem))
            } else if channel.isFake {
                aboutBlock.append(.scam(sectionId: .desc, title: L.peerInfo.fake, text: L.channelInfo.fakeWarning, viewType: .singleItem))
            }
            if let cachedData = view.cachedData as? CachedChannelData {
                if let about = cachedData.about, !about.isEmpty, !channel.isScam && !channel.isFake {
                    aboutBlock.append(.about(sectionId: .desc, text: about, viewType: .singleItem))
                }
            }
            
            var usernames:[UserInfoAddress] = channel.usernames.filter { $0.isActive }.map {
                .init(username: $0.username)
            }
            if usernames.isEmpty, let address = channel.addressName {
                usernames.append(.init(username: address))
            }
            if !usernames.isEmpty {
                aboutBlock.append(.userName(sectionId: .desc, value: usernames, viewType: .singleItem))
            }
            if FastSettings.canViewPeerId {
                aboutBlock.append(.peerId(sectionId: .desc, value: "\(channel.id.id._internalGetInt64Value())", viewType: .singleItem))
            }
            loomBlock = applyBlock(aboutBlock)
            
            if channel.isVerified || (view.cachedData as? CachedChannelData)?.verification != nil {
                entries.append(.verifiedInfo(sectionId: .desc, value: (view.cachedData as? CachedChannelData)?.verification, viewType: .textBottomItem))
            }
            

        }

        if channel.flags.contains(.isCreator) || channel.adminRights != nil {
            var membersCount:Int32? = nil
            var adminsCount:Int32? = nil
            var blockedCount:Int32? = nil

            if let cachedData = view.cachedData as? CachedChannelData {
                membersCount = cachedData.participantsSummary.memberCount
                adminsCount = cachedData.participantsSummary.adminCount
                blockedCount = cachedData.participantsSummary.kickedCount
            }
            entries.append(.admins(sectionId: .manage, count: adminsCount, viewType: .firstItem))
            entries.append(.members(sectionId: .manage, count: membersCount, viewType: .innerItem))

            if let cachedData = view.cachedData as? CachedChannelData, cachedData.flags.contains(.canViewStats) {
                entries.append(.stats(section: .manage, datacenterId: cachedData.statsDatacenterId, monetization: cachedData.flags.contains(.canViewRevenue), stars: cachedData.flags.contains(.canViewStarsRevenue), viewType: .innerItem))
                
                
                let stars: String? = revenueState?.stats?.balances.availableBalance.fullyFormatted
                let ton: String? = tonRevenueState?.stats?.balances.availableBalance.fullyFormatted
                
                
                if cachedData.flags.contains(.canViewRevenue) || cachedData.flags.contains(.canViewStarsRevenue), stars != nil || ton != nil {
                    entries.append(.balance(section: .manage, ton: ton, stars: stars, canSeeTon: cachedData.flags.contains(.canViewRevenue), canSeeStars: cachedData.flags.contains(.canViewStarsRevenue), viewType: .innerItem))
                }

            }
            
            entries.append(.blocked(sectionId: .manage, count: blockedCount, viewType: .innerItem))
            entries.append(.recent(sectionId: .manage, viewType: .lastItem))

        }
    }
    
    if mediaTabsData.loaded && !mediaTabsData.collections.isEmpty, let controller = arguments.mediaController() {
        entries.append(.media(sectionId: ChannelInfoSection.media, controller: PeerMediaControllerHandle(controller), isVisible: state.editingState == nil, viewType: .singleItem))
    }
    
    var items:[ChannelInfoEntry<Context>] = []
    var sectionId:Int = 0
    _ = entries.sorted(by: { (p1, p2) -> Bool in
        return p1.isOrderedBefore(p2)
    })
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
    return PeerInfoLoomRowsEntry.replaceProfileSections(in: items, infoBlock: loomBlock, infoBlockId: -1, descriptionSectionId: ChannelInfoSection.desc.rawValue, arguments: arguments, sectionId: {
        if case .section = $0 { return nil }
        return $0.sectionId
    }, supports: { PeerInfoLoomRowsEntry.supports($0, kinds: .all) })
}

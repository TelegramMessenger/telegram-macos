import ImageDecodeXPC
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramContext
import TelegramUtils
import InputDataUI
import LocalAnimations
import FilePanels
import TelegramMediaUtils
import AppAnalytics
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

enum SelectivePrivacyLoomLibrary {
    private enum Mode: String {
        case everybody
        case contacts
        case nobody

        init(_ setting: SelectivePrivacySettings) {
            switch setting {
            case .disableEveryone:
                self = .nobody
            case .enableContacts:
                self = .contacts
            case .enableEveryone:
                self = .everybody
            }
        }
    }

    private final class Store {
        var enableFor: [PeerId: SelectivePrivacyPeer] = [:]
        var disableFor: [PeerId: SelectivePrivacyPeer] = [:]
        var enableForPremium = false
        var enableForBots = false
        var enableForCloseFriends = false
        var callEnableFor: [PeerId: SelectivePrivacyPeer] = [:]
        var callDisableFor: [PeerId: SelectivePrivacyPeer] = [:]
        var callEnableForCloseFriends = false
        var hasBirthday = true
        var fallbackPhoto: TelegramMediaImage?
        var uploading = false
        var push: ((Value) -> Void)?
        let flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>
        let disposables = DisposableSet()
        let photoDisposable = MetaDisposable()

        init(flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>) {
            self.flow = flow
        }

        deinit {
            disposables.dispose()
            photoDisposable.dispose()
            flow.finish(.abandoned)
        }

        func settings(_ mode: Mode) -> SelectivePrivacySettings {
            switch mode {
            case .everybody:
                return .enableEveryone(disableFor: disableFor)
            case .contacts:
                return .enableContacts(enableFor: enableFor, disableFor: disableFor, enableForPremium: enableForPremium, enableForBots: enableForBots)
            case .nobody:
                return .disableEveryone(enableFor: enableFor, enableForCloseFriends: enableForCloseFriends, enableForPremium: enableForPremium, enableForBots: enableForBots)
            }
        }

        func callSettings(_ mode: Mode?) -> SelectivePrivacySettings? {
            switch mode {
            case .everybody:
                return .enableEveryone(disableFor: callDisableFor)
            case .contacts:
                return .enableContacts(enableFor: callEnableFor, disableFor: callDisableFor, enableForPremium: false, enableForBots: false)
            case .nobody:
                return .disableEveryone(enableFor: callEnableFor, enableForCloseFriends: callEnableForCloseFriends, enableForPremium: false, enableForBots: false)
            case nil:
                return nil
            }
        }
    }

    static func title(_ kind: SelectivePrivacySettingsKind) -> String {
        switch kind {
        case .presence: return L.privacySettings.lastSeen
        case .groupInvitations: return L.privacySettings.groups
        case .voiceCalls: return L.privacySettings.voiceCalls
        case .profilePhoto: return L.privacySettings.profilePhoto
        case .forwards: return L.privacySettings.forwards
        case .phoneNumber: return L.privacySettings.phoneNumber
        case .voiceMessages: return L.privacySettings.voiceMessages
        case .bio: return L.privacySettings.bio
        case .birthday: return L.privacySettings.birthday
        case .savedMusic: return L.selectivePrivacy.savedMusic
        case .gifts: return L.privacySettings.gifts
        }
    }

    static func analyticsScreen(_ kind: SelectivePrivacySettingsKind) -> AnalyticsScreen {
        switch kind {
        case .presence: return .settingsPrivacyLastSeen
        case .groupInvitations: return .settingsPrivacyGroups
        case .voiceCalls: return .settingsPrivacyCalls
        case .profilePhoto: return .settingsPrivacyProfilePhoto
        case .forwards: return .settingsPrivacyForwards
        case .phoneNumber: return .settingsPrivacyPhoneNumber
        case .voiceMessages: return .settingsPrivacyVoiceMessages
        case .bio: return .settingsPrivacyBio
        case .birthday: return .settingsPrivacyBirthday
        case .gifts: return .settingsPrivacyGifts
        case .savedMusic: return .settingsPrivacySavedMusic
        }
    }

    private static func rule(_ kind: SelectivePrivacySettingsKind) -> AnalyticsFlows.SettingsPrivacyRule.Rule? {
        switch kind {
        case .presence: return .lastSeen
        case .groupInvitations: return .groups
        case .voiceCalls: return .calls
        case .profilePhoto: return .profilePhoto
        case .forwards: return .forwards
        case .phoneNumber: return .phoneNumber
        case .voiceMessages: return .voiceMessages
        case .bio: return .bio
        case .birthday: return .birthday
        case .gifts: return .gifts
        case .savedMusic: return nil
        }
    }

    private static func kindName(_ kind: SelectivePrivacySettingsKind) -> String {
        switch kind {
        case .presence: return "presence"
        case .groupInvitations: return "groupInvitations"
        case .voiceCalls: return "voiceCalls"
        case .profilePhoto: return "profilePhoto"
        case .forwards: return "forwards"
        case .phoneNumber: return "phoneNumber"
        case .voiceMessages: return "voiceMessages"
        case .bio: return "bio"
        case .birthday: return "birthday"
        case .gifts: return "gifts"
        case .savedMusic: return "savedMusic"
        }
    }

    private static func texts(_ kind: SelectivePrivacySettingsKind, premium: Bool) -> Value {
        let header: String
        let info: String
        let disable: String
        let enable: String
        switch kind {
        case .presence:
            header = L.privacySettingsController.lastSeenHeader
            info = L.privacySettingsController.lastSeenDescription
            disable = L.privacySettingsController.neverShareWith
            enable = L.privacySettingsController.alwaysShareWith
        case .groupInvitations:
            header = L.privacySettingsController.groupHeader
            info = L.privacySettingsController.groupDescription
            disable = L.privacySettingsController.neverAllow
            enable = L.privacySettingsController.alwaysAllow
        case .voiceCalls:
            header = L.privacySettingsController.phoneCallHeader
            info = L.privacySettingsController.phoneCallDescription
            disable = L.privacySettingsController.neverAllow
            enable = L.privacySettingsController.alwaysAllow
        case .voiceMessages:
            header = L.privacySettingsController.voiceMessagesHeader
            info = premium ? L.privacySettingsController.voiceMessagesDescription : L.privacySettingsController.voiceMessagesDescriptionNonPremium
            disable = L.privacySettingsController.neverAllow
            enable = L.privacySettingsController.alwaysAllow
        case .profilePhoto:
            header = L.privacySettingsController.profilePhotoWhoCanSeeMyPhoto
            info = L.privacySettingsController.profilePhotoCustomHelp
            disable = L.privacySettingsController.neverShareWith
            enable = L.privacySettingsController.alwaysShareWith
        case .bio:
            header = L.privacySettingsController.bioWhoCanSee
            info = L.privacySettingsController.bioCustomHelp
            disable = L.privacySettingsController.neverShareWith
            enable = L.privacySettingsController.alwaysShareWith
        case .birthday:
            header = L.privacySettingsController.birthdayWhoCanSee
            info = L.privacySettingsController.birthdayCustomHelp
            disable = L.privacySettingsController.neverShareWith
            enable = L.privacySettingsController.alwaysShareWith
        case .savedMusic:
            header = L.privacySettingsController.savedMusicWhoCanSee
            info = L.privacySettingsController.savedMusicCustomHelp
            disable = L.privacySettingsController.savedMusicNeverShareWithTitle
            enable = L.privacySettingsController.savedMusicAlwaysShareWithTitle
        case .forwards:
            header = L.privacySettingsController.forwardsWhoCanForward
            info = L.privacySettingsController.forwardsCustomHelp
            disable = L.privacySettingsController.neverAllow
            enable = L.privacySettingsController.alwaysAllow
        case .phoneNumber:
            header = L.privacySettingsController.phoneNumberWhoCanSeePhoneNumber
            info = L.privacySettingsController.phoneNumberCustomHelp
            disable = L.privacySettingsController.neverShareWith
            enable = L.privacySettingsController.alwaysShareWith
        case .gifts:
            header = L.privacySettingsController.giftsWhoCanSee
            info = L.privacySettingsController.giftsCustomHelp
            disable = L.privacySettingsController.neverAllow
            enable = L.privacySettingsController.alwaysAllow
        }
        return .record(["header": .string(header), "info": .string(info), "disable": .string(disable), "enable": .string(enable)])
    }

    private static func exceptionsTitle(_ kind: SelectivePrivacySettingsKind, enable: Bool) -> String {
        switch kind {
        case .presence, .profilePhoto, .bio, .birthday, .savedMusic, .gifts:
            return enable ? L.privacySettingsController.alwaysShare : L.privacySettingsController.neverShareWith
        case .groupInvitations, .voiceCalls, .forwards, .voiceMessages:
            return enable ? L.privacySettingsController.alwaysAllow : L.privacySettingsController.neverAllow
        case .phoneNumber:
            return enable ? L.privacySettingsController.alwaysShareWith : L.privacySettingsController.neverShareWith
        }
    }

    static func userCount(_ count: Int, enableForPremium: Bool = false, enableForBots: Bool = false) -> String {
        if count == 0 {
            if enableForBots {
                return L.privacySettings.giftsEnableForBots
            }
            if enableForPremium {
                return L.privacySettings.premiumUsers
            } else {
                return L.privacySettingsController.addUsers
            }
        } else {
            return L.privacySettingsController.userCount(count) + (enableForPremium ? ", \(L.privacySettings.premiumUsers)" : "")
        }
    }

    private static func gifts(_ gifts: TelegramDisallowedGifts) -> Value {
        .record([
            "unlimited": .bool(gifts.contains(.unlimited)),
            "limited": .bool(gifts.contains(.limited)),
            "unique": .bool(gifts.contains(.unique)),
            "premium": .bool(gifts.contains(.premium)),
            "channel": .bool(gifts.contains(.channel)),
        ])
    }

    private static func gifts(_ value: Value?) -> TelegramDisallowedGifts {
        guard case let .record(fields)? = value else { return [] }
        var result: TelegramDisallowedGifts = []
        let flags: [(String, TelegramDisallowedGifts)] = [("unlimited", .unlimited), ("limited", .limited), ("unique", .unique), ("premium", .premium), ("channel", .channel)]
        for (key, flag) in flags where fields[key]?.isTruthy == true {
            result.insert(flag)
        }
        return result
    }

    private static func bool(_ value: Value?) -> Bool? {
        guard let value, value != .null else { return nil }
        return value.isTruthy
    }

    private static func recordExceptionSteps(_ flow: AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>, before: Set<PeerId>, after: Set<PeerId>) {
        if !after.subtracting(before).isEmpty {
            flow.step(.addException)
        }
        if !before.subtracting(after).isEmpty {
            flow.step(.removeException)
        }
    }

    private static func analyticsSettingChange(kind: SelectivePrivacySettingsKind, mode: Mode) -> AnalyticsSettingChange? {
        switch kind {
        case .presence:
            switch mode {
            case .everybody: return .privacyLastSeen(.everybody)
            case .contacts: return .privacyLastSeen(.contacts)
            case .nobody: return .privacyLastSeen(.nobody)
            }
        case .phoneNumber:
            switch mode {
            case .everybody: return .privacyPhoneNumber(.everybody)
            case .contacts: return .privacyPhoneNumber(.contacts)
            case .nobody: return .privacyPhoneNumber(.nobody)
            }
        case .profilePhoto:
            switch mode {
            case .everybody: return .privacyProfilePhoto(.everybody)
            case .contacts: return .privacyProfilePhoto(.contacts)
            case .nobody: return .privacyProfilePhoto(.nobody)
            }
        case .forwards:
            switch mode {
            case .everybody: return .privacyForwards(.everybody)
            case .contacts: return .privacyForwards(.contacts)
            case .nobody: return .privacyForwards(.nobody)
            }
        case .voiceCalls:
            switch mode {
            case .everybody: return .privacyCalls(.everybody)
            case .contacts: return .privacyCalls(.contacts)
            case .nobody: return .privacyCalls(.nobody)
            }
        case .groupInvitations:
            switch mode {
            case .everybody: return .privacyGroups(.everybody)
            case .contacts: return .privacyGroups(.contacts)
            case .nobody: return .privacyGroups(.nobody)
            }
        case .voiceMessages:
            switch mode {
            case .everybody: return .privacyVoiceMessages(.everybody)
            case .contacts: return .privacyVoiceMessages(.contacts)
            case .nobody: return .privacyVoiceMessages(.nobody)
            }
        case .bio, .birthday, .gifts, .savedMusic:
            return nil
        }
    }

    private static func updateType(_ kind: SelectivePrivacySettingsKind) -> UpdateSelectiveAccountPrivacySettingsType {
        switch kind {
        case .presence: return .presence
        case .groupInvitations: return .groupInvitations
        case .voiceCalls: return .voiceCalls
        case .profilePhoto: return .profilePhoto
        case .forwards: return .forwards
        case .phoneNumber: return .phoneNumber
        case .voiceMessages: return .voiceMessages
        case .bio: return .bio
        case .birthday: return .birthday
        case .savedMusic: return .savedMusic
        case .gifts: return .giftsAutoSave
        }
    }

    static func make(context: any AccountContextProtocol, kind: SelectivePrivacySettingsKind, current: SelectivePrivacySettings, callSettings: SelectivePrivacySettings?, phoneDiscoveryEnabled: Bool?, globalSettings: GlobalPrivacySettings?, updated: @escaping (SelectivePrivacySettings, SelectivePrivacySettings?, Bool?, GlobalPrivacySettings?) -> Void) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(12) })
        let flow = AnalyticsFlow<AnalyticsFlows.SettingsPrivacyRule>(engine: context.engine)
        if let rule = rule(kind) {
            flow.set(rule: rule)
        }
        let store = Store(flow: flow)
        switch current {
        case let .disableEveryone(enableFor, enableForCloseFriends, enableForPremium, enableForBots):
            store.enableFor = enableFor
            store.enableForCloseFriends = enableForCloseFriends
            store.enableForPremium = enableForPremium
            store.enableForBots = enableForBots
        case let .enableContacts(enableFor, disableFor, enableForPremium, enableForBots):
            store.enableFor = enableFor
            store.disableFor = disableFor
            store.enableForPremium = enableForPremium
            store.enableForBots = enableForBots
        case let .enableEveryone(disableFor):
            store.disableFor = disableFor
        }
        if let callSettings {
            switch callSettings {
            case let .disableEveryone(enableFor, enableForCloseFriends, _, _):
                store.callEnableFor = enableFor
                store.callEnableForCloseFriends = enableForCloseFriends
            case let .enableContacts(enableFor, disableFor, _, _):
                store.callEnableFor = enableFor
                store.callDisableFor = disableFor
            case let .enableEveryone(disableFor):
                store.callDisableFor = disableFor
            }
        }
        let initialMode = Mode(current)
        let initialCallMode = callSettings.map(Mode.init)
        let initialSettings = store.settings(initialMode)
        let initialCallSettings = store.callSettings(initialCallMode)
        let initialGifts = globalSettings?.disallowedGifts ?? []
        let initialPhoneDiscovery = phoneDiscoveryEnabled
        let initialHideReadTime = kind == .presence ? globalSettings?.hideReadTime : nil
        let initial: Value = .record([
            "setting": .string(initialMode.rawValue),
            "p2p": initialCallMode.map { .string($0.rawValue) } ?? .null,
            "discovery": phoneDiscoveryEnabled.map { .bool($0) } ?? .null,
            "hideReadTime": initialHideReadTime.map { .bool($0) } ?? .null,
            "gifts": gifts(initialGifts),
            "showGiftButton": .bool(globalSettings?.displayGiftButton ?? false),
        ])

        func publish() {
            let premium = context.isPremium
            var fallbackAvatar: Value = .null
            if kind == .profilePhoto, let photo = store.fallbackPhoto, let user = context.myPeer as? TelegramUser {
                images.update([user.withUpdatedPhoto(photo.representations)])
                fallbackAvatar = .string(LoomPeerAvatars.name(user.id))
            }
            store.push?(.record([
                "kind": .string(kindName(kind)),
                "premium": .bool(premium),
                "texts": texts(kind, premium: premium),
                "counts": .record([
                    "disable": .string(userCount(countForSelectivePeers(store.disableFor))),
                    "enable": .string(userCount(countForSelectivePeers(store.enableFor), enableForPremium: store.enableForPremium, enableForBots: store.enableForBots)),
                    "p2pDisable": .string(userCount(countForSelectivePeers(store.callDisableFor))),
                    "p2pEnable": .string(userCount(countForSelectivePeers(store.callEnableFor))),
                ]),
                "disableEmpty": .bool(store.disableFor.isEmpty),
                "hasBirthday": .bool(store.hasBirthday),
                "hasFallbackPhoto": .bool(store.fallbackPhoto != nil),
                "fallbackAvatar": fallbackAvatar,
                "uploading": .bool(store.uploading),
                "initial": initial,
            ]))
        }

        store.disposables.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: context.peerId)) |> deliverOnMainQueue).startStrict(next: { [weak store] birthday in
            store?.hasBirthday = birthday != nil
            publish()
        }))
        store.disposables.add((getCachedDataView(peerId: context.peerId, postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { [weak store] cachedData in
            store?.fallbackPhoto = cachedData?.fallbackPhoto
            publish()
        }))

        func setUploading(_ value: Bool) {
            store.uploading = value
            publish()
        }

        func uploadPhoto(_ path: String) {
            let updateSignal = isolatedImageSignal(URL(fileURLWithPath: path))
                |> deliverOnMainQueue
                |> beforeNext { _ in setUploading(true) }
                |> map { _ -> TelegramMediaResource in
                    LocalFileReferenceMediaResource(localFilePath: path, randomId: arc4random64())
                }
                |> castError(UploadPeerPhotoError.self)
                |> mapToSignal { resource -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                    context.engine.accountData.updateFallbackPhoto(resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: { resource, representations in
                        mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    })
                }
            store.photoDisposable.set((updateSignal |> deliverOnMainQueue).start(error: { _ in
                setUploading(false)
            }, completed: {
                setUploading(false)
            }))
        }

        func uploadVideo(_ signal: Signal<(SettingsAvatarVideoState, NSImage?), NoError>) {
            let updateSignal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> = signal
                |> castError(UploadPeerPhotoError.self)
                |> mapToSignal { state, _ in
                    switch state {
                    case .error:
                        return .fail(.generic)
                    case .start:
                        Queue.mainQueue().async { setUploading(true) }
                        return .next(.progress(0))
                    case let .progress(value):
                        return .next(.progress(value * 0.2))
                    case let .complete(thumb, video, keyFrame):
                        Queue.mainQueue().async { setUploading(true) }
                        let thumbResource = LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                        let videoResource = LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                        return context.engine.accountData.updateFallbackPhoto(resource: EngineMediaResource(thumbResource), videoResource: EngineMediaResource(videoResource), videoStartTimestamp: keyFrame, markup: nil, mapResourceToAvatarSizes: { resource, representations in
                            mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                        }) |> mapToSignal { result in
                            switch result {
                            case let .progress(current):
                                if current == 1.0 {
                                    return .single(.complete([]))
                                } else {
                                    return .next(.progress(0.2 + (current * 0.8)))
                                }
                            default:
                                return .complete()
                            }
                        }
                    }
                }
            store.photoDisposable.set((updateSignal |> deliverOnMainQueue).start(next: { status in
                if case .complete = status {
                    setUploading(false)
                }
            }, error: { _ in
                setUploading(false)
            }, completed: {
                setUploading(false)
            }))
        }

        let editPhoto: (Signal<NSImage, NoError>) -> Void = { image in
            let signal = image |> mapToSignal { image in
                putToTemp(image: image, compress: true)
            } |> deliverOnMainQueue
            _ = signal.start(next: { path in
                AppActions.perform(.settingsLoadSquareCircleEditImageModal, context, (URL(fileURLWithPath: path), { url in
                    DispatchQueue.main.async {
                        uploadPhoto(url.path)
                    }
                }, { controller in
                    guard let controller else { return }
                    showModal(with: controller, for: context.window, animationType: .scaleCenter)
                }))
            })
        }

        libraries.implementSource("selectivePrivacy.state") { _, _, update in
            store.push = update
            publish()
            return { store.push = nil }
        }
        libraries.implementAction("selectivePrivacy.select") { args, _ in
            switch args.first?.text {
            case "everybody": store.flow.step(.selectEverybody)
            case "contacts": store.flow.step(.selectContacts)
            case "nobody": store.flow.step(.selectNobody)
            default: break
            }
        }
        libraries.implementAction("selectivePrivacy.exceptions") { args, call in
            guard let list = args.first?.text else { return }
            let enable = list.hasSuffix("enable")
            let call2P = list.hasPrefix("p2p.")
            let peerIds: [PeerId: SelectivePrivacyPeer]
            switch (enable, call2P) {
            case (true, false): peerIds = store.enableFor
            case (false, false): peerIds = store.disableFor
            case (true, true): peerIds = store.callEnableFor
            case (false, true): peerIds = store.callDisableFor
            }
            store.flow.step(enable ? .openAlwaysAllow : .openNeverAllow)
            let isMain = !call2P
            let premiumUsers: Bool? = enable && isMain && kind == .groupInvitations ? store.enableForPremium : nil
            let enableForBots: Bool? = enable && isMain && kind == .gifts ? store.enableForBots : nil
            guard let controller = selectivePrivacyPeersController(context, title: exceptionsTitle(kind, enable: enable), initialPeers: peerIds, premiumUsers: premiumUsers, enableForBots: enableForBots, updated: { [weak store] updatedPeerIds in
                guard let store else { return }
                if enable {
                    recordExceptionSteps(store.flow, before: Set(peerIds.keys), after: Set(updatedPeerIds.keys.filter { $0.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace }))
                } else {
                    recordExceptionSteps(store.flow, before: Set(peerIds.keys), after: Set(updatedPeerIds.keys))
                }
                switch (enable, call2P) {
                case (true, false):
                    for key in updatedPeerIds.keys {
                        store.disableFor.removeValue(forKey: key)
                    }
                    store.enableForPremium = updatedPeerIds[TelegramFilterCategory(category: .premiumUsers).id] != nil
                    store.enableForBots = updatedPeerIds[TelegramFilterCategory(category: .miniApps).id] != nil
                    store.enableFor = updatedPeerIds.filter { $0.key.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace }
                case (true, true):
                    for key in updatedPeerIds.keys {
                        store.callDisableFor.removeValue(forKey: key)
                    }
                    store.callEnableFor = updatedPeerIds
                case (false, false):
                    for key in updatedPeerIds.keys {
                        store.enableFor.removeValue(forKey: key)
                    }
                    store.disableFor = updatedPeerIds
                case (false, true):
                    for key in updatedPeerIds.keys {
                        store.callEnableFor.removeValue(forKey: key)
                    }
                    store.callDisableFor = updatedPeerIds
                }
                publish()
            }) else { return }
            let navigation = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0)?.navigationController } ?? context.bindings.rootNavigation()
            navigation.push(controller)
        }
        libraries.implementAction("selectivePrivacy.photo") { args, _ in
            switch args.first?.text {
            case "file":
                filePanel(with: photoExts + videoExts, allowMultiple: false, canChooseDirectories: false, for: context.window, completion: { paths in
                    guard let path = paths?.first else { return }
                    isolatedImage(contentsOf: URL(fileURLWithPath: path)) { image in
                        if let image {
                            editPhoto(.single(image))
                        } else {
                            AppActions.perform(.settingsSelectVideoAvatar, context, (path, "", { signal in
                                uploadVideo(signal)
                            }))
                        }
                    }
                })
            case "customize":
                AppActions.perform(.settingsShowAvatarConstructor, context, (context.window, { selection in
                    selection.apply(editPhoto, uploadVideo)
                }))
            default:
                break
            }
        }
        libraries.implementAction("selectivePrivacy.removePhoto") { _, _ in
            let signal = context.engine.accountData.removeFallbackPhoto(reference: nil) |> castError(UploadPeerPhotoError.self)
            _ = showModalProgress(signal: signal, for: context.window).start()
        }
        libraries.implementAction("selectivePrivacy.birthday") { _, _ in
            guard let controller = AppActions.perform(.settingsMakeBirthdayCalendarController, context, { date in
                AppActions.perform(.settingsUpdateBirthday, context, date)
            }) ?? nil else { return }
            showModal(with: controller, for: context.window)
        }
        libraries.implementAction("selectivePrivacy.save") { args, _ in
            guard case let .record(selection)? = args.first, let mode = selection["setting"].flatMap({ Mode(rawValue: $0.text) }) else { return }
            let callMode = selection["p2p"].flatMap { Mode(rawValue: $0.text) }
            let settings = store.settings(mode)
            let callSettings = store.callSettings(callMode)
            let phoneDiscoveryEnabled = bool(selection["discovery"])

            var updatedGlobalSettings = globalSettings
            if let hideReadTime = bool(selection["hideReadTime"]) {
                updatedGlobalSettings?.hideReadTime = hideReadTime
            }
            updatedGlobalSettings?.disallowedGifts = gifts(selection["gifts"])
            updatedGlobalSettings?.displayGiftButton = selection["showGiftButton"]?.isTruthy == true

            let settingsChanged = settings != initialSettings
            let callSettingsChanged = callSettings != initialCallSettings
            let phoneDiscoveryChanged = phoneDiscoveryEnabled != initialPhoneDiscovery
            let globalSettingsChanged = updatedGlobalSettings != globalSettings

            if settingsChanged || phoneDiscoveryChanged || globalSettingsChanged {
                var updatePhoneDiscoverySignal: Signal<Void, NoError> = .complete()
                if let phoneDiscoveryEnabled, phoneDiscoveryChanged {
                    updatePhoneDiscoverySignal = context.engine.privacy.updatePhoneNumberDiscovery(value: phoneDiscoveryEnabled)
                }
                var basic: Signal<Void, NoError> = .complete()
                if settingsChanged {
                    basic = context.engine.privacy.updateSelectiveAccountPrivacySettings(type: updateType(kind), settings: settings)
                }
                var global: Signal<Never, NoError> = .complete()
                if let updatedGlobalSettings, globalSettingsChanged {
                    global = context.engine.privacy.updateGlobalPrivacySettings(settings: updatedGlobalSettings)
                }
                _ = combineLatest(queue: .mainQueue(), updatePhoneDiscoverySignal, basic, global).start()
            }

            if settingsChanged || callSettingsChanged || phoneDiscoveryChanged || globalSettingsChanged {
                updated(settings, callSettingsChanged ? callSettings : nil, phoneDiscoveryEnabled, globalSettingsChanged ? updatedGlobalSettings : nil)
                if settingsChanged, let change = analyticsSettingChange(kind: kind, mode: mode) {
                    Analytics.shared.send(AnalyticsEvents.settingsChange(change))
                }
                store.flow.finish(.success)
            }
        }
        return (libraries, images)
    }
}

import LoomTelegramAPI
import FeatureNavigation
import FoundationUtils
import ImageDecodeXPC
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import Foundation; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
public func editAccountUpdateBirthday(_ date: Date, context: any AccountContextProtocol) {
    let window = context.window
    _ = (context.engine.accountData.updateBirthday(birthday: date.birthday) |> deliverOnMainQueue).startStandalone(error: { [weak context, weak window] error in
        guard let context, let window, context.window === window else { return }
        SettingsNotices.show("toast", [error == .flood ? "birthdayFlood" : "failed"], context: context)
    }, completed: { [weak context, weak window] in
        guard let context, let window, context.window === window else { return }
        SettingsNotices.show("toast", ["birthdaySaved"], context: context)
    })
}
public final class ProfileMedia: LoomBoundLibrary {
    public convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.init(context: context)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = picked }

    public func attach(_ screen: LoomScreenController) {
        if LoomSkinHost.token("accountInfoLayout", screen: "settings.editAccountInfo") == 1 { attachAccountPicker(context, screen: screen, images: picked) }
    }

    public static func observe(_ call: LoomCall, data: Signal<(TelegramUser?, CachedUserData?, EnginePeer?), NoError>, update: @escaping (Value) -> Void) -> () -> Void {
        guard let media: ProfileMedia = call.ownerScreen?.hostObject("profile.media") else { return {} }
        let disposable = media.observe(data).start(next: update)
        return { disposable.dispose() }
    }

    public static func birthday(_ call: LoomCall, seconds: Int?) -> (Bool, TelegramBirthday?) {
        guard let media: ProfileMedia = call.ownerScreen?.hostObject("profile.media"),
              let (_, canPresent) = media.presentation(call), canPresent() else { return (false, nil) }
        return (true, seconds.map { Date(timeIntervalSince1970: TimeInterval($0)).birthday })
    }

    public static func perform(_ call: LoomCall, command: LoomProfileCommand) {
        guard let screen = call.ownerScreen else { return }
        if case .pickAvatar = command, screen.screenId == "peerinfo.root", let context = screen.account as? any AccountContextProtocol {
            _ = screen.hostObject("profile.media") { ProfileMedia(context: context) }
        }
        let media: ProfileMedia? = screen.hostObject("profile.media")
        media?.perform(command, call: call)
    }

    private func perform(_ command: LoomProfileCommand, call: LoomCall) {
        switch command {
        case .dispose:
            acquisition.dispose()
            photoAction.dispose()
        case let .active(active): acquisition.setActive(active)
        case .cancelAvatar: cancelPhoto()
        case let .limit(about, length):
            AppActions.perform(.featureShowPremiumLimit, context, (about ? .about(length) : .caption(length), nil))
        case let .pickAvatar(kind, title):
            guard let (window, canPresent) = presentation(call), canPresent() else { return }
            pickPhoto(kind: kind, videoTitle: title, window: window, canPresent: canPresent)
        case .colors:
            guard let (_, canPresent) = presentation(call), canPresent(), let peer else { return }
            LoomScreens.open("settings.selectcolor.parent", context: context, native: ["peer": peer], presentation: .push)
        case .birthdayPrivacy:
            guard let (_, canPresent) = presentation(call), canPresent(), let birthdayPrivacy else { return }
            LoomScreens.open("settings.privacy.selective", context: context, native: ["rule": PrivacyRuleInput(birthday: birthdayPrivacy, context: context)])
        case .pickBirthday:
            guard let (window, canPresent) = presentation(call), canPresent() else { return }
            let current = birthday?.dateForPicker ?? Date()
            let anchored = fallbackUpload == nil
            let source: LoomModalSource = anchored ? call.ownerScreen?.loomView.map { .element("birthday", in: $0) } ?? .automatic : .automatic
            LoomScreens.open("calendar.picker", context: context, state: ["initialDate": .int(Int(current.timeIntervalSince1970)),
                "lowYear": 1900, "canBeNoYear": true, "height": 310], window: context.window, source: source, onClose: { [weak window] in
                guard anchored, canPresent(), let window else { return }
                call.send("birthdayClosed", [.bool(LoomModals.blocksContent(in: window))])
            }) { result in
                guard result.asInt != nil else { return }
                DispatchQueue.main.async { if canPresent() { call.send("birthdayPicked", [result]) } }
            }
        }
    }

    struct Upload {
        var progress: CGFloat
        var image: LoomPixelImage? = nil
        var stage = "photo"
    }

    let context: any AccountContextProtocol
    let avatars: any LoomPeerAvatarSource
    let picked: LoomPickedImages
    let photoAction = EditAccountPhotoAction()
    let acquisition = EditAccountAvatarAcquisition()
    private let upload = Promise<Upload?>(nil)
    var fallbackUpload: ((Bool) -> Void)?
    private var currentUpload: Upload?
    private var uploadName: String?
    private var uploadImage: LoomPixelImage?
    private var nameColors: Value?
    private(set) var peer: TelegramUser?
    private(set) var birthdayPrivacy: SelectivePrivacySettings?
    private(set) var birthday: TelegramBirthday?

    init(context: any AccountContextProtocol) {
        self.context = context
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
        self.picked = LoomPickedImages(limit: 1, fallback: avatars)
    }

    func presentation(_ call: LoomCall) -> (PlatformWindow, () -> Bool)? {
        guard let screen = call.ownerScreen, let window = screen.loomView?.hostWindow, context.window === window else { return nil }
        return (window, { [weak screen, weak window, weak context] in
            guard let screen, let window, let context, let navigation = screen.navigationController else { return false }
            return navigation.controller === screen && screen.view.window === window && context.window === window
        })
    }

    private func observe(_ data: Signal<(TelegramUser?, CachedUserData?, EnginePeer?), NoError>) -> Signal<Value, NoError> {
        combineLatest(data, context.privacy, appearanceSignal, upload.get())
        |> deliverOnMainQueue
        |> map { [weak self] profile, privacy, appearance, upload in
            guard let self, let peer = profile.0 else { return .null }
            let updateColors = self.peer?.nameColor != peer.nameColor || self.peer?.profileColor != peer.profileColor
            self.peer = peer
            self.birthdayPrivacy = privacy?.birthday
            self.avatars.update([peer])
            let (_, cache, channel) = profile
            self.birthday = cache?.birthday
            if updateColors || self.nameColors == nil || self.nameColorIsDark != appearance.presentation.colors.isDark {
                self.nameColorIsDark = appearance.presentation.colors.isDark
                self.nameColors = settingsPeerColorFacts(peer: peer, context: self.context, isDark: self.nameColorIsDark)
            }
            if self.uploadImage !== upload?.image {
                if let name = self.uploadName { self.picked.remove(name) }
                self.uploadImage = upload?.image
                self.uploadName = upload?.image.map { self.picked.add($0) }
            }
            return self.record(peer: peer, cache: cache, channel: channel, upload: upload, privacy: privacy?.birthday)
        }
        |> distinctUntilChanged
    }

    private var nameColorIsDark = false

    private func record(peer: TelegramUser, cache: CachedUserData?, channel: EnginePeer?, upload: Upload?, privacy: SelectivePrivacySettings?) -> Value {
        let limits = context.premiumLimits
        let birthdayPrivacy: Value = switch privacy {
        case .enableEveryone: .string("enableEveryone")
        case .enableContacts: .string("enableContacts")
        case .disableEveryone: .string("disableEveryone")
        case nil: .null
        }
        let cachedProfile = cache.map { cached -> Value in
            [
                "about": cached.about.map(Value.string) ?? .null,
                "birthday": cached.birthday.map {
                    ["day": .int(Int($0.day)), "month": .int(Int($0.month)), "year": $0.year.map { .int(Int($0)) } ?? .null]
                } ?? .null,
                "businessHoursTimeZoneId": cached.businessHours.map { .string($0.timezoneId) } ?? .null,
                "businessLocationAddress": cached.businessLocation.map { .string($0.address) } ?? .null,
            ]
        }
        let usernames = peer.usernames.map { username -> Value in
            .record(["username": .string(username.username), "isActive": .bool(username.isActive)])
        }
        return [
            "firstName": peer.firstName.map(Value.string) ?? Value.null,
            "lastName": peer.lastName.map(Value.string) ?? Value.null,
            "cachedProfile": cachedProfile ?? Value.null,
            "defaultAboutLimit": .int(Int(limits.about_length_limit_default)),
            "premiumAboutLimit": .int(Int(limits.about_length_limit_premium)),
            "premium": .bool(context.isPremium),
            "birthdayPrivacy": birthdayPrivacy,
            "username": peer.username.map(Value.string) ?? Value.null,
            "usernames": .list(usernames),
            "phone": peer.phone.map(Value.string) ?? Value.null,
            "channel": channel.map { .record(LoomPeerRecord.name($0)) } ?? Value.null,
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "nameColors": nameColors ?? .list([]),
            "uploadProgress": (upload?.progress).map { .double(Double($0)) } ?? Value.null,
            "uploadStage": (upload?.stage).map(Value.string) ?? Value.null,
            "uploadImage": uploadName.map(Value.string) ?? Value.null,
        ]
    }

    func pickPhoto(kind: String, videoTitle: String, window: PlatformWindow, canPresent: @escaping () -> Bool) {
        let canPresent = acquisition.presentationCheck(canPresent)
        if kind == "file" {
            guard let selected = acquisition.start(canPresent: canPresent, selected: { [weak self] (paths: [String]?) in
                guard let self, let path = paths?.first,
                      let decoded = self.acquisition.start(canPresent: canPresent, selected: { [weak self] (image: LoomPixelImage?) in
                    guard let self else { return }
                    if let image {
                        self.updatePhoto(.single(image), window: window, canPresent: canPresent)
                    } else {
                        AppActions.perform(.settingsSelectVideoAvatar, self.context, (path, videoTitle, { [weak self] signal in
                            guard canPresent() else { return }
                            self?.updateVideo(signal)
                        }))
                    }
                }) else { return }
                isolatedImage(contentsOf: URL(fileURLWithPath: path), completion: decoded)
            }) else { return }
            FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts + FeatureFilePanelsHooks.videoExts, allowMultiple: false, for: window, completion: selected)
        } else if kind == "customize" {
            guard let selected = acquisition.start(canPresent: canPresent, selected: { [weak self] (selection: SettingsAvatarConstructorSelection) in
                selection.apply({ [weak self] image in
                    guard canPresent() else { return }
                    self?.updatePhoto(image, window: window, canPresent: canPresent)
                }, { [weak self] video in
                    guard canPresent() else { return }
                    self?.updateVideo(video)
                })
            }) else { return }
            AppActions.perform(.settingsShowAvatarConstructor, context, (window, selected))
        }
    }

    func cancelPhoto() {
        photoAction.cancel()
        setUpload(nil)
    }

    private func setUpload(_ value: Upload?) {
        if (currentUpload == nil) != (value == nil) { fallbackUpload?(value != nil) }
        currentUpload = value
        upload.set(.single(value))
    }

    private func updatePhoto(_ image: Signal<LoomPixelImage, NoError>, window: PlatformWindow, canPresent: @escaping () -> Bool) {
        startUpload { [context, weak self] isCurrent in
            image |> take(1) |> mapToSignal { image in
                putToTemp(image: image, compress: true) |> take(1)
            } |> mapToSignal { path in
                isolatedImageSignal(URL(fileURLWithPath: path)) |> map { (path, $0) }
            } |> deliverOnMainQueue |> mapToSignal { path, image -> Signal<URL, NoError> in
                guard isCurrent(), canPresent(), let image else { return .complete() }
                return Signal { subscriber in
                    let active = Atomic(value: true)
                    let editor = LoomScreens.open("avatar.editimage", context: context, state: ["avatar": true],
                        native: ["url": URL(fileURLWithPath: path), "image": image], window: context.window, style: .alert, onClose: {
                            if active.swap(false) { subscriber.putCompletion() }
                        }) { result in
                            guard let url = result.fileURL, active.swap(false) else { return }
                            subscriber.putNext(url)
                            subscriber.putCompletion()
                        }
                    guard editor != nil else { subscriber.putCompletion(); return EmptyDisposable }
                    return ActionDisposable {
                        _ = active.swap(false)
                    }
                }
            } |> castError(UploadPeerPhotoError.self) |> mapToSignal { path -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                guard isCurrent() else { return .complete() }
                self?.setUpload(Upload(progress: 0))
                let resource = LocalFileReferenceMediaResource(localFilePath: path.path, randomId: arc4random64())
                if self?.fallbackUpload != nil {
                    return Self.uploadFallback(context, photo: resource)
                }
                return context.engine.accountData.updateAccountPhoto(resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: { resource, representations in
                    mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                })
            }
        }
    }

    private func updateVideo(_ signal: Signal<(SettingsAvatarVideoState, LoomPixelImage?), NoError>) {
        startUpload { [context, weak self] isCurrent in
            signal
            |> deliverOnMainQueue
            |> take(until: { value in
                switch value.0 {
                case .error, .complete: return SignalTakeAction(passthrough: true, complete: true)
                default: return SignalTakeAction(passthrough: true, complete: false)
                }
            })
            |> castError(UploadPeerPhotoError.self)
            |> mapToSignal { state, image -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                guard isCurrent() else { return .complete() }
                switch state {
                case .error:
                    return .fail(.generic)
                case .start:
                    self?.setUpload(Upload(progress: 0, image: image, stage: "converting"))
                    return .single(.progress(0))
                case let .progress(value):
                    return .single(.progress(value))
                case let .complete(thumb, video, keyFrame):
                    self?.setUpload(Upload(progress: 0, image: self?.currentUpload?.image ?? image, stage: "video"))
                    let thumbResource = LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                    let videoResource = LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                    if self?.fallbackUpload != nil {
                        return Self.uploadFallback(context, photo: thumbResource, video: videoResource, start: keyFrame)
                    }
                    return context.engine.peers.updatePeerPhoto(peerId: context.peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(thumbResource)), video: context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource(videoResource)) |> map(Optional.init), videoStartTimestamp: keyFrame, mapResourceToAvatarSizes: { resource, representations in
                        mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    })
                }
            }
        }
    }

    private static func uploadFallback(_ context: any AccountContextProtocol, photo: LocalFileReferenceMediaResource, video: LocalFileReferenceMediaResource? = nil, start: Double? = nil) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> {
        context.engine.accountData.updateFallbackPhoto(resource: EngineMediaResource(photo), videoResource: video.map { EngineMediaResource($0) }, videoStartTimestamp: start, markup: nil, mapResourceToAvatarSizes: { resource, representations in
            mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
        })
    }

    private func startUpload(_ signal: (@escaping () -> Bool) -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>) {
        photoAction.start { isCurrent in
            setUpload(nil)
            return (signal(isCurrent) |> deliverOnMainQueue).start(next: { [weak self] status in
                guard isCurrent(), let self else { return }
                switch status {
                case .complete:
                    self.setUpload(nil)
                case let .progress(progress):
                    self.setUpload(Upload(progress: CGFloat(progress), image: self.currentUpload?.image, stage: self.currentUpload?.stage ?? "photo"))
                }
            }, error: { [weak self] _ in
                if isCurrent() { self?.setUpload(nil) }
            }, completed: { [weak self] in
                if isCurrent() { self?.setUpload(nil) }
            })
        }
    }
}

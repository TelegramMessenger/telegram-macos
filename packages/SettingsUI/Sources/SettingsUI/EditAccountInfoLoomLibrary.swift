import AppKit
import AlertsUI
import FoundationUtils
import ImageDecodeXPC
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

public func editAccountUpdateBirthday(_ date: Date, context: any AccountContextProtocol) {
    let window = context.window
    _ = (context.engine.accountData.updateBirthday(birthday: date.birthday) |> deliverOnMainQueue).startStandalone(error: { [weak context, weak window] error in
        guard let context, let window, context.window === window else { return }
        switch error {
        case .flood:
            showModalText(for: context.window, text: L.login.floodWait)
        case .generic:
            showModalText(for: context.window, text: L.unscoped.unknownError)
        }
    }, completed: { [weak context, weak window] in
        guard let context, let window, context.window === window else { return }
        showModalText(for: window, text: L.birthday.alertAdded)
    })
}

enum EditAccountInfoLoomLibrary {
    static func make(context: any AccountContextProtocol, push: @escaping (ViewController) -> Void) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        let model = EditAccountInfoLoomModel(context: context)
        libraries.implementSource("editAccountInfo.state") { [model] _, call, update in
            let window = context.window
            let pointerObserver = NSObject()
            if let view = call.origin as? LoomView, let screen = LoomScreenController.owner(of: view) {
                screen.images = model.picked
                window.set(mouseHandler: { [weak view, weak screen, weak window, weak model] event in
                    model?.birthdayPointerEditor = nil
                    guard let view, let screen, let window, view.window === window,
                          screen.navigationController?.controller === screen,
                          !hasModals(window), !event.modifierFlags.contains(.control),
                          let editor = window.firstResponder as? NSTextView, editor.isEditable, editor.isDescendant(of: view),
                          view.deepestElement(at: view.convert(event.locationInWindow, from: nil), where: { $0.style.id == "birthday" }) != nil
                    else { return .rejected }
                    model?.birthdayPointerEditor = editor
                    return .rejected
                }, with: pointerObserver, for: .leftMouseDown)
            }
            let disposable = model.observe().start(next: update)
            return { [weak window] in
                window?.remove(object: pointerObserver, for: .leftMouseDown)
                model.birthdayPointerEditor = nil
                disposable.dispose()
            }
        }
        libraries.implementAction("editAccountInfo.save") { args, call in
            guard let (window, canPresent) = model.presentation(call), canPresent() else {
                call.send("saveFinished", [.string("cancelled")])
                return
            }
            let update = context.engine.accountData.updateProfile(firstName: args[0].asString, lastName: args[1].asString, about: args[2].asString) |> ignoreValues
            model.profileSave.perform(signal: update, window: window, canPresent: canPresent, cancelled: {
                call.send("saveFinished", [.string("cancelled")])
            }, failed: { _ in
                call.send("saveFinished", [.string("failed")])
            }, completed: {
                call.send("saveFinished", [.string("saved")])
            })
        }
        libraries.implementAction("editAccountInfo.open") { args, call in
            guard let (window, canPresent) = model.presentation(call), canPresent() else { return }
            let section = args[0].text
            switch section {
            case "username":
                if let controller = LoomScreens.controller("settings.username", context: context) { push(controller) }
            case "phone":
                guard let intro = LoomScreens.controller("settings.phone.intro", context: context) else { return }
                let navigation = MajorNavigationController(type(of: intro), intro, window)
                navigation.alwaysAnimate = true
                navigation._frameRect = NSMakeRect(0, 0, 350, 400)
                navigation.readyOnce()
                let view = call.origin as? LoomView
                showModal(with: navigation, for: window, morphSource: { [weak view] in view?.interactionView(id: section) })
            case "name_color":
                if let peer = model.peer, let controller = LoomScreens.controller("settings.selectcolor.parent", context: context, native: ["peer": peer]) {
                    context.bindings.rootNavigation().push(controller)
                }
            case "personal_channel":
                if let controller = LoomScreens.modal("settings.personalchannel", context: context) {
                    let view = call.origin as? LoomView
                    showModal(with: controller, for: window, morphSource: { [weak view] in view?.interactionView(id: section) })
                }
            case "birthday_privacy":
                if let privacy = model.birthdayPrivacy {
                    if let controller = selectivePrivacySettingsController(context, kind: .birthday, current: privacy, callSettings: nil, phoneDiscoveryEnabled: nil, updated: { updated, _, _, _ in
                        AppActions.perform(.settingsUpdatePrivacy, context, (updated, .birthday))
                    }) {
                        context.bindings.rootNavigation().push(controller)
                    }
                }
            case "chat_automation":
                if let controller = AppActions.perform(.settingsMakeBusinessChatbotController, context) ?? nil {
                    push(controller)
                }
            case "business_hours":
                if let controller = LoomScreens.controller("business.hours", context: context) { push(controller) }
            case "business_location":
                if let controller = LoomScreens.controller("business.location", context: context) { push(controller) }
            case "logout":
                if let controller = LoomScreens.modal("settings.logout", context: context) {
                    let view = call.origin as? LoomView
                    showModal(with: controller, for: window, morphSource: { [weak view] in view?.interactionView(id: section) })
                }
            default:
                break
            }
        }
        libraries.implementAction("editAccountInfo.birthdayPicker") { _, call in
            guard let (window, canPresent) = model.presentation(call), canPresent() else { return }
            let current = model.birthday?.dateForPicker ?? Date()
            guard let calendar = AppActions.perform(.settingsMakeBirthdayCalendarController, context, (current, { date in
                guard canPresent() else { return }
                call.send("birthdayPicked", [.int(Int(date.timeIntervalSince1970))])
            })) ?? nil else { return }
            let view = call.origin as? LoomView
            let event = Control.currentInteractionEvent
            let pointerEditor = event?.type == .leftMouseUp && event?.window === window ? model.birthdayPointerEditor : nil
            model.birthdayPointerEditor = nil
            if let view, let editor = (window.firstResponder as? NSTextView) ?? pointerEditor,
               editor.isEditable, editor.isDescendant(of: view), let calendar = calendar as? LoomModalController {
                let previousClose = calendar.screen.onClose
                calendar.screen.onClose = { [weak editor, weak view, weak window] in
                    previousClose?()
                    guard canPresent(), let editor, let view, let window, editor.window === window,
                          editor.isDescendant(of: view), editor.isEditable,
                          !activeModalControllers(for: window).contains(where: { controller in
                              guard let modal = controller as? ModalViewController else { return false }
                              return modal.handleEvents && !modal.redirectMouseAfterClosing
                          }) else { return }
                    if let focused = window.firstResponder as? NSTextView, focused !== editor, focused.isDescendant(of: view) { return }
                    if window.firstResponder !== editor { _ = window.makeFirstResponder(editor) }
                }
            }
            showModal(with: calendar, for: window, morphSource: { [weak view] in view?.interactionView(id: "birthday") })
        }
        libraries.implementAction("editAccountInfo.setBirthday") { args, call in
            guard let (window, canPresent) = model.presentation(call), canPresent() else {
                call.send("birthdayFinished", [.string("cancelled")])
                return
            }
            let birthday = args[0].asInt.map { Date(timeIntervalSince1970: TimeInterval($0)).birthday }
            model.birthdaySave.perform(signal: context.engine.accountData.updateBirthday(birthday: birthday), window: window, canPresent: canPresent, cancelled: {
                call.send("birthdayFinished", [.string("cancelled")])
            }, failed: { error in
                call.send("birthdayFinished", [.string(error == .flood ? "flood" : "failed")])
            }, completed: {
                call.send("birthdayFinished", [.string(birthday == nil ? "removed" : "saved")])
            })
        }
        libraries.implementAction("editAccountInfo.bioLimit") { args, _ in
            guard let length = args[1].asInt else { return }
            AppActions.perform(.settingsShowPremiumLimit, context, args[0].text == "about" ? .about(length) : .caption(length))
        }
        libraries.implementAction("editAccountInfo.pickPhoto") { args, call in
            guard let (window, canPresent) = model.presentation(call), canPresent() else { return }
            model.pickPhoto(kind: args[0].text, window: window, canPresent: canPresent)
        }
        libraries.implementAction("editAccountInfo.cancelPhoto") { _, _ in
            model.cancelPhoto()
        }
        libraries.implementAction("editAccountInfo.setActive") { args, _ in
            guard case let .bool(active)? = args.first else { return }
            model.setActive(active)
        }
        libraries.implementAction("editAccountInfo.cancelPending") { _, _ in
            model.setActive(false)
            model.acquisition.dispose()
            model.photoAction.dispose()
        }
        return libraries
    }

    static func record(
        peer: TelegramUser,
        cache: CachedUserData?,
        defaultAboutLimit: Int,
        premiumAboutLimit: Int,
        premium: Bool,
        privacy: SelectivePrivacySettings?,
        formattedPhone: String?,
        channel: EnginePeer?,
        avatar: String,
        nameColor: String,
        nameColorWidth: Int?,
        uploadProgress: CGFloat?,
        uploadImage: String?
    ) -> Value {
        let birthdayPrivacy: Value
        switch privacy {
        case .enableEveryone: birthdayPrivacy = .string("enableEveryone")
        case .enableContacts: birthdayPrivacy = .string("enableContacts")
        case .disableEveryone: birthdayPrivacy = .string("disableEveryone")
        case nil: birthdayPrivacy = .null
        }

        let cachedProfile: Value = cache.map { cached in
            .record([
                "about": cached.about.map(Value.string) ?? .null,
                "formattedBirthday": cached.birthday.map { .string($0.formatted) } ?? .null,
                "businessHoursTimeZoneId": cached.businessHours.map { .string($0.timezoneId) } ?? .null,
                "businessLocationAddress": cached.businessLocation.map { .string($0.address) } ?? .null,
            ])
        } ?? .null

        let usernames: [Value] = peer.usernames.map { username in
            .record(["username": .string(username.username), "isActive": .bool(username.isActive)])
        }
        let channelValue: Value = channel.map(channelRecord) ?? .null
        let uploadProgressValue: Value = uploadProgress.map { .double(Double($0)) } ?? .null

        var fields: [String: Value] = [:]
        fields["firstName"] = optionalString(peer.firstName)
        fields["lastName"] = optionalString(peer.lastName)
        fields["cachedProfile"] = cachedProfile
        fields["defaultAboutLimit"] = .int(defaultAboutLimit)
        fields["premiumAboutLimit"] = .int(premiumAboutLimit)
        fields["premium"] = .bool(premium)
        fields["birthdayPrivacy"] = birthdayPrivacy
        fields["username"] = optionalString(peer.username)
        fields["usernames"] = .list(usernames)
        fields["phone"] = optionalString(peer.phone)
        fields["formattedPhone"] = optionalString(formattedPhone)
        fields["channel"] = channelValue
        fields["avatar"] = .string(avatar)
        fields["nameColor"] = .string(nameColor)
        fields["nameColorWidth"] = nameColorWidth.map(Value.int) ?? .null
        fields["uploadProgress"] = uploadProgressValue
        fields["uploadImage"] = optionalString(uploadImage)
        return .record(fields)
    }

    private static func optionalString(_ value: String?) -> Value {
        value.map(Value.string) ?? .null
    }

    private static func channelRecord(_ channel: EnginePeer) -> Value {
        switch channel {
        case let .user(peer):
            return .record(["user": .record([
                "firstName": peer.firstName.map(Value.string) ?? .null,
                "lastName": peer.lastName.map(Value.string) ?? .null,
                "phone": peer.phone.map(Value.string) ?? .null,
                "anonymous": .bool(peer.id.isAnonymousSavedMessages),
            ])])
        case let .legacyGroup(peer):
            return .record(["title": .string(peer.title)])
        case let .channel(peer):
            return .record(["title": .string(peer.title)])
        case let .community(peer):
            return .record(["title": .string(peer.title)])
        case .secretChat:
            return .record([:])
        }
    }
}

final class EditAccountInfoLoomImages: LoomImageSource {
    private var images: [String: CGImage] = [:]

    func set(_ name: String, image: CGImage?) {
        images[name] = image
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("editAccountInfo:")
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

private final class EditAccountInfoLoomModel {
    struct Upload {
        var progress: CGFloat
        var image: CGImage? = nil
    }

    let context: any AccountContextProtocol
    let avatars: LoomPeerAvatars
    let images: EditAccountInfoLoomImages
    let picked: LoomPickedImages
    let profileSave = EditAccountProfileSaveAction()
    let birthdaySave = EditAccountProfileSaveAction()
    let photoAction = EditAccountPhotoAction()
    let acquisition = EditAccountAvatarAcquisition()
    private let upload = Promise<Upload?>(nil)
    private var currentUpload: Upload?
    private var nameColorVersion = 0
    private var uploadName: String?
    private var uploadImage: CGImage?
    private var nameColor: CGImage?
    private(set) var peer: TelegramUser?
    private(set) var birthdayPrivacy: SelectivePrivacySettings?
    private(set) var birthday: TelegramBirthday?
    weak var birthdayPointerEditor: NSTextView?

    init(context: any AccountContextProtocol) {
        self.context = context
        let images = EditAccountInfoLoomImages()
        self.images = images
        self.avatars = LoomPeerAvatars(account: context.account, fallback: images, placeholderFont: { _ in .avatar(22) })
        self.picked = LoomPickedImages(limit: 1, fallback: avatars)
    }

    func setActive(_ active: Bool) {
        profileSave.setActive(active)
        birthdaySave.setActive(active)
        acquisition.setActive(active)
    }

    func presentation(_ call: LoomCall) -> (Window, () -> Bool)? {
        guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view), let window = view.window as? Window, context.window === window else { return nil }
        return (window, { [weak screen, weak window, weak context] in
            guard let screen, let window, let context, let navigation = screen.navigationController else { return false }
            return navigation.controller === screen && screen.view.window === window && context.window === window
        })
    }

    func observe() -> Signal<Value, NoError> {
        let channel = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: context.peerId))
        |> mapToSignal { [context] value -> Signal<EnginePeer?, NoError> in
            guard case let .known(channel?) = value else { return .single(nil) }
            return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: channel.peerId))
        }
        return combineLatest(context.engine.editAccountInfoPeerData(id: context.peerId), channel, context.privacy, appearanceSignal, upload.get())
        |> deliverOnMainQueue
        |> map { [weak self] profile, channel, privacy, appearance, upload in
            guard let self, let peer = profile.peer else { return .null }
            let updateColors = self.peer?.nameColor != peer.nameColor || self.peer?.profileColor != peer.profileColor
            self.peer = peer
            self.birthdayPrivacy = privacy?.birthday
            self.avatars.update([peer])
            let cache = profile.cache
            self.birthday = cache?.birthday
            if updateColors || self.nameColor == nil || self.nameColorIsDark != appearance.presentation.colors.isDark {
                self.images.set("editAccountInfo:nameColor:\(self.nameColorVersion)", image: nil)
                self.nameColorVersion += 1
                self.nameColorIsDark = appearance.presentation.colors.isDark
                self.nameColor = generateSettingsMenuPeerColorsLabelIcon(peer: peer, context: self.context, isDark: self.nameColorIsDark)
                self.images.set("editAccountInfo:nameColor:\(self.nameColorVersion)", image: self.nameColor)
            }
            if self.uploadImage !== upload?.image {
                if let name = self.uploadName { self.picked.remove(name) }
                self.uploadImage = upload?.image
                self.uploadName = upload?.image.map { self.picked.add($0) }
            }
            let premium = self.context.isPremium
            let limits = self.context.premiumLimits
            return EditAccountInfoLoomLibrary.record(peer: peer, cache: cache,
                defaultAboutLimit: Int(limits.about_length_limit_default), premiumAboutLimit: Int(limits.about_length_limit_premium), premium: premium,
                privacy: privacy?.birthday, formattedPhone: peer.phone.flatMap { AppActions.perform(.settingsFormatPhoneNumber, self.context, $0) }, channel: channel,
                avatar: LoomPeerAvatars.name(peer.id), nameColor: "editAccountInfo:nameColor:\(self.nameColorVersion)",
                nameColorWidth: self.nameColor.map { Int($0.backingSize.width) }, uploadProgress: upload?.progress,
                uploadImage: self.uploadName)
        }
        |> distinctUntilChanged
    }

    private var nameColorIsDark = false

    func pickPhoto(kind: String, window: Window, canPresent: @escaping () -> Bool) {
        let canPresent = acquisition.presentationCheck(canPresent)
        if kind == "file" {
            guard let selected = acquisition.start(canPresent: canPresent, selected: { [weak self] (paths: [String]?) in
                guard let self, let path = paths?.first,
                      let decoded = self.acquisition.start(canPresent: canPresent, selected: { [weak self] (image: NSImage?) in
                    guard let self else { return }
                    if let image {
                        self.updatePhoto(.single(image), window: window, canPresent: canPresent)
                    } else {
                        AppActions.perform(.settingsSelectVideoAvatar, self.context, (path, L.videoAvatar.chooseDescProfile, { [weak self] signal in
                            guard canPresent() else { return }
                            self?.updateVideo(signal)
                        }))
                    }
                }) else { return }
                isolatedImage(contentsOf: URL(fileURLWithPath: path), completion: decoded)
            }) else { return }
            SettingsHooks.shared.openMediaFilePanel(window, selected)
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
        currentUpload = value
        upload.set(.single(value))
    }

    private func updatePhoto(_ image: Signal<NSImage, NoError>, window: Window, canPresent: @escaping () -> Bool) {
        startUpload { [context, weak self] isCurrent in
            image |> take(1) |> mapToSignal { image in
                putToTemp(image: image, compress: true) |> take(1)
            } |> mapToSignal { path in
                isolatedImageSignal(URL(fileURLWithPath: path)) |> map { (path, $0) }
            } |> deliverOnMainQueue |> mapToSignal { path, image -> Signal<URL, NoError> in
                guard isCurrent(), canPresent(), let image = image?._cgImage else { return .complete() }
                return Signal { subscriber in
                    let active = Atomic(value: true)
                    guard let controller = AppActions.perform(.settingsMakeSquareCircleEditImageModal, context, (URL(fileURLWithPath: path), image, { url in
                        guard active.swap(false) else { return }
                        subscriber.putNext(url)
                        subscriber.putCompletion()
                    }, {
                        guard active.swap(false) else { return }
                        subscriber.putCompletion()
                    })) ?? nil else {
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    showModal(with: controller, for: window, animationType: .scaleCenter)
                    return ActionDisposable {
                        _ = active.swap(false)
                    }
                }
            } |> castError(UploadPeerPhotoError.self) |> mapToSignal { path -> Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError> in
                guard isCurrent() else { return .complete() }
                self?.setUpload(Upload(progress: 0))
                let resource = LocalFileReferenceMediaResource(localFilePath: path.path, randomId: arc4random64())
                return context.engine.accountData.updateAccountPhoto(resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: nil, mapResourceToAvatarSizes: { resource, representations in
                    mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                })
            }
        }
    }

    private func updateVideo(_ signal: Signal<(SettingsAvatarVideoState, NSImage?), NoError>) {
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
                    self?.setUpload(Upload(progress: 0, image: image?._cgImage))
                    return .single(.progress(0))
                case let .progress(value):
                    return .single(.progress(value * 0.2))
                case let .complete(thumb, video, keyFrame):
                    self?.setUpload(self?.currentUpload ?? Upload(progress: 0.2, image: image?._cgImage))
                    let thumbResource = LocalFileReferenceMediaResource(localFilePath: thumb, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                    let videoResource = LocalFileReferenceMediaResource(localFilePath: video, randomId: arc4random64(), isUniquelyReferencedTemporaryFile: true)
                    return context.engine.peers.updatePeerPhoto(peerId: context.peerId, photo: context.engine.peers.uploadedPeerPhoto(resource: EngineMediaResource(thumbResource)), video: context.engine.peers.uploadedPeerVideo(resource: EngineMediaResource(videoResource)) |> map(Optional.init), videoStartTimestamp: keyFrame, mapResourceToAvatarSizes: { resource, representations in
                        mapResourceToAvatarSizes(engine: context.engine, resource: resource, representations: representations)
                    }) |> map { status in
                        if case let .progress(progress) = status { return .progress(0.2 + progress * 0.8) }
                        return status
                    }
                }
            }
        }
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
                    self.setUpload(Upload(progress: CGFloat(progress), image: self.currentUpload?.image))
                }
            }, error: { [weak self] _ in
                if isCurrent() { self?.setUpload(nil) }
            }, completed: { [weak self] in
                if isCurrent() { self?.setUpload(nil) }
            })
        }
    }
}

private extension TelegramEngine {
    func editAccountInfoPeerData(id: PeerId) -> Signal<(peer: TelegramUser?, cache: CachedUserData?), NoError> {
        account.postbox.peerView(id: id)
        |> map { view in
            (view.peers[view.peerId] as? TelegramUser, view.cachedData as? CachedUserData)
        }
    }
}

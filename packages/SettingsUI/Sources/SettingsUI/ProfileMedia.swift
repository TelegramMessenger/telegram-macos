import LoomTelegramAPI
import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import Foundation; import PlatformServices
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
public final class ProfileMedia: LoomBoundLibrary, LoomPageBackend {
    public convenience init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.init(context: context)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = avatars }

    public func attach(_ screen: LoomScreenController) {
        if LoomSkinHost.token("accountInfoLayout", screen: "settings.editAccountInfo") == 1 { attachAccountPicker(context, screen: screen, images: avatars) }
    }

    static func pickAccountAvatar(context: any AccountContextProtocol, call: LoomCall, kind: String, videoTitle: String) {
        guard let screen = call.ownerScreen else { return }
        let media = screen.hostObject("profile.media") { ProfileMedia(context: context) }
        guard let (window, canPresent) = media.presentation(call), canPresent() else { return }
        media.pickPhoto(kind: kind, videoTitle: videoTitle, window: window, canPresent: canPresent)
    }

    public func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .profile else { return nil }
        let engine = backend.engine, id = engine.account.peerId
        let channel = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: id))
        |> mapToSignal { value -> Signal<EnginePeer?, NoError> in
            guard case let .known(channel?) = value else { return .single(nil) }
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: channel.peerId))
        }
        let user = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id), TelegramEngine.EngineData.Item.Peer.CachedData(id: id))
        let data = combineLatest(user, channel) |> map { pair, channel in (pair.0?._asPeer() as? TelegramUser, pair.1 as? CachedUserData, channel) }
        return observe(data).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .disposeAvatar:
            acquisition.dispose()
            editor.dispose()
        case let .setAvatarActive(active): acquisition.setActive(active)
        case .cancelAvatar:
            editor.set(nil)
            photo.cancel()
        case let .profileLimit(kind, length):
            AppActions.perform(.featureShowPremiumLimit, context, (kind == "about" ? .about(length) : .caption(length), nil))
        case let .pickAvatar(kind, videoTitle):
            guard let (window, canPresent) = presentation(call), canPresent() else { return true }
            pickPhoto(kind: kind, videoTitle: videoTitle ?? "", window: window, canPresent: canPresent)
        case .openProfileColors:
            guard let (_, canPresent) = presentation(call), canPresent(), let peer else { return true }
            LoomScreens.open("settings.selectcolor.parent", context: context, native: ["peer": peer], presentation: .push)
        case .openBirthdayPrivacy:
            guard let (_, canPresent) = presentation(call), canPresent(), let birthdayPrivacy else { return true }
            LoomScreens.open("settings.privacy.selective", context: context, native: ["rule": PrivacyRuleInput(kind: .birthday, current: birthdayPrivacy)])
        case .pickBirthday:
            guard let (window, canPresent) = presentation(call), canPresent() else { return true }
            let current = birthday?.dateForPicker ?? Date()
            let anchored = target == .account
            let source: LoomModalSource = anchored ? call.ownerScreen?.loomView.map { .element("birthday", in: $0) } ?? .automatic : .automatic
            LoomScreens.open("calendar.picker", context: context, state: ["initialDate": .int(Int(current.timeIntervalSince1970)),
                "lowYear": 1900, "canBeNoYear": true, "height": 310], window: context.window, source: source, onClose: { [weak window] in
                guard anchored, canPresent(), let window else { return }
                call.send("birthdayClosed", [.bool(LoomModals.blocksContent(in: window))])
            }) { result in
                guard result.asInt != nil else { return }
                DispatchQueue.main.async { if canPresent() { call.send("birthdayPicked", [result]) } }
            }
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .setBirthday(seconds) = write.fields else { return false }
        guard let (_, canPresent) = presentation(call), canPresent() else {
            call.fail("cancelled")
            return true
        }
        let birthday = seconds.map { Date(timeIntervalSince1970: TimeInterval($0)).birthday }
        backend.complete(call, backend.engine.accountData.updateBirthday(birthday: birthday), error: { $0 == .flood ? "flood" : "failed" })
        return true
    }

    let context: any AccountContextProtocol
    let avatars: any LoomPeerAvatarSource
    let photo: ChatPhoto
    private let target: ChatPhoto.Target
    private let editor = MetaDisposable()
    private let acquisition = EditAccountAvatarAcquisition()
    private var nameColors: Value?
    private(set) var peer: TelegramUser?
    private(set) var birthdayPrivacy: SelectivePrivacySettings?
    private(set) var birthday: TelegramBirthday?

    init(context: any AccountContextProtocol, target: ChatPhoto.Target = .account) {
        self.context = context
        self.target = target
        photo = ChatPhoto.editing(context, target: target)
        avatars = LoomPeerAvatars.make(account: context.account, fallback: photo.images)
    }

    func presentation(_ call: LoomCall) -> (PlatformWindow, () -> Bool)? {
        guard let screen = call.ownerScreen, let window = screen.loomView?.hostWindow, context.window === window else { return nil }
        return (window, { [weak screen, weak window, weak context] in
            guard let screen, let window, let context, let navigation = screen.navigationController else { return false }
            return navigation.controller === screen && screen.view.window === window && context.window === window
        })
    }

    private func observe(_ data: Signal<(TelegramUser?, CachedUserData?, EnginePeer?), NoError>) -> Signal<Value, NoError> {
        combineLatest(data, context.privacy, appearanceSignal, photo.state)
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
                self.nameColors = settingsPeerColorFacts(peer: .user(peer), context: self.context, isDark: self.nameColorIsDark)
            }
            return self.record(peer: peer, cache: cache, channel: channel, upload: upload, privacy: privacy?.birthday)
        }
        |> distinctUntilChanged
    }

    private var nameColorIsDark = false

    private func record(peer: TelegramUser, cache: CachedUserData?, channel: EnginePeer?, upload: ChatPhoto.Progress?, privacy: SelectivePrivacySettings?) -> Value {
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
            "defaultAboutLimit": .int(limits.value(.aboutLength, premium: false)),
            "premiumAboutLimit": .int(limits.value(.aboutLength, premium: true)),
            "premium": .bool(context.isPremium),
            "birthdayPrivacy": birthdayPrivacy,
            "username": peer.username.map(Value.string) ?? Value.null,
            "usernames": .list(usernames),
            "phone": peer.phone.map(Value.string) ?? Value.null,
            "channel": channel.map { .record(LoomPeerRecord.name($0)) } ?? Value.null,
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "nameColors": nameColors ?? .list([]),
            "uploadProgress": (upload?.fraction).map { .double(Double($0)) } ?? Value.null,
            "uploadStage": (upload?.stage).map(Value.string) ?? Value.null,
            "uploadImage": upload?.image.map(Value.string) ?? Value.null,
        ]
    }

    func pickPhoto(kind: String, videoTitle: String, window: PlatformWindow, canPresent: @escaping () -> Bool) {
        editor.set(nil)
        let canPresent = acquisition.presentationCheck(canPresent)
        if kind == "file" {
            guard let selected = acquisition.start(canPresent: canPresent, selected: { [weak self] (result: (String, LoomPixelImage?)?) in
                guard let self, let (path, image) = result else { return }
                if let image {
                    self.updatePhoto(.single(image), canPresent: canPresent)
                } else {
                    AppActions.perform(.featureSelectVideoAvatar, self.context, (path, videoTitle, { [weak self] signal in
                        guard canPresent() else { return }
                        self?.upload(.video(signal))
                    }, nil))
                }
            }) else { return }
            ChatPhoto.choose(in: window, video: true, canPresent: canPresent, selected: selected)
        } else if kind == "customize" {
            guard let selected = acquisition.start(canPresent: canPresent, selected: { [weak self] (chosen: (photo: Signal<LoomPixelImage, NoError>?, video: Signal<VideoAvatarState, NoError>?)) in
                guard canPresent() else { return }
                if let photo = chosen.photo { self?.updatePhoto(photo, canPresent: canPresent) }
                if let video = chosen.video { self?.upload(.video(video)) }
            }) else { return }
            AppActions.perform(.featureShowAvatarConstructor, context, (window, { selected(($0, nil)) }, { selected((nil, $0)) }))
        }
    }

    private func updatePhoto(_ image: Signal<LoomPixelImage, NoError>, canPresent: @escaping () -> Bool) {
        let crop = ChatPhoto.crop(image, context: context, canPresent: canPresent)
        editor.set(crop.start(next: { [weak self] in self?.upload(.photo($0)) }))
    }

    private func upload(_ input: ChatPhoto.Input) {
        guard !acquisition.isDisposed else { return }
        editor.set(nil)
        photo.upload(input, to: target) { [weak context] in
            if let context { LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }
        }
    }

    deinit { editor.dispose() }
}

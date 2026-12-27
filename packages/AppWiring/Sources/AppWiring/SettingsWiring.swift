import FeatureNavigation
import AvatarEditorUI
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import FeatureScreensUI
import Foundation
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomUI
import PeerInfoUI
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramLinks
import TelegramMedia
import TelegramTheme
import ThemeSettings

extension PeerInfoSession: @retroactive SettingsPeerInfoController {}

func installSettings(appUpdateState: @escaping () -> Signal<Value?, NoError>?) {
    SettingsHooks.themePreviewPNG = { Platform.current.pngData(AppTheme.preview($0, wallpaper: $1, backgroundMode: $2)) }
    SettingsHooks.appUpdateState = appUpdateState
    AppActions.register(.chatPreview) { ChatLoomAppearancePreview(context: $0, layout: $1) }
    SettingsHooks.install()
    registerAvatarAppActions()
}

extension LoomAppDataAccountHooks {
    mutating func connectSettingsPages(_ context: any AppAccountContext) {
        passkeys = (PasskeysLoomScreens.initial, PasskeysLoomScreens.authorize)
        privacyRule = (PrivacyRuleDraft.observe, PrivacyRuleDraft.select, PrivacyRuleDraft.exceptions, PrivacyRuleDraft.save)
        privacy = (AccountPrivacySession.observe, AccountPrivacySession.open, AccountPrivacySession.refresh, AccountPrivacySession.timeout)
        profile = .init(ProfileMedia.observe, ProfileMedia.perform, ProfileMedia.birthday)
        themeCatalog = AppearanceAssets.observe
        themeCommand = AppearanceAssets.perform
        previewTheme = AppearanceThemeDraft.observe
        applyTheme = AppearanceThemeDraft.apply
        nightThemes = { [weak context] data in context.map { LoomThemeThumbnails.catalog(data, context: $0) } ?? .complete() }
        nightTheme = LoomThemeThumbnails.preferredTheme
        nightModeChanged = SettingsUI.nightModeChanged
        settingsCatalog = { [weak context] recent in context.map { SettingsAgentSearch.catalog(context: $0, recent: recent) } ?? .complete() }
        openSetting = { [weak context] id, index, call in
            guard let context else { return call.reply() }
            SettingsAgentSearch.openResult(context: context, id: id, index: index, call: call)
        }
        themeDraft = { [manager = context.sharedContext.accountManager] call, title in
            if let title { return AppearanceThemeDraft.upload(call, title: title) }
            let palette = theme.colors.withUpdatedWallpaper(theme.wallpaper.paletteWallpaper)
            let preview = SettingsHooks.themePreviewPNG(palette, theme.wallpaper.wallpaper, theme.backgroundMode)
            return (nil, palette.toString, preview, { cloud in updateThemeInteractivetly(accountManager: manager) { $0.withUpdatedCloudTheme(cloud) } })
        }
        choosePalette = AppearanceThemeDraft.choosePalette
        messagePrivacy = MessageFeeExceptions.commit
        pickAutoremoveChats = { [weak context] timeout, apply in
            guard let context else { return }
            LoomScreens.present("share.modal", context: context, native: ["share": SettingsAutoremoveCallbackObject(context, currentValue: timeout, callback: apply)], window: context.window)
        }
    }
}

private final class SettingsAutoremoveCallbackObject: ShareObject, ShareAutoDeletionPicker {
    private let callback: ([PeerId]) -> Signal<Never, NoError>
    let autoDeletionTimeout: Int32

    init(_ context: any AppAccountContext, currentValue: Int32, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        self.autoDeletionTimeout = currentValue
        self.callback = callback
        super.init(context)
    }

    override var hasCaptionView: Bool { false }
    override var blockCaptionView: Bool { true }
    override var hasFolders: Bool { false }
    override var alwaysEnableDone: Bool { true }
    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> { callback(peerIds) |> castError(String.self) }
    override func possibilityPerformTo(_ peer: Peer) -> Bool { !peer.isSecretChat && !peer.isBot && (peer.isUser || peer.groupAccess.canEditGroupInfo) }
}

func registerAvatarAppActions() {
    AppActions.register(.featureSelectVideoAvatar) { selectVideoAvatar(context: $0, path: $1.path, localize: $1.caption, signal: $1.signal, confirm: $1.confirm) }
    AppActions.register(.featureShowAvatarConstructor) { context, input in
        presentAvatarConstructor(context: context, for: input.window) { makeAvatarVideo($0, updatePhoto: input.photo, updateVideo: input.video) }
    }
}

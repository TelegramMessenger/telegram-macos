import AvatarEditorUI
import CallsUI
import ChannelSettingsUI
import ChatCore
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import GalleryUI
import GroupCallScreenUI
import InAppSettings
import InlineStickerLayer
import InputDataUI
import InstantPageUI
import LocalAnimations
import LockdownDialogs
import LoomCore
import LoomUI
import LottiePlayer
import PeerModerationUI
import PlatformServices
import PollResultsUI
import Postbox
import PremiumUI
import PreviewSenderUI
import QrStudioUI
import SceneEffects
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import WebAppUI

public extension AppHooks {
    internal static func installPages() {
        LottiePlayerView.registerAnimationSlot()
        LockdownDialogsHooks.renderLockFrames = renderLockFrames
        connectSceneEffects()
        FeatureNavigationHooks.hasFeatureModal = hasFeatureModal
        FeatureNavigationHooks.requestUserLocation = LocationNavigation.requestLocation
        connectBrowser()
        WebAppLoomScreens.register()
        InstantPageInlineViews.install()
        connectGallery()
        GalleryHooks.install()
        connectGroupCalls()
        AppActions.register(.featureShowReactionsWindow) { context, input in
            let selected: [EmojiesSectionRowItem.SelectedItem] = input.selected.compactMap {
                switch $0 {
                case let .builtin(emoji): return .init(source: .builtin(emoji), type: .transparent)
                case let .custom(fileId): return .init(source: .custom(fileId), type: .transparent)
                case .stars: return nil
                }
            }
            ReactionsWindowController(context, peerId: input.peerId, selectedItems: selected, react: input.react, onClose: input.onClose, presentation: input.presentation, name: input.name, moveTop: input.window != nil, parentWindow: input.window as? HandlerWindow).show(input.source)
        }
        AppActions.register(.avatarEditorMakeStickerPremiumPreview) { context, _ in StickerPremiumPreview(account: context.account) }
        AppActions.register(.featureAnimatedEmojies) { context, codes in (context as? any AppAccountContext)?.diceCache.animatedEmojies(for: codes) ?? .single([:]) }
        CallsLoomScreens.register()
        WallpaperHooks.makeChatPreview = { context in
            let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, disableSelectAbility: true)
            return ChatLoomAppearancePreview(interaction: interaction, layout: .wallpaper)
        }
        installStars()
        installSelectColors()
        DateSelectorAppActions.install()
        InactiveChannelsAppActions.install()
        ReportAppActions.install()
        BoostHooks.installFeatureInfoAction()
        CommunityLoomScreens.register()
        PreviewSenderChatHooks.install(previewSenderChatHooks())
        PreviewSenderImageEditorHooks.install(previewSenderEditorHooks())
        installPreviewSenderAppActions()
        PollResultsHooks.agentRewrite = { ChatAgentHooks.transformInAccount?($0, $1, .poll, $2) }
        PollResultsHooks.agentGlow = { host, rect, radius in
            let glow = InputDataUIHooks.loomEnvironment(theme).flatMap { ChatAgentGlow(host: host, rect: rect, cornerRadius: radius, environment: $0) }
            return { glow?.finish() }
        }
        connectStories()
        StoriesLoomScreens.register()
        installImageCanvasActions()
        register(.qrStudioMakeEmojiPicker, or: nil) { context, input in
            guard let picker = AppEmojiPicker(context, mode: .emoji, presentation: input.0, glass: true, staticEmojiFilter: input.1, sendEmoji: { emoji, _ in input.2(nil, emoji) }, sendAnimatedEmoji: { sticker, _, _, _, _ in input.2(sticker.file._parse(), nil) }) else {
                return nil
            }
            let chatInteraction = picker.chatInteraction
            return QrStudioEmojiPicker(controller: picker.controller, setSelected: { [weak panel = picker.panel] fileIds, unicode in
                _ = chatInteraction
                let custom = fileIds.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }).map { EmojiesSectionRowItem.SelectedItem(source: .custom($0.key), type: .normal, index: $0.value) }
                let builtin = unicode.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }).map { EmojiesSectionRowItem.SelectedItem(source: .builtin($0.key), type: .normal, index: $0.value) }
                panel?.setSelectedItems(custom + builtin)
            })
        }
    }

    private static func renderLockFrames(scale: Int) -> [LoomPixelImage?] {
        guard let data = LocalAnimatedSticker.menu_lock.data else { return [] }
        let colors = [LottieColor(keyPath: "**", color: .white)]
        let key = LottieAnimationEntryKey(key: .bundle(LocalAnimatedSticker.menu_lock.rawValue), size: CGSize(width: 24, height: 24), backingScale: scale, colors: colors)
        guard let renderer = LottieAnimation(compressed: data, key: key, cachePurpose: .none, colors: colors).initialize() else { return [] }
        return (0...10).map { renderer.renderWaiting(at: Int32($0), timeout: 1)?.image }
    }

    private static func connectSceneEffects() {
        SceneEffectsHooks.install()
        SceneEffectsHooks.customReactionFallbackData = {
            LocalAnimatedSticker.custom_reaction.data
        }
        SceneEffectsHooks.loadCustomReactionFileAndAnimation = { context, fileId, size in
            context.inlinePacksContext.load(fileId: fileId) |> mapToSignal { file in
                guard let file, let emoji = file.customEmojiText else { return .single((file, nil)) }
                return context.reactions.stateValue
                |> take(1) |> mapToSignal { value in
                    guard let animation = value?.reactions.first(where: { $0.value == .builtin(emoji) })?.aroundAnimation?._parse() else {
                        return .single((file, nil))
                    }
                    return context.account.postbox.mediaBox.resourceData(animation.resource)
                    |> take(1)
                    |> map { data in
                        guard data.complete, let bytes = data.read() else { return (file, nil) }
                        let key = LottieAnimationEntryKey(key: .bundle("_status_effect_\(animation.fileId.id)"), size: size, backingScale: System.backingScale.animationScale, mirror: false)
                        return (file, LottieAnimation(compressed: bytes, key: key, cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd))
                    }
                }
            }
        }
        SceneEffectsHooks.inlineStickerContent = { context, fileId, file in
            .init { size in
                let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, checkStatus: true)
                sticker.isPlayable = true
                return sticker
            }
        }
    }

    private static func hasFeatureModal(_ kind: FeatureModalKind, _ modal: ModalPresentable?) -> Bool {
        switch kind {
        case .premiumBoarding:
            return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
        case .previewSender:
            return AttachmentComposer.hasPreviewSenderModal(above: modal)
        }
    }
}

extension StickerPremiumPreview: @retroactive AvatarEditorStickerPremiumPreview {}

extension ChatLoomAppearancePreview: @retroactive WallpaperChatPreview {
    public func update(messages: [Message], presentation: TelegramPresentationTheme) {
        let entries: [ChatHistoryEntry] = messages.map { message in
            .MessageEntry(message, MessageIndex(message), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
        }
        self.update(entries: entries, presentation: presentation)
    }
}

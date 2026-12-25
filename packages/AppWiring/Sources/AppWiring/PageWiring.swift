import AvatarEditorUI
import CallsUI
import ChannelSettingsUI
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import Colors
import EntertainmentUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import GalleryUI
import GroupCallScreenUI
import InAppSettings
import InlineStickerLayer
import InlineStickers
import InputDataUI
import InputView
import InstantPageRendering
import LocalAnimations
import LockdownDialogs
import LoomUI
import LottiePlayer
import PeerModerationUI
import PlatformServices
import Postbox
import PremiumUI
import PreviewSenderUI
import QrStudioUI
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import WebAppUI

public extension AppHooks {
    internal static func installPages() {
        LottiePlayerView.registerAnimationSlot()
        LockdownDialogsHooks.install(lockdownDialogs)
        SceneEffectsHooks.install(sceneEffects)
        FeatureNavigationHooks.install(featureNavigation)
        BrowserHooks.install(browserHooks())
        GalleryHooks.install(galleryHooks())
        GroupCallScreenUIHooks.install(groupCallHooks())
        AppActions.register(.groupCallShowReactionsWindow) { context, input in
            ReactionsWindowController(context, peerId: input.0, selectedItems: [], react: input.1, onClose: input.2, presentation: input.3, name: input.4, moveTop: true, parentWindow: input.5 as? HandlerWindow).show(input.6)
        }
        AppActions.register(.avatarEditorMakeStickerPremiumPreview) { context, _ in StickerPremiumPreview(account: context.account) }
        CallsLoomScreens.register()
        installTranslation()
        WallpaperHooks.install(WallpaperHooks(makeChatPreview: { context in
            let interaction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context, disableSelectAbility: true)
            return ChatLoomAppearancePreview(interaction: interaction, layout: .wallpaper)
        }, animatedEmojies: { context, emojis in
            return context.diceCache.animatedEmojies(for: emojis)
        }))
        installStars()
        installProfilePhotos()
        installSelectColors()
        DateSelectorAppActions.install()
        InactiveChannelsAppActions.install()
        ReportAppActions.install()
        BoostHooks.installFeatureInfoAction()
        PreviewSenderChatHooks.install(previewSenderChatHooks())
        PreviewSenderImageEditorHooks.install(previewSenderEditorHooks())
        installPreviewSenderAppActions()
        installImageCanvasActions()
        AppActions.register(.qrStudioShareImage) { shareQrCode($0, path: $1.0, link: $1.1, window: $1.2) }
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

    internal static func shareQrCode(_ context: any AccountContextProtocol, path: String, link: String, window: PlatformWindow) {
        LoomScreens.present("share.modal", context: context, native: ["share": ShareImageObject(context, .qrCode(path: path, link: link))], window: window)
    }

    static var lockdownDialogs: LockdownDialogsHooks {
        LockdownDialogsHooks(renderLockFrames: { scale in
            guard let data = LocalAnimatedSticker.menu_lock.data else { return [] }
            let colors = [LottieColor(keyPath: "**", color: .white)]
            let key = LottieAnimationEntryKey(key: .bundle(LocalAnimatedSticker.menu_lock.rawValue), size: CGSize(width: 24, height: 24), backingScale: scale, colors: colors)
            guard let renderer = LottieAnimation(compressed: data, key: key, cachePurpose: .none, colors: colors).initialize() else { return [] }
            return (0...10).map { renderer.renderWaiting(at: Int32($0), timeout: 1)?.image }
        })
    }

    static var sceneEffects: SceneEffectsHooks {
        SceneEffectsHooks(
            customReactionFallbackData: {
                LocalAnimatedSticker.custom_reaction.data
            },
            loadCustomReactionFileAndAnimation: { context, fileId, size in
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
                            let key = LottieAnimationEntryKey(key: .bundle("_status_effect_\(animation.fileId.id)"), size: size, backingScale: Int(System.backingScale), mirror: false)
                            return (file, LottieAnimation(compressed: bytes, key: key, cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd))
                        }
                    }
                }
            },
            inlineStickerContent: { context, fileId, file in
                .init { size in
                    let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, checkStatus: true)
                    sticker.isPlayable = true
                    return sticker
                }
            },
            isDefaultStatusesPack: { file in
                isDefaultStatusesPackId(file.emojiReference)
            }
        )
    }

    static func audioPlayer(_ account: @escaping () -> (any AppAccountContext)?) -> AudioPlayerUIHooks {
        var hooks = AudioPlayerUIHooks()
        hooks.focusSearch = { context, text in
            (context.mainShell ?? account()?.mainShell)?.focusSearch(animated: true, text: text)
        }
        return hooks
    }

    static var featureNavigation: FeatureNavigationHooks {
        var hooks = FeatureNavigationHooks()
        hooks.hasFeatureModal = { kind, modal in
            switch kind {
            case .premiumBoarding:
                return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
            case .previewSender:
                return AttachmentComposer.hasPreviewSenderModal(above: modal)
            }
        }
        hooks.requestUserLocation = LocationNavigation.requestLocation
        return hooks
    }

    private static func installTranslation() {
        var hooks = TranslateHooks()
        hooks.richTextInstantPageFromBlocks = { richTextInstantPage(from: outgoingBlocks(fromSelection: $0), media: [:]) }
        hooks.richTextPlainPreview = richTextPlainPreview(from:)
        hooks.richTextCoreBlocks = { coreBlocks(fromOutgoing: richTextOutgoing(from: $0).0) }
        hooks.layoutRichPage = { page, available, collapsedLimit, presentation in
            let webpage = TelegramMediaWebpage(
                webpageId: MediaId(namespace: 0, id: 0),
                content: .Loaded(TelegramMediaWebpageLoadedContent(
                    url: "", displayUrl: "", hash: 0, type: nil,
                    websiteName: nil, title: nil, text: nil,
                    embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                    author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                    image: nil, file: nil, story: nil, attributes: [],
                    instantPage: page
                ))
            )
            let ipTheme = ChatInstantPageTheme.buildInstantPageTheme(for: presentation, isIncoming: true, isBubbled: false)
            let layout = layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: available, horizontalInset: 0, theme: ipTheme)
            let fullHeight = layout.items.map(\.frame.maxY).max() ?? layout.contentSize.height
            var snapped: CGFloat = 0
            for item in layout.items {
                if case let .text(textValue) = item {
                    for line in textValue.textItem.lines {
                        let bottom = textValue.frame.minY + line.frame.maxY
                        if bottom <= collapsedLimit { snapped = max(snapped, bottom) }
                    }
                } else if item.frame.maxY <= collapsedLimit { snapped = max(snapped, item.frame.maxY) }
            }
            return AppTranslateRichLayout(layout: layout, theme: ipTheme, fullHeight: fullHeight, collapsedHeight: snapped > 0 ? snapped + 2 : collapsedLimit)
        }
        hooks.makeRichPreviewSurface = { context in
            guard let rich = ArticlePreview() else { return nil }
            rich.view.layer?.masksToBounds = true
            rich.context = context
            return rich
        }
        TranslateHooks.install(hooks)
    }
}

private final class AppTranslateRichLayout: TranslateRichLayout {
    let layout: InstantPageV2Layout
    let theme: InstantPageTheme
    let fullHeight: CGFloat
    let collapsedHeight: CGFloat

    init(layout: InstantPageV2Layout, theme: InstantPageTheme, fullHeight: CGFloat, collapsedHeight: CGFloat) {
        self.layout = layout
        self.theme = theme
        self.fullHeight = fullHeight
        self.collapsedHeight = collapsedHeight
    }
}

extension StickerPremiumPreview: @retroactive AvatarEditorStickerPremiumPreview {}

extension ArticlePreview: @retroactive TranslateRichPreviewSurface {
    public func update(layout: any TranslateRichLayout) {
        guard let wrapped = layout as? AppTranslateRichLayout else { return }
        update(layout: wrapped.layout, theme: wrapped.theme)
    }
}

extension ChatLoomAppearancePreview: @retroactive WallpaperChatPreview {
    public func update(messages: [Message], presentation: TelegramPresentationTheme) {
        let entries: [ChatHistoryEntry] = messages.map { message in
            .MessageEntry(message, MessageIndex(message), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))
        }
        self.update(entries: entries, presentation: presentation)
    }
}

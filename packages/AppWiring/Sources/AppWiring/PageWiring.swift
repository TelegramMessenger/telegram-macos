import CallsUI
import ChannelSettingsUI
import ChatCore
import ChatExportUI
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import FeatureNavigation
import FeatureScreensUI
import Foundation
import GalleryUI
import GroupCallScreenUI
import InAppSettings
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
import PremiumUI
import PreviewSenderUI
import QrStudioUI
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import WebAppUI

public extension AppHooks {
    internal static func installPages() {
        NotificationReadHooks.reactions = { $0.loomReadNotificationSettings($1) }
        NotificationReadHooks.presentations = { $0.loomReadNotificationSettings($1) }
        NotificationReadHooks.delivered = { $0.loomReadNotificationStatus(isReadOrDeleted, $1) }
        NotificationReadHooks.unread = { $0.loomReadNotificationStatus(isReadOrDeleted, $1) }
        NotificationReadHooks.message = { $0.loomReadNotificationMessage($1) }
        NotificationReadHooks.counts = { $0.loomReadNotificationCounts() }
        sweepExportStaging()
        LottiePlayerView.registerAnimationSlot()
        LockdownDialogsHooks.peerAndContact = { $0.data.peerAndContact($1) }
        LockdownDialogsHooks.renderLockFrames = renderLockFrames
        FeatureNavigationHooks.hasFeatureModal = hasFeatureModal
        connectBrowser()
        WebAppLoomScreens.register()
        InstantPageInlineViews.install()
        GalleryHooks.savedGifs = { $0.loomReadOrderedMedia(listId: Namespaces.OrderedItemList.CloudRecentGifs, limit: Int.max) }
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
        AppActions.register(.featureAnimatedEmojies) { context, codes in (context as? any AppAccountContext)?.diceCache.animatedEmojies(for: codes) ?? .single([:]) }
        CallsLoomScreens.register()
        installStars()
        installSelectColors()
        InactiveChannelsAppActions.install()
        ReportAppActions.install()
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

    private static func hasFeatureModal(_ kind: FeatureModalKind, _ modal: ModalPresentable?) -> Bool {
        switch kind {
        case .premiumBoarding:
            return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
        case .previewSender:
            return AttachmentComposer.hasPreviewSenderModal(above: modal)
        }
    }
}

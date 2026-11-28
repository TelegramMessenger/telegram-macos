import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import NewsUI
import TelegramCore
import TelegramUtils
import TelegramTheme
import ChatUI
import ChatHistoryModel
import ChatModeTypes
import GalleryUI
import ShareUI
import ObjectiveC
import CoreMedia
import CoreText

func isNewsTabShown(appConfiguration: AppConfiguration) -> Bool {
    return isNewsFeedEnabled(appConfiguration: appConfiguration)
}

func installNewsUIHooks() {
    var hooks = NewsHooks(
        openMessage: { context, messageId, recommendation in
            guard let context = context as? AccountContext else { return }
            var focusTarget = ChatFocusTarget(messageId: messageId, string: nil)
            focusTarget.cachedAnchor = true
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(messageId.peerId), focusTarget: focusTarget, newsRecommendationVisit: recommendation.map(NewsRecommendationVisit.init(recommendation:)))
        },
        openPeer: { context, peerId, recommendation in
            guard let context = context as? AccountContext else { return }
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), newsRecommendationVisit: recommendation.map(NewsRecommendationVisit.init(recommendation:)))
        }
    )
    hooks.makePostContent = { context, message, column, report, openPeer in
        guard !message.text.isEmpty || !message.media.isEmpty || message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return nil }
        let presentation = TelegramPresentationTheme(colors: theme.colors, cloudTheme: theme.cloudTheme, search: theme.search, chatList: theme.chatList, tabBar: theme.tabBar, icons: theme.icons, bubbled: false, fontSize: theme.fontSize, wallpaper: theme.wallpaper, emoticonThemes: theme.emoticonThemes, backgroundSize: theme.backgroundSize)
        let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, isLogInteraction: true, disableSelectAbility: true)
        interaction.update(animated: false) { value in value.updatedPeer { _ in message.peers[message.id.peerId] }.updatedMainPeer(message.peers[message.id.peerId]) }
        interaction.reportFeedEvent = report
        interaction.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
        interaction.vote = { id, options, _ in _ = context.engine.messages.requestMessageSelectPollOption(messageId: id, opaqueIdentifiers: options).startStandalone() }
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
        let isRoundVideo = message.media.contains { ($0 as? TelegramMediaFile)?.isInstantVideo == true }
        let layoutColumn = isRoundVideo ? max(282, column) : column
        guard let item = ChatRowItem.item(CGSize(width: layoutColumn + 120, height: 0), from: entry, interaction: interaction, theme: presentation) as? ChatRowItem else { return nil }
        item.forceBackgroundColor = .clear
        _ = item.makeSize(layoutColumn + 120, oldWidth: item.width)
        _ = item.makeSize(min(800, layoutColumn + item.width - item.blockWidth), oldWidth: item.width)
        let cropX = item.defLeftInset - (isRoundVideo ? 1 : 0)
        let cropY = item.defaultContentTopOffset - (isRoundVideo ? 1 : 0)
        let nativeWidth = isRoundVideo ? max(column, item.contentOffset.x - cropX + item.contentSize.width + 1) : column
        let crop = CGRect(x: cropX, y: cropY, width: nativeWidth, height: max(0, item.height - cropY))
        let contentScale = min(1, column / max(1, nativeWidth))
        let contentSize = CGSize(width: column, height: crop.height * contentScale)
        let textOrigin = CGPoint(x: (item.contentOffset.x - crop.minX) * contentScale, y: (item.contentOffset.y - crop.minY) * contentScale)
        let plain = message.media.isEmpty && message.forwardInfo == nil && !message.attributes.contains(where: { $0 is ReplyMessageAttribute || $0 is ReplyMarkupMessageAttribute || $0 is RichTextMessageAttribute })
        var lineBottoms: [CGFloat] = []
        var blockY: CGFloat = 0
        if let text = (item as? ChatMessageItem)?.textLayout {
            for block in text.blocks {
                let height = block.isRevealed ? block.text.layoutSize.height : block.size.height
                for line in block.text.lines {
                    var descent: CGFloat = 0
                    CTLineGetTypographicBounds(line.line, nil, &descent, nil)
                    let bottom = ceil(line.frame.minY + descent)
                    if bottom <= height + 1 { lineBottoms.append(blockY + bottom) }
                }
                blockY += height
            }
        }
        let collapsed = lineBottoms.count > 10 ? min(crop.height, textOrigin.y + lineBottoms[9]) : nil
        let key = "\(message.id)_\(message.stableVersion)_\(message.text.hashValue)_\(message.media.map { $0.id })_\(column)_\(presentation.fontSize)_\(ObjectIdentifier(theme))_\(appAppearance.language.languageCode)"
        return NewsNativePostContent(key: key, size: contentSize, textOrigin: textOrigin, fontSize: presentation.fontSize, collapsedHeight: collapsed.map { $0 * contentScale }, canRevealText: plain, makeView: {
            let view = (item.viewClass() as! TableRowView.Type).init(frame: CGRect(x: -crop.minX, y: -crop.minY, width: item.width, height: item.height))
            view.set(item: item, animated: false)
            view.layoutSubtreeIfNeeded()
            if let chat = view as? ChatRowView {
                chat.backgroundColor = .clear
                chat.layer?.isOpaque = false
                chat.rowView.backgroundColor = .clear
                chat.rowView.layer?.isOpaque = false
                chat.bubbleView.isHidden = true
                chat.rightView.isHidden = true
            }
            if contentScale < 1 {
                let fitted = View(frame: CGRect(origin: .zero, size: contentSize))
                fitted.backgroundColor = .clear
                fitted.autoresizesSubviews = false
                fitted.bounds = CGRect(origin: .zero, size: crop.size)
                fitted.addSubview(view)
                return fitted
            }
            return view
        })
    }
    hooks.openGallery = { context, media, parent, index, source, onViewingEnd in
        let transition = NewsFeedGalleryTransition(source: source, ids: media.indices.map { AnyHashable(ChatHistoryEntryId.mediaId($0, parent)) }, selected: index)
        objc_setAssociatedObject(source, &newsFeedGalleryTransitionKey, transition, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        showGalleryMedia(context: context, medias: media, parent: parent, firstIndex: index, firstStableId: nil, transition, nil, onViewingEnd: onViewingEnd)
    }
    hooks.forward = { context, ids, onCopyLink in
        _ = (context.engine.data.get(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Messages.Message(id: $0) })) |> deliverOnMainQueue).startStandalone(next: { values in
            let messages = ids.compactMap { (values[$0] ?? nil)?._asMessage() }
            guard let first = messages.first, !messages.contains(where: { $0.isCopyProtected() }) else { return }
            let share = ShareMessageObject(context, first, messages)
            share.onCopyLink = onCopyLink
            showModal(with: ShareModalController(share), for: context.window)
        })
    }
    hooks.shareExternally = { url, view, completed in
        NewsExternalShare.show(url: url, from: view, completed: completed)
    }
    NewsHooks.install(hooks)
}

private var newsFeedGalleryTransitionKey: UInt8 = 0

private func newsFeedGalleryTile(in canvas: NSView, at index: Int, matching type: AnyClass) -> NSView? {
    guard index >= 0, index < canvas.subviews.count else { return nil }
    var views = [canvas.subviews[index]]
    while !views.isEmpty {
        if let tile = views.first(where: { $0.isKind(of: type) }) { return tile }
        views = views.flatMap { $0.subviews }
    }
    return nil
}

private final class NewsFeedGalleryTransition: InteractionContentViewProtocol {
    private weak var source: NSView?
    private weak var scroll: NSScrollView?
    private let ids: [AnyHashable]
    private let selected: Int
    private let sourceType: AnyClass
    init(source: NSView, ids: [AnyHashable], selected: Int) { self.source = source; self.scroll = source.enclosingScrollView; self.ids = ids; self.selected = selected; self.sourceType = type(of: source) }
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        guard let index = ids.firstIndex(of: stableId) else { return nil }
        if let canvas = scroll?.documentView, let tile = newsFeedGalleryTile(in: canvas, at: index, matching: sourceType) {
            if !animateIn { tile.scrollToVisible(tile.bounds) }
            return tile
        }
        return index == selected ? source : nil
    }
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
        source?.isHidden = false
        if let index = ids.firstIndex(of: stableId), let canvas = scroll?.documentView { newsFeedGalleryTile(in: canvas, at: index, matching: sourceType)?.isHidden = false }
    }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}
    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? { nil }
    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {}
}

private var newsExternalShareKey: UInt8 = 0

private final class NewsExternalShare: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private let picker: NSSharingServicePicker
    private weak var view: NSView?
    private let completed: () -> Void

    private init(url: URL, view: NSView, completed: @escaping () -> Void) {
        self.picker = NSSharingServicePicker(items: [url])
        self.view = view
        self.completed = completed
        super.init()
        self.picker.delegate = self
    }

    static func show(url: URL, from view: NSView, completed: @escaping () -> Void) {
        let share = NewsExternalShare(url: url, view: view, completed: completed)
        objc_setAssociatedObject(view, &newsExternalShareKey, share, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        share.picker.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> (any NSSharingServiceDelegate)? {
        return self
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { self.releaseFromView() }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        self.completed()
        self.releaseFromView()
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        self.releaseFromView()
    }

    private func releaseFromView() {
        if let view, objc_getAssociatedObject(view, &newsExternalShareKey) as? NewsExternalShare === self {
            objc_setAssociatedObject(view, &newsExternalShareKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

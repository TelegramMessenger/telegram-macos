import Foundation
import InputDataUI
import LockdownDialogs
import ChatHistoryModel
import ChatModeTypes
import HTMLBubbles
import Localization
import LockdownMode
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices
import WidgetSandbox

final class ChatCompactWidgetContent {
    let state: HTMLBubbleState
    let appearance: HTMLBubbleAppearance
    let rightToLeft: Bool
    private let widget: TelegramMediaWidget

    init(widget: TelegramMediaWidget, state: HTMLBubbleState, presentation: TelegramPresentationTheme, incoming: Bool) {
        self.widget = widget
        self.state = state
        appearance = HTMLBubbleStyle.appearance(theme: presentation, incoming: incoming)
        rightToLeft = Platform.current.application.isRightToLeft
    }

    func size(availableWidth: CGFloat) -> CGSize {
        var width = floor(max(availableWidth, 40))
        if widget.width > 0 {
            width = min(width, max(CGFloat(widget.width), HTMLWidgetSize.minimumWidth))
        }
        let size = state.layout(width: width, appearance: appearance)
        let scrollInset = size.width > width + 0.5 ? HTMLBubbleView.scrollIndicatorInset : 0
        return CGSize(width: width, height: max(1, size.height + scrollInset + state.statsReservedHeight))
    }

    func setTimestamp(_ size: CGSize, overlays: Bool) {
        let width = size.width + (widget.canQuery ? 24 : 0)
        state.setWidgetContentSafeArea(timestampSize: CGSize(width: width, height: size.height), overlays: overlays, rightToLeft: rightToLeft)
    }

    func bind(_ item: ChatCompactWidgetMediaItem) {
        let context = item.context
        let message = item.parent
        let interaction = item.chatInteraction
        state.widgetCopyHandler = { [weak context, weak interaction] text in
            guard !message.isCopyProtected(cachedData: interaction?.presentation.cachedData) else { return }
            Platform.current.pasteboard.copy(text)
            if let context { LoomAppUI.toast(text, for: context.window) }
        }
        state.widgetActionHandler = { [weak item] _, action in item?.performWidgetAction(action) }
        state.linkHandler = { [weak item] _, link in item?.open(link, confirm: true) }
        state.failureHandler = { [weak item] in item?.showFileRow() }
        guard state.isWidgetMessage else { return }
        state.widgetRequestHandler = { [weak context, weak customContents = interaction.mode.customChatContents] request, complete in
            guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else { complete(.failure(.notAllowed)); return }
            guard let context else { complete(.failure(.failed)); return }
            let handled = customContents?.widgetRequest(messageId: message.id, data: request.data, completion: { result in
                complete(result.map { WidgetRequestAnswer(result: $0) }.mapError { $0 == .timeout ? .timeout : $0 == .notAllowed ? .notAllowed : .failed })
            }) ?? false
            if handled { return }
            guard !request.wallet || ChatNavigationHooks.shared.widgetWalletAvailable(context) else { complete(.failure(.notAllowed)); return }
            _ = context.engine.messages.requestBotWidgetQueryAnswer(messageId: message.id, data: Data(request.data.utf8), queryType: .data(withWallet: request.wallet)).start(next: { data in
                complete(.success(WidgetRequestAnswer(result: data.flatMap { String(data: $0, encoding: .utf8) })))
            }, error: { error in
                complete(.failure(error == .timeout ? .timeout : error == .rateLimited ? .rateLimited : .failed))
            })
        }
        state.widgetWalletHandler = { [weak context] call, complete in
            guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else { complete(.failure(.notAllowed)); return }
            guard let context else { complete(.failure(.failed)); return }
            HTMLWidgetWallet.open(context, message, call, complete)
        }
        HTMLWidgetPublicData.shared.attach(state: state, widget: widget, account: context.account, messages: context.engine.messages, messageId: message.id)
    }

    var canQuery: Bool { widget.canQuery }
}

final class ChatCompactWidgetMediaItem: ChatCompactMediaItem, HTMLTwidgetRow {
    static let sourcePrefix = "chatwidget:"
    let widget: ChatCompactWidgetContent
    override var widgetContent: ChatCompactWidgetContent? { widget }
    var htmlTwidgetState: HTMLBubbleState { widget.state }
    var htmlTwidgetAppearance: HTMLBubbleAppearance { widget.appearance }
    var htmlTwidgetWidth: CGFloat { geometry.media.width }
    private var sizeUpdateScheduled = false

    var networkNotice: String? {
        widget.canQuery && chatInteraction.mode.customChatContents?.kind.isLocalConversation != true ? L.chatHTML.rowItemNetworkWarning : nil
    }

    func showNetworkNotice() {
        if let networkNotice { LoomAppUI.toast(networkNotice, for: context.window) }
    }

    var networkNoticeOrigin: CGPoint {
        let frame = geometry.media
        let stamp = geometry.stamp
        let besideStamp = widget.rightToLeft ? stamp.maxX + 4 : stamp.minX - 24
        let x = pill != nil && stamp.intersects(frame) ? besideStamp : frame.maxX - 24
        return CGPoint(x: x, y: frame.maxY - 24)
    }

    static func makeWidget(_ size: CGSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme) -> ChatCompactWidgetMediaItem? {
        guard case let .MessageEntry(message, _, read, renderType, type, _, data) = entry,
              case let document = HTMLDocumentBubbles.document(in: message),
              let widget = message.media.first as? TelegramMediaWidget ?? document.map({ TelegramMediaWidget(width: 440, height: 0, payload: Data($0.resource.id.stringRepresentation.utf8)) }),
              !widget.payload.isEmpty, LockdownMode.effectiveRule(for: .miniApps, scope: .baseline) == .allow,
              ChatCompactRowHelpers.mediaEligible(message, data: data, interaction: interaction) else { return nil }
        let context = interaction.interactionContext
        let widgetContext = document != nil ? nil : HTMLWidgetContext(accountPeerId: context.account.peerId, basePath: context.account.basePath, message: message, widget: widget,
                                              locale: appCurrentLanguage.languageCode, viewer: context.myPeer as? TelegramUser, isPremium: context.isPremium,
                                              walletAvailable: ChatNavigationHooks.shared.widgetWalletAvailable(context))
        let state = HTMLWidgetStore.shared.state(mediaBox: context.account.postbox.mediaBox, message: message, widget: widget, context: widgetContext, document: document)
        guard !state.pageFailed else { return nil }
        let content = ChatCompactWidgetContent(widget: widget, state: state, presentation: presentation, incoming: message.isIncoming(context.account, renderType == .bubble))
        return prepare {
            ChatCompactWidgetMediaItem(size, entry: entry, message: message, interaction: interaction, presentation: presentation, read: read, type: type, widget: content)
        }
    }

    private init?(_ size: CGSize, entry: ChatHistoryEntry, message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                  read: Bool, type: ChatItemType, widget: ChatCompactWidgetContent) {
        self.widget = widget
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, messages: [message], captionMessage: message.text.isEmpty ? nil : message,
                   captionEntry: entry, read: read, type: type, first: entry, widget: widget)
    }

    func contentSizeChanged() {
        guard !sizeUpdateScheduled, abs(widget.size(availableWidth: htmlTwidgetWidth).height - geometry.media.height) > 0.5 else { return }
        sizeUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sizeUpdateScheduled = false
            let previousHeight = self.height
            _ = self.makeSize(self.oldWidth, oldWidth: self.oldWidth)
            if abs(self.height - previousHeight) > 0.5 { self.noteHeightOfRow() }
        }
    }

    func open(_ link: String, confirm: Bool = false) {
        ChatHistoryLink.execute(inapp: ChatHistoryLink.inApp(for: link as NSString, context: context, peerId: parent.id.peerId, messageId: parent.id, openInfo: chatInteraction.openInfo, confirm: confirm))
    }

    func showFileRow() {
        guard let history = owner as? ChatLoomHistoryModel, history.optionalItem(at: index) === self,
              let row = ChatCompactAttachmentItem.make(history.frame.size, entry: entry, interaction: chatInteraction, presentation: presentation) else { return }
        _ = row.makeSize(history.rowOwnerWidth, oldWidth: 0)
        history.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(index, row)], state: .saveVisible(.upper, false)))
    }

    func performWidgetAction(_ action: HTMLWidgetAction) {
        guard LockdownMode.effectiveRule(for: .miniApps, scope: .extended) != .never else { return }
        switch action {
        case let .openLink(url):
            ChatHistoryLink.execute(inapp: ChatHistoryLink.external(link: url.absoluteString, true))
        case let .openTelegramLink(url):
            if url.host == "t.me", url.path.hasPrefix("/@id"), let rawId = Int64(url.path.dropFirst("/@id".count)), rawId > 0 {
                let peerId = PeerId(rawId)
                confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle,
                                        information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks,
                                        useLoomCaption: true) { [weak self] confirmed in
                    if confirmed { self?.chatInteraction.openInfo(peerId, peerId.namespace != Namespaces.Peer.CloudUser, nil, nil) }
                }
                return
            }
            open(url.absoluteString)
        }
    }
}

final class ChatDrawnWidgetControl: LoomHostedControl {
    private let content: HTMLInteractiveBubble
    private weak var owner: ChatLoomDrawnRows?
    private weak var item: ChatCompactWidgetMediaItem?
    private let key: Int

    static func make(owner: ChatLoomDrawnRows, source: String, size: CGSize) -> ChatDrawnWidgetControl? {
        guard source.hasPrefix(ChatCompactWidgetMediaItem.sourcePrefix),
              let key = Int(source.dropFirst(ChatCompactWidgetMediaItem.sourcePrefix.count)),
              let item = owner.rowItem?(key) as? ChatCompactWidgetMediaItem else { return nil }
        return ChatDrawnWidgetControl(owner: owner, key: key, item: item, size: size)
    }

    private init?(owner: ChatLoomDrawnRows, key: Int, item: ChatCompactWidgetMediaItem, size: CGSize) {
        guard let content = HTMLInteractiveBubble() else { return nil }
        self.content = content
        self.owner = owner
        self.key = key
        super.init(content.view)
        apply(item, size: size)
    }

    override func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let item = owner?.rowItem?(key) as? ChatCompactWidgetMediaItem else { return }
        apply(item, size: element.frame.size)
    }

    private func apply(_ item: ChatCompactWidgetMediaItem, size: CGSize) {
        content.copyProtected = item.parent.isCopyProtected(cachedData: item.chatInteraction.presentation.cachedData)
        guard self.item !== item || content.view.frame.size != size else { return }
        if self.item !== item {
            self.item = item
            item.widget.bind(item)
            content.onContentChanged = { [weak item] _, _ in item?.contentSizeChanged() }
        }
        content.view.setFrameSize(size)
        content.update(state: item.widget.state, appearance: item.widget.appearance, maxWidth: size.width)
    }
}

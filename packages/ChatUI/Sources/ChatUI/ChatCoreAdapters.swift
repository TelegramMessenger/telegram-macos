import ChatCore
import ChatMessageContent
import Localization
import ChatHistoryModel
import ChatHistoryPosition
import HostedRows
import InputDataUI
import TelegramCore
import SwiftSignalKit
import LoomUI
import TelegramContext
import TelegramMedia
import TelegramTheme

private let installChatCoreHooksOnce: Void = {
    ChatCoreBundle.overrideBundle = Bundle.module
    Hosts.current.routeFocusedEvents(ChatCompactLoomWidgetItem.focusedEventRoute)
}()

func installChatCoreHooksIfNeeded() {
    _ = installChatCoreHooksOnce
    installChatMessageContentHooksIfNeeded()
}

extension ChatInteraction {
    typealias WarningLayouts = Atomic<[Bool: (CGFloat, TelegramPresentationTheme, TelegramLocalization, LoomFontFamily, ChatUnsupportedPapercutLayout)]>

    func warningLayout(width: CGFloat, presentation: TelegramPresentationTheme, bubbled: Bool) -> ChatUnsupportedPapercutLayout {
        installChatCoreHooksIfNeeded()
        let layouts = compactWarningLayoutsStorage as? WarningLayouts ?? WarningLayouts(value: [:])
        if compactWarningLayoutsStorage == nil { compactWarningLayoutsStorage = layouts }
        let language = appCurrentLanguage, fonts = PresentationTheme.current.fonts
        if let entry = layouts.with({ $0[bubbled] }), entry.0 == width, entry.1 === presentation, entry.2 === language, entry.3 == fonts { return entry.4 }
        let layout = ChatCompactUnsupportedItem.makeLayout(presentation: presentation, isBubbled: bubbled)
        layout.measure(width: width)
        let value = (width, presentation, language, fonts, layout)
        _ = layouts.modify { $0.merging([bubbled: value]) { _, current in current } }
        return layout
    }

    public var mediaSendFlight: ChatMediaSendFlight? {
        get { sendFlight as? ChatMediaSendFlight }
        set { sendFlight = newValue }
    }
}

extension ChatInteraction {
    func toggleSelection(of targets: [EngineRawMessage], selected: Bool?) {
        withToggledSelectedMessage { current in
            let selected = selected ?? !targets.allSatisfy { current.isSelectedMessageId($0.id) }
            return targets.reduce(current) { current, message in
                current.isSelectedMessageId(message.id) == selected ? current : current.withToggledSelectedMessage(message.id)
            }
        }
    }
}

extension ChatLoomHistoryListHost {
    public func surfaceScrollsHorizontally(atWindowPoint windowPoint: NSPoint) -> Bool {
        list.scrollsHorizontally(atWindowPoint: windowPoint)
    }

    public func surfaceHistoryDetached() {
        list.interaction.native?.historyDetached()
    }

    public func surfaceDrawnInteractionRegion(for item: HostedRowItem, innerId: AnyHashable) -> InteractionContentAnchor.Region? {
        list.drawnInteractionRegion(for: item, innerId: innerId)
    }

    public func surfaceDrawnFile(atWindow point: NSPoint) -> QuickPreviewTarget? {
        list.drawnFile(atWindow: point)
    }

    public var surfaceHasLoomScroll: Bool { true }

    public func surfaceLoomOffsets(scale: PixelScale, rowCount: Int) -> (model: Px, presented: Px)? {
        guard rowCount > 0, let scroll = list.scrollElement, let top = surfaceContentTop else { return nil }
        let modelOffset = scale.px(Double(-top))
        let residual = surfaceView.visualScrollOffset(of: scroll).y - surfaceView.restingScrollOffset(of: scroll)
        return (modelOffset, modelOffset + scale.px(Double(residual)))
    }

    public func surfaceLoomDistance(for target: Px, scale: PixelScale) -> CGFloat? {
        guard let scope = list.rowScope, let scroll = surfaceView.scrollView(scope) else { return nil }
        let loomTarget = CGFloat(scale.points(target)) + list.insets.top + scroll.contentLead
        return max(0, scroll.maxScrollOffset - loomTarget)
    }
}

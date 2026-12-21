import ChatCore
import ChatDrawnRows
import Foundation
import HostedRows
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme

extension ChatLoomDrawnService {
    static func presentation(of item: HostedRowItem) -> TelegramPresentationTheme? {
        switch item {
        case let item as ChatHistoryDateSeparator: return item.presentation
        case let item as ChatLoomHistoryTopicItem: return item.presentation
        case let item as ChatHistoryMessageRow: return item.presentation
        case let item as ChatCompactEventLogServiceItem: return item.presentation
        default: return nil
        }
    }

    static func date(_ item: ChatLoomHistoryDateItem, width: CGFloat, height: CGFloat, hidden: Bool, counter: LoomHostTextLayout?) -> Self? {
        var result = Self(kind: .date, requiresEnabledFamilies: false)
        guard !hidden, let text = item.text.service else { return result }
        guard let frames = dateFrames(textSize: text.size, counterSize: counter?.size, width: width, height: height,
                                      vertical: item.monoforumState == .vertical, list: !item.isBubbled, floating: false, expanded: false) else { return nil }
        let pill = frames.pill
        result.layers.append(.fill(pill, item.presentation.chatServiceItemColor, radius: frames.radius))
        result.layers.append(.preparedText("d", text, frames.text.offsetBy(dx: pill.minX, dy: pill.minY).origin))
        if let counter, let frame = frames.counter {
            result.layers.append(.preparedText("c", counter, frame.offsetBy(dx: pill.minX, dy: pill.minY).origin))
        }
        result.regions.append((.datePill, pill))
        result.accessibilityLabel = item.chatInteraction == nil ? nil : item.accessibilityLabel
        return result
    }

    static func topic(_ item: ChatLoomHistoryTopicItem, width: CGFloat, height: CGFloat, hidden: Bool) -> Self {
        guard let text = item.text.service else { return Self(kind: .topic, requiresEnabledFamilies: false) }
        var result = topic(item, textSize: text.size, width: width, height: height, hidden: hidden) { .preparedText("t", text, $0) }
            ?? Self(kind: .topic)
        result.requiresEnabledFamilies = false
        return result
    }

    private static func topic(_ item: ChatLoomHistoryTopicItem, textSize: CGSize, width: CGFloat, height: CGFloat, hidden: Bool, textLayer: (CGPoint) -> Layer) -> Self? {
        guard item.context != nil, case let .topicSeparator(_, type, _, _) = item.entry else { return nil }
        var result = Self(kind: .topic)
        let presentation = item.presentation
        let isTopic: Bool
        if case .topic = type { isTopic = true } else { isTopic = false }
        let appearance: [String: Value] = ["dark": .bool(presentation.colors.isDark), "allowsBlur": .bool(item.allowsBlur),
            "serviceBlur": .bool(presentation.shouldBlurService), "bubbled": .bool(presentation.bubbled),
            "wallpaper": .bool(presentation.backgroundMode.hasWallpaper)]
        guard let frames = topicFrames(textSize: textSize, width: width, height: height, isTopic: isTopic,
                                       vertical: item.entry.additionalData.monoforumState == .vertical, appearance: appearance),
              width.isFinite, width > 0, width <= 8192 else { return nil }
        result.layers.append(.separatorLine(frames.line, presentation.chatServiceItemColor))
        guard !hidden else { return result }
        result.regions.append((.topic, CGRect(x: 0, y: 0, width: width, height: height)))
        result.accessibilityLabel = item.interaction == nil ? nil : item.accessibilityLabel

        result.layers.append(.component("topicBackdrop", frames.background, .record([
            "serviceColor": .string(ChatLoomTextBubble.color(presentation.chatServiceItemColor)),
            "style": .string(frames.style), "material": .string(frames.material)
        ])))
        result.layers.append(textLayer(frames.text))
        result.layers.append(.component("topicChevron", frames.chevron, .string(ChatLoomTextBubble.color(item.color))))
        result.layers.append(.asset(isTopic ? .topicIcon : .topicAvatar, frames.animation))
        return result
    }

    static func service(_ item: any ChatHistoryServiceRow, width: CGFloat) -> Self? {
        let text = item.serviceText
        let layout = item.serviceLayout(width: width, textSize: text.layoutSize)
        let frame = layout.frame("text")
        guard ChatLoomDrawnRecord.validRect(frame) else { return nil }
        var result = Self(kind: .service)
        let interactive = interactiveText(item)
        let pill = interactive ? CGRect(origin: .zero, size: frame.size) : frame
        result.layers = [.component("pill", pill, item.servicePill), .text("s", text, pill.origin)]
        if interactive {
            result.layers = [.clip(frame, radius: 0, result.layers, press: layout.dimension("press"), key: "text")]
        }
        result.regions.append((.text, frame))
        if layout["wallet"]?.asList != nil {
            result.layers.append(.walletTransfer(layout.frame("wallet")))
        }
        if layout["reactions"]?.asList != nil {
            result.layers.append(.reactions(layout.frame("reactions")))
            result.families.insert(.reactions)
        }
        return result
    }

    static func userInfo(_ item: ChatLoomHistoryUserInfoItem, width: CGFloat, height: CGFloat) -> Self {
        var result = Self(kind: .userInfo, requiresEnabledFamilies: false)
        var layout = item.layout
        let card = ChatLoomHistoryUserInfoItem.plan("place", [.record(layout), .double(width), .double(height)]).frame("rect")
        guard ChatLoomDrawnRecord.validRect(card) else { return result }
        let theme = item.presentationTheme
        layout["lite"] = .bool(item.liteBlur)
        layout["serviceBlur"] = .bool(theme.shouldBlurService)
        layout["textColor"] = .string(ChatLoomTextBubble.color(theme.colors.text))
        layout["serviceText"] = .string(ChatLoomTextBubble.color(theme.chatServiceItemTextColor))
        layout["fill"] = .string(ChatLoomTextBubble.color(theme.chatServiceItemColor))
        layout["tint"] = .string(ChatLoomTextBubble.color(theme.blurServiceColor))
        let content = Layer.component("userInfo", card, .record(layout))
        result.layers = [.clip(card, radius: layout.dimension("radius"), [content], press: layout.dimension("press"), key: "userInfo")]
        if layout.dimension("groups") > 0 { result.regions.append((.commonGroups, card)) }
        return result
    }

    static func handles(_ item: HostedRowItem) -> Bool {
        item is ChatHistoryDateSeparator || item is ChatLoomHistoryHeaderItem || item is ChatLoomUnreadRowItem
            || item is ChatLoomHistoryTopicItem || item is ChatHistoryServiceRow || item is ChatLoomHistoryUserInfoItem
            || item is ChatCompactEventLogServiceItem
    }

    static func candidate(_ row: HostedRowItem?, owner: ChatLoomDrawnRows?, width: ChatLoomHistoryList.DrawnWidth?,
                          theme: (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)?,
                          palette: Int?, eligible: Bool) -> ChatLoomDrawnRows.Candidate? {
        guard let row, handles(row), let owner, owner.families.contains(.service), (eligible || row is ChatHistoryServiceRow), let width, let theme,
              let palette, theme.identity == palette, let presentation = presentation(of: row) else { return nil }
        guard width.isSettled, row.oldWidth == width.points else { return .staleWidth }
        let filter = presentation.contentFilter
        let filterID: AnyHashable? = filter.isIdentity ? nil : AnyHashable(filter)
        guard presentation.colors == theme.presentation.colors, presentation.fontSize == theme.presentation.fontSize,
              presentation.fonts.id == theme.presentation.fonts.id, filterID == theme.filterID else { return nil }
        let hidden = owner.floatingServices.contains(ObjectIdentifier(row))
        let made = make(row, width: width.points, hidden: hidden)
        return made.map { .service($0) }
    }

    static func make(_ row: HostedRowItem, width: CGFloat, hidden: Bool = false) -> Self? {
        guard width.isFinite, width > 0, row.oldWidth == width else { return nil }
        let height = ChatLoomHistoryList.height(row)
        switch row {
        case let item as ChatLoomHistoryHeaderItem:
            return header(item, width: width)
        case let item as ChatLoomUnreadRowItem:
            return unread(item, width: width, height: height)
        case let item as ChatLoomHistoryDateItem:
            return date(item, width: width, height: height, hidden: hidden, counter: nil)
        case let item as ChatLoomHistoryTopicItem:
            return topic(item, width: width, height: height, hidden: hidden)
        case let item as ChatHistoryServiceRow:
            return service(item, width: width)
        case let item as ChatCompactEventLogServiceItem:
            return item.drawn(width: width)
        case let item as ChatHistoryContentFallbackItem:
            return item.drawn()
        default:
            return nil
        }
    }

    @discardableResult
    static func perform(_ region: Region, item: HostedRowItem, local: CGPoint? = nil) -> Bool {
        switch (region, item) {
        case let (.text, item as ChatCompactEventLogServiceItem):
            guard let local else { return false }
            return item.openLink(at: local)
        case let (.commonGroups, item as ChatLoomHistoryUserInfoItem):
            item.openCommonGroups()
        case let (.topic, item as ChatLoomHistoryTopicItem):
            guard let interaction = item.interaction, case let .topicSeparator(_, type, _, _) = item.entry else { return false }
            interaction.updateChatLocationThread(type.threadId)
        case let (.datePill, item as ChatHistoryDateSeparator):
            item.activateDate()
        case let (.logAvatar, item as ChatCompactEventLogServiceItem):
            item.openAuthor()
        case let (.updateApp, item as ChatCompactUnsupportedItem):
            item.updateApp()
        default:
            return false
        }
        return true
    }

    static func mediaControl(owner: ChatLoomDrawnRows, source: String, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        let rest = source.dropFirst(sourcePrefix.count)
        guard let colon = rest.firstIndex(of: ":"), let key = Int(rest[..<colon]),
              owner.registration(for: key)?.families.contains(.service) == true,
              let row = owner.rowItem?(key) else { return nil }
        guard rest[rest.index(after: colon)...] == "walletTransfer", #available(macOS 10.15, *),
              let item = row as? ChatLoomHistoryServiceItem, let data = item.walletTransferData else { return nil }
        return ChatLoomWalletTransferControl(owner: owner, key: key, item: item, data: data, size: size)
    }
}

extension ChatLoomHistoryList {
    func syncDrawnStickRows(floating: Set<ObjectIdentifier>) {
        guard let owner = drawnRows else { return }
        guard owner.floatingServices != floating else { return }
        let changed = owner.floatingServices.symmetricDifference(floating)
        owner.floatingServices = floating
        var keys = Set<Int>()
        for key in owner.realizedKeyView {
            if let item = item(for: key), changed.contains(ObjectIdentifier(item)) { keys.insert(key) }
        }
        if !keys.isEmpty { republishDrawn(keys: keys) }
    }

    func showsDrawnStick(_ item: HostedRowItem) -> Bool {
        guard let owner = drawnRows else { return false }
        return !owner.floatingServices.contains(ObjectIdentifier(item))
    }
}

extension ChatLoomDrawnCard {
    static func handles(_ item: HostedRowItem) -> Bool {
        item is ChatCompactActivityItem || item is ChatCompactAssistantWidgetItem
    }

    static func make(_ row: HostedRowItem, width: CGFloat, env: Env = .detached) -> Self? {
        guard width.isFinite, width > 0, row.oldWidth == width else { return nil }
        let height = ChatLoomHistoryList.height(row)
        if let item = row as? ChatCompactAssistantWidgetItem { return assistantWidget(item, width: width, height: height, env: env) }
        if let item = row as? ChatCompactActivityItem { return activity(item, width: width, height: height, env: env) }
        return nil
    }

    @discardableResult
    static func perform(_ region: String, item: HostedRowItem) -> Bool {
        if let item = item as? ChatCompactStoryMentionItem { return region == ChatCompactStoryMentionItem.openRegion && item.open() }
        if let item = item as? ChatCompactGiftCardItem { return item.perform(region) }
        if let item = item as? ChatCompactActionCardItem { return item.perform(region) }
        if let item = item as? ChatCompactPhotoUpdateItem { return region == ChatCompactPhotoUpdateItem.openRegion && item.open() }
        if let item = item as? ChatCompactAssistantWidgetItem { return performAssistantWidget(region, item: item) }
        if let item = item as? ChatCompactActivityItem { return performActivity(region, item: item) }
        return false
    }

    static func candidate(_ row: HostedRowItem?, key: Int, list: ChatLoomHistoryList, owner: ChatLoomDrawnRows?, width: ChatLoomHistoryList.DrawnWidth?,
                          theme: (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)?,
                          palette: Int?, eligible: Bool) -> ChatLoomDrawnRows.Candidate? {
        guard let row, let owner, owner.families.contains(.activityRows), eligible, let width, let theme,
              let palette, theme.identity == palette,
              let presentation = (row as? ChatCompactActivityItem)?.presentation ?? (row as? ChatCompactAssistantWidgetItem)?.presentation else { return nil }
        guard width.isSettled, row.oldWidth == width.points else { return .staleWidth }
        let filter = presentation.contentFilter
        let filterID: AnyHashable? = filter.isIdentity ? nil : AnyHashable(filter)
        guard presentation.colors == theme.presentation.colors, presentation.fontSize == theme.presentation.fontSize,
              presentation.fonts.id == theme.presentation.fonts.id, filterID == theme.filterID else { return nil }
        let state = owner.cardState
        state.list = list
        return make(row, width: width.points, env: Env(key: key, state: state)).map { .card($0) }
    }
}

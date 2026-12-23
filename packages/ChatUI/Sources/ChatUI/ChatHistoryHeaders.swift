import ChatDrawnRows
import Foundation
import FoundationUtils
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils

final class ChatHistoryHeaders: ChatHistoryPins {
    private var assets: ChatLoomDrawnServiceAssets?
    private var ink: PlatformColor = .black
    private var line: CGFloat = 0
    private var floating = Set<Int>()
    private var hidingScheduled = false
    private let countRequest = MetaDisposable()

    deinit { countRequest.dispose() }

    func setLine(_ line: CGFloat) {
        guard self.line != line else { return }
        self.line = line
        update()
    }

    override func update() {
        guard let list else { return }
        let items = list.lastList
        let rows = items.indices.reversed().compactMap { index in (items[index] as? ChatLoomHistorySeparatorItem).map { (row: items.count - 1 - index, item: $0) } }
        guard let first = rows.last?.item, let screen = screen ?? open(first, over: list) else { return show(.null, []) }
        let presentation = items.lazy.compactMap { ($0 as? ChatHistoryMessageRow)?.presentation ?? ($0 as? ChatHistoryDateSeparator)?.presentation }.first ?? first.presentation
        screen.presentationOverride = presentation
        let lite = TelegramUtilsHooks.shared.isLite
        ink = lite(.blur) ? presentation.chatServiceItemTextColor : presentation.colors.text
        let page: Value = .record([
            "w": .double(list.view.bounds.width), "line": .double(line), "fontSize": .double(presentation.fontSize), "ink": color(ink),
            "vertical": .bool(first.entry.additionalData.monoforumState == .vertical), "list": .bool(!presentation.bubbled),
            "allowsBlur": .bool(!lite(.blur)), "lite": .bool(lite(.animations)), "reduceMotion": .bool(Platform.current.accessibility.reduceMotion),
            "nativeGlass": .bool(System.liquidGlass), "forceBlur": .bool(false), "dark": .bool(presentation.colors.isDark), "systemDark": .bool(theme.colors.isDark),
            "glassColor": color(presentation.colors.background), "serviceColor": color(presentation.chatServiceItemColor),
            "serviceBlur": .bool(presentation.shouldBlurService), "bubbled": .bool(presentation.bubbled), "wallpaper": .bool(presentation.backgroundMode.hasWallpaper),
            "date": .record(LoomRecord(ChatLoomDrawnService.dateMetrics)), "metrics": .record(LoomRecord(ChatLoomDrawnService.topicMetrics)),
            "topicInset": .double(ChatHistoryMetrics.current.topicTitleWidthInset)
        ])
        show(page, rows.map { row, item in
            let key = list.key(for: item), date = item as? ChatLoomHistoryDateItem
            return .record([
                "id": .string(String(key)), "key": .int(key), "row": .int(row), "h": .double(ChatLoomHistoryList.height(item)),
                "kind": .string(date == nil ? "topic" : "date"), "title": .string(item.accessibilityLabel ?? ""), "enabled": .bool(item.interaction != nil),
                "counts": .bool(date?.messageCountLocation != nil), "forum": .bool(item.kind == .forumTopic), "icon": icon(item, key: key)
            ])
        })
    }

    private func color(_ color: PlatformColor) -> Value { .string(ChatLoomTextBubble.color(color)) }

    private func icon(_ item: ChatLoomHistorySeparatorItem, key: Int) -> Value {
        guard let topic = item as? ChatLoomHistoryTopicItem else { return .null }
        if topic.kind == .forumTopic { return ChatLoomDrawnService.topicIconSource(topic, key: key, color: ink, assets: assets) }
        return .record(["image": .string(ChatLoomDrawnServiceAssets.name(.topicAvatar, key: key, item: topic))])
    }

    private func show(_ page: Value, _ headers: [Value]) {
        publish("headers", .list(headers))
        publish("page", page)
        screen?.view.updateNow()
    }

    private func open(_ item: ChatLoomHistorySeparatorItem, over list: ChatLoomHistoryList) -> LoomEmbeddedScreen? {
        let assets = ChatLoomDrawnServiceAssets(rowForKey: { [weak list] in list?.item(for: $0) }, topicColor: { [weak self] in self?.ink ?? $0.drawnTopicColor },
                                                topicChanged: { [weak self] _ in self?.update() })
        self.assets = assets
        return open("chat.history.headers", context: item.interaction?.interactionContext as AnyObject?, isDark: item.presentation.colors.isDark, images: assets, layers: { [weak self, weak list] element in
            guard let self, let key = ChatLoomDrawnService.topicEmojiKey(element.style.image), let topic = list?.item(for: key) as? ChatLoomHistoryTopicItem else { return nil }
            return ChatLoomDrawnService.hostedTopicEmoji(row: topic, source: element.style.image, size: element.frame.size, tint: self.ink)
        })
    }

    override func perform(_ name: String, _ arguments: [Value]) {
        guard let id = arguments.first?.asString, let key = Int(id) else { return }
        if name == "headerFloats" { return float(key, arguments.last?.isTruthy == true) }
        guard let item = list?.item(for: key) else { return }
        switch (name, item) {
        case let ("openDate", date as ChatLoomHistoryDateItem):
            let click = chatDatePillDocument.value("click", [.record(["floating": .bool(true), "visibleDate": .bool(isVisible(date))])], slot: "output")
            date.activateDate(jumpDirectly: arguments.last?.isTruthy != true && click?.isTruthy == true) { screen?.handle("dateOpened") }
        case let ("countDate", date as ChatLoomHistoryDateItem):
            guard let interaction = date.interaction, let location = date.messageCountLocation else { return }
            countRequest.set((chatDateMessageCount(context: interaction.interactionContext, location: location) |> deliverOnMainQueue).start(next: { [weak self] count in
                self?.screen?.handle("dateCounted", [.string(id), count.map(Value.int) ?? .null])
            }))
        case let ("openTopic", topic as ChatLoomHistoryTopicItem):
            _ = topic.accessibilityPerformPress()
        default: break
        }
    }

    private func isVisible(_ item: HostedRowItem) -> Bool {
        guard let table = item.chatHistory, let index = table.index(of: item) else { return false }
        return NSLocationInRange(index, table.visibleRows())
    }

    private func float(_ key: Int, _ floats: Bool) {
        if floats { floating.insert(key) } else { floating.remove(key) }
        guard list?.root.isUpdating == true else { return hideRows() }
        guard !hidingScheduled else { return }
        hidingScheduled = true
        DispatchQueue.main.async { [weak self] in self?.hideRows() }
    }

    private func hideRows() {
        hidingScheduled = false
        list?.hideSeparators(floating)
    }
}

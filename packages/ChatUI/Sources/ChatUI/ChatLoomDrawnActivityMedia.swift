import Cocoa
import ChatModeTypes
import HostedRows
import NeuralActivityViews
import Postbox
import SwiftSignalKit
import TelegramTheme
import TGUIKit

enum ChatLoomDrawnActivityMedia {
    static func content(argument: String, item: HostedRowItem, size: NSSize) -> ChatLoomDrawnCardMediaContent? {
        guard item is ChatCompactActivityItem else { return nil }
        switch argument {
        case "spinner": return ChatLoomDrawnActivitySpinner()
        case "blackHole": return ChatLoomDrawnActivityBlackHole()
        default: return nil
        }
    }

    static func container() -> View {
        let view = View()
        view.backgroundColor = .clear
        view.layer?.masksToBounds = false
        view.isEventLess = true
        return view
    }
}

final class ChatLoomDrawnActivitySpinner: ChatLoomDrawnCardMediaContent {
    private let container = ChatLoomDrawnActivityMedia.container()
    private var spinner: ChatNeuralActivityView?
    private var id: MessageId?
    private var shownRunning = false

    var view: NSView { container }

    deinit {
        if let id { ChatLoomDrawnActivityMotion.remove(.spinner, id) }
    }

    func apply(_ item: HostedRowItem, size: NSSize) {
        guard let item = item as? ChatCompactActivityItem else { return }
        let id = item.message.id
        self.id = id
        if item.activity.state == .running {
            let spinner = self.spinner ?? make()
            spinner.color = item.presentation.colors.text
            spinner.frame = container.bounds
            if !shownRunning {
                ChatLoomDrawnActivityMotion.add(.spinner, id)
                if ChatLoomDrawnActivityMotion.consumeFade(.spinner, id) {
                    spinner.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
            shownRunning = true
        } else if shownRunning {
            shownRunning = false
            finish(item, id: id)
        }
    }

    private func make() -> ChatNeuralActivityView {
        let side = ChatActivityMetrics.iconSize + ChatActivityMetrics.spinnerOverflow * 2
        let spinner = ChatNeuralActivityView(frame: NSMakeRect(0, 0, side, side))
        spinner.cloudSide = side
        spinner.isInteractive = false
        container.addSubview(spinner)
        self.spinner = spinner
        return spinner
    }

    private func finish(_ item: ChatCompactActivityItem, id: MessageId) {
        guard let spinner else {
            ChatLoomDrawnActivityMotion.remove(.spinner, id)
            return
        }
        self.spinner = nil
        let symbol = ChatLoomDrawnCard.activityBadgeSymbol(item.activity.state)
        guard container.window != nil, !ChatCompactActivityItem.reducesMotion,
              let mark = ChatInputChipsView.symbol(symbol, color: item.presentation.colors.background, size: 9, weight: .bold) else {
            spinner.removeFromSuperview()
            ChatLoomDrawnActivityMotion.remove(.spinner, id)
            return
        }
        spinner.morph(radius: ChatActivityMetrics.iconSize / 2, mark: mark, markSize: mark.backingSize) { [weak spinner] in
            spinner?.removeFromSuperview()
            ChatLoomDrawnActivityMotion.remove(.spinner, id)
        }
    }
}

final class ChatLoomDrawnActivityBlackHole: ChatLoomDrawnCardMediaContent {
    private let container = ChatLoomDrawnActivityMedia.container()
    private var hole: ChatBlackHoleView?
    private let clock = MetaDisposable()
    private weak var item: ChatCompactActivityItem?
    private var id: MessageId?

    var view: NSView { container }

    deinit {
        clock.dispose()
        if let id {
            ChatLoomDrawnActivityMotion.remove(.bang, id)
            ChatLoomDrawnActivityMotion.remove(.blackHole, id)
        }
    }

    func apply(_ item: HostedRowItem, size: NSSize) {
        guard let item = item as? ChatCompactActivityItem else { return }
        let id = item.message.id
        self.item = item
        self.id = id
        let activity = item.activity
        let colors = item.presentation.colors
        if activity.state == .running, activity.compaction != nil {
            let hole: ChatBlackHoleView
            if let current = self.hole, current.isRunning {
                hole = current
            } else {
                removeHole()
                hole = make(id)
                if ChatLoomDrawnActivityMotion.consumeFade(.blackHole, id) {
                    hole.layer?.animateAlpha(from: 0, to: 1, duration: 0.25)
                }
            }
            hole.disk.color = colors.text
            hole.disk.accent = colors.grayText
            hole.disk.shadowColor = .black
            hole.particleColors = [colors.text, colors.text, colors.grayText]
            update(hole, item: item)
            hole.setRunning(true)
            place(hole, item: item, size: size)
            clock.set(ChatLoomDrawnActivityClock.ticks().start(next: { [weak self] _ in
                guard let self, let hole = self.hole, hole.isRunning, let item = self.item, item.activity.state == .running else { return }
                self.update(hole, item: item)
            }))
            return
        }
        clock.set(nil)
        guard let hole else { return }
        if container.window != nil, activity.compaction != nil, activity.state == .done, hole.isRunning {
            ChatLoomDrawnActivityMotion.add(.bang, id)
            hole.onFinished = { [weak self, weak hole] in
                guard let self, let hole, self.hole === hole else { return }
                self.finished(hole, id: id)
            }
            let subtitle = item.subtitle(now: Int32(Date().timeIntervalSince1970))
            hole.finish(headline: activity.headline, subtitle: subtitle, font: .medium(.text), subtitleFont: .normal(.short), color: colors.text, subtitleColor: colors.grayText)
        } else if hole.isRunning {
            removeHole()
        }
    }

    private func make(_ id: MessageId) -> ChatBlackHoleView {
        let hole = ChatBlackHoleView(frame: container.bounds)
        container.addSubview(hole)
        self.hole = hole
        ChatLoomDrawnActivityMotion.add(.blackHole, id)
        return hole
    }

    private func update(_ hole: ChatBlackHoleView, item: ChatCompactActivityItem) {
        let colors = item.presentation.colors
        hole.update(text: item.activity.headline, subtitle: item.subtitle(now: Int32(Date().timeIntervalSince1970)), font: .medium(.text), subtitleFont: .normal(.short),
                    color: colors.text, subtitleColor: colors.grayText)
    }

    private func place(_ hole: ChatBlackHoleView, item: ChatCompactActivityItem, size: NSSize) {
        hole.frame = NSRect(origin: .zero, size: size)
        let metrics = ChatLoomDrawnActivityHeader(item, now: Int32(Date().timeIntervalSince1970))
        let bleed = ChatActivityMetrics.blackHoleBleed
        hole.holeCenter = NSMakePoint(metrics.icon.midX + bleed, metrics.icon.midY + bleed)
        hole.badgeRadius = ChatActivityMetrics.iconSize / 2
        hole.textWidth = max(40, item.contentSize.width - ChatActivityMetrics.textInset - item.buttonsWidth)
        hole.textOrigin = NSMakePoint(ChatActivityMetrics.textInset + bleed, metrics.top + bleed)
        hole.subtitleOrigin = NSMakePoint(ChatActivityMetrics.textInset + bleed, metrics.top + metrics.headline.height + bleed)
    }

    private func finished(_ hole: ChatBlackHoleView, id: MessageId) {
        if let item { ChatLoomDrawnActivityMotion.concealAfterBang(item) }
        ChatLoomDrawnActivityMotion.remove(.bang, id)
        self.hole = nil
        hole.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak hole] _ in
            hole?.removeFromSuperview()
            ChatLoomDrawnActivityMotion.remove(.blackHole, id)
        })
    }

    private func removeHole() {
        guard let hole else { return }
        if let item { ChatLoomDrawnActivityMotion.concealAfterBang(item) }
        hole.onBang = nil
        hole.onFinished = nil
        self.hole = nil
        hole.setRunning(false)
        hole.removeFromSuperview()
        if let id {
            ChatLoomDrawnActivityMotion.remove(.bang, id)
            ChatLoomDrawnActivityMotion.remove(.blackHole, id)
        }
    }
}

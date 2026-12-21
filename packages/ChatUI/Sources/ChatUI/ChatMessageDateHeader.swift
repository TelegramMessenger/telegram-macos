import Foundation
import CoreText
import ChatDrawnRows
import LoomAppKit; import ColorEquality; import FoundationUtils
import TelegramCore
import Postbox
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import SwiftSignalKit




private enum ChatDatePillPolicy {
    private static let document = try? LoomScreenSource.bundled(id: "chat.history.date-pill", bundle: .module).bundledDocument()
    static func evaluate(_ handler: String, _ facts: [String: Value]) -> Value? {
        guard let document else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app)
        return runtime.handle(handler, [.record(facts)]) ? runtime.value(of: "output") : nil
    }
}

private func chatDateFormat(languageCode: String, withYear: Bool) -> String {
    let fixed = withYear ? "dd MMMM yyyy" : "dd MMMM"
    guard languageCode != "en", let localized = DateFormatter.dateFormat(fromTemplate: withYear ? "dMMMMyyyy" : "dMMMM", options: 0, locale: Locale(identifier: languageCode)) else {
        return fixed
    }
    var fields = ""
    var quoted = false
    for char in localized {
        if char == "'" {
            quoted.toggle()
        } else if !quoted {
            fields.append(char)
        }
    }
    guard let day = fields.firstIndex(of: "d"), let month = fields.firstIndex(of: "M"), month < day else {
        return fixed
    }
    return localized
}

func chatDateMessageRange(timestamp: Int32, timeDifference: TimeInterval, calendar: Calendar = .current) -> (min: Int32, max: Int32)? {
    guard let interval = calendar.dateInterval(of: .day, for: Date(timeIntervalSince1970: TimeInterval(timestamp))) else {
        return nil
    }
    let lower = ceil(interval.start.timeIntervalSince1970 + timeDifference)
    let upper = ceil(interval.end.timeIntervalSince1970 + timeDifference) - 1
    guard lower > 0, upper < Double(Int32.max), lower <= upper else {
        return nil
    }
    return (Int32(lower), Int32(upper))
}

private struct ChatHistoryDateFormat: Equatable {
    let locale: Locale
    let calendar: Calendar
    let language: String
    let includesYear: Bool
}

private let chatHistoryDateFormatter = DateFormatter()
private let chatHistoryDateFormatterLock = NSLock()
private var chatHistoryDateFormat: ChatHistoryDateFormat?

func chatHistoryDateTitle(timestamp: Int32, mode: ChatMode) -> String {
    let nowTimestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
    var stamp = time_t(timestamp)
    var dateInfo = tm()
    localtime_r(&stamp, &dateInfo)
    var now = time_t(nowTimestamp)
    var currentInfo = tm()
    localtime_r(&now, &currentInfo)

    if dateInfo.tm_year == currentInfo.tm_year && dateInfo.tm_yday == currentInfo.tm_yday {
        return mode == .scheduled ? L.chat.dateScheduledForToday : L.date.today
    }
    if mode == .scheduled && timestamp > 2147460000 {
        return L.chat.dateScheduledUntilOnline
    }

    let appearance = appAppearance
    let format = ChatHistoryDateFormat(locale: appearance.locale, calendar: .current, language: appearance.languageCode,
                                       includesYear: currentInfo.tm_year != dateInfo.tm_year)
    let date = chatHistoryDateFormatterLock.withLock {
        if chatHistoryDateFormat != format {
            chatHistoryDateFormatter.locale = format.locale
            chatHistoryDateFormatter.calendar = format.calendar
            chatHistoryDateFormatter.dateFormat = chatDateFormat(languageCode: format.language, withYear: format.includesYear)
            chatHistoryDateFormat = format
        }
        return chatHistoryDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }
    return mode == .scheduled ? L.chat.dateScheduledFor(date) : date
}

protocol ChatHistoryDateSeparator: AnyObject where Self: ChatHistoryStickItem {
    var timestamp: Int32 { get }
    var chatInteraction: ChatInteraction? { get }
    var presentation: TelegramPresentationTheme { get }
}

extension ChatHistoryDateSeparator {
    func activateDate(jumpDirectly: Bool = false, beforeCalendarOrDirectJump: () -> Void = {}) {
        guard let interaction = chatInteraction else { return }
        let mode: String
        switch interaction.mode {
        case .history: mode = "history"
        case .thread: mode = "thread"
        default: mode = "other"
        }
        let action = ChatDatePillPolicy.evaluate("activate", ["direct": .bool(jumpDirectly), "mode": .string(mode),
                                                             "log": .bool(interaction.isLogInteraction), "search": .bool(interaction.isGlobalSearchMessage)])?.asString
            ?? (jumpDirectly ? "direct" : "jump")
        if action == "direct" {
            beforeCalendarOrDirectJump()
        } else if action == "calendar" {
            let chatLocation = interaction.chatLocation
            if ChatNavigationHooks.shared.showCalendar(interaction, Date(timeIntervalSince1970: TimeInterval(timestamp)), beforeCalendarOrDirectJump, { [weak interaction] date in
                guard let interaction, interaction.chatLocation == chatLocation else { return }
                interaction.jumpToDate(date)
            }) {
                return
            }
        }
        if let location = messageCountLocation, case let .peer(_, _, _, _, _, minDate?, _) = location {
            interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(minDate)))
        } else {
            let timeDifference = interaction.mode == .scheduled ? 0 : interaction.interactionContext.timeDifference
            interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(timestamp) + timeDifference))
        }
    }

    var messageCountLocation: SearchMessagesLocation? {
        guard let interaction = chatInteraction, !interaction.isLogInteraction, !interaction.isGlobalSearchMessage,
              interaction.peerId.namespace != Namespaces.Peer.SecretChat, interaction.hiddenChatsFloor == nil else {
            return nil
        }
        switch interaction.mode {
        case .history, .thread:
            break
        default:
            return nil
        }
        guard let range = chatDateMessageRange(timestamp: timestamp, timeDifference: interaction.interactionContext.timeDifference) else {
            return nil
        }
        return .peer(peerId: interaction.peerId, fromId: nil, tags: nil, reactions: nil, threadId: interaction.chatLocation.threadId, minDate: range.min, maxDate: range.max)
    }
}

final class ChatLoomHistoryDateMount {
    private let screen: LoomEmbeddedScreen
    private let registry: LoomHostText
    private let floating: Bool
    private(set) var item: ChatLoomHistoryDateItem
    private var visible = true
    private var generation = 0
    private var inkVersion = 0
    private var published: Value = .null
    private var pointer: CGPoint?
    private var titleInk: (line: CTLine?, palette: Int?) = (nil, nil)
    private var titleSpans: Value = .list([])
    private var countLocation: SearchMessagesLocation?
    private let countRequest = MetaDisposable()
    private var countRevision = 0
    private var countLayoutRevision = 0

    var view: LoomView { screen.view }

    init?(item: ChatLoomHistoryDateItem, frame: CGRect, floating: Bool, list: ChatLoomHistoryList) {
        let context = item.chatInteraction?.interactionContext
        let appearance: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: appearance, localize: { $0 })
        }
        let registry = LoomHostText(limit: 2, keepsTextForRegistration: true)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.date-pill", bundle: .module),
                                              environment: environment, account: context as AnyObject?, frame: frame,
                                              automaticallyUpdatesAppearance: false, prefetchImages: false,
                                              rendersInitially: false, hostTextRegistry: registry) else { return nil }
        self.screen = screen
        self.registry = registry
        self.item = item
        self.floating = floating
        countLocation = item.messageCountLocation
        screen.forwardScroll(to: list.root)
        screen.onEvent = { [weak self] name, arguments in self?.onEvent(name, arguments) }
        view.autoresizingMask = []
        view.passesThroughNonInteractive = true
        render()
    }

    deinit { countRequest.dispose() }

    func update(item: ChatLoomHistoryDateItem, visible: Bool) {
        if self.item !== item {
            let location = item.messageCountLocation
            if self.item.chatInteraction !== item.chatInteraction || self.item.timestamp != item.timestamp ||
                self.item.presentation !== item.presentation || countLocation != location {
                generation += 1
                cancelCount()
                countLocation = location
                registry.unregister("date-count")
            }
            self.item = item
            inkVersion += 1
            titleInk.line = nil
        }
        self.visible = visible
        render()
    }

    func setVisible(_ visible: Bool, animated: Bool = false) {
        guard self.visible != visible else { return }
        self.visible = visible
        render(animated: animated)
    }

    func pointerMoved(windowPoint: CGPoint?) {
        guard floating else { return }
        let point = windowPoint.flatMap { point in
            view.window?.isKeyWindow == true && !view.isHiddenOrHasHiddenAncestor ? view.convert(point, from: nil) : nil
        }
        guard pointer != point else { return }
        pointer = point
        screen.handle("datePointer", [point.map { .list([.double($0.x), .double($0.y)]) } ?? .null])
    }

    func render(animated: Bool = false) {
        let item = self.item
        let location = item.messageCountLocation
        if countLocation != location {
            countLocation = location
            generation += 1
            cancelCount()
            registry.unregister("date-count")
        }
        let presentation = datePresentation()
        screen.presentationOverride = presentation
        let allowsBlur = !TelegramUtilsHooks.shared.isLite(.blur)
        let glass = floating && allowsBlur
        let layout = item.label(glass: glass) { [weak self, weak item] in
            guard let self, self.item === item else { return }
            self.render()
        }
        if layout == nil, glass, published == .null { return }
        if let layout, titleInk.line !== layout.lines.first || titleInk.palette != view.theme.identity {
            titleInk = (layout.lines.first, view.theme.identity)
            let revision = registry.register("date-title", layout.withPaletteIdentity(view.theme.identity))
            titleSpans = LoomHostText.spans(id: "date-title", generation: revision, text: layout.string as String)
        }
        let size = view.bounds.size
        let next: Value = .record([
            "generation": .int(generation), "inkVersion": .int(inkVersion), "w": .double(size.width), "h": .double(size.height),
            "title": .string(item.accessibilityLabel ?? ""), "spans": titleSpans,
            "text": .record(["w": .double(Double(layout?.size.width ?? 0)), "h": .double(Double(layout?.size.height ?? 0))]),
            "pinned": .bool(floating), "scrolling": .bool(visible), "vertical": .bool(item.monoforumState == .vertical),
            "list": .bool(!item.isBubbled), "allowsBlur": .bool(allowsBlur),
            "lite": .bool(TelegramUtilsHooks.shared.isLite(.animations)),
            "reduceMotion": .bool(Platform.current.accessibility.reduceMotion),
            "nativeGlass": .bool(System.liquidGlass), "forceBlur": .bool(false),
            "dark": .bool(presentation.colors.isDark), "systemDark": .bool(theme.colors.isDark),
            "glassColor": .string(ChatLoomTextBubble.color(presentation.colors.background)),
            "serviceColor": .string(ChatLoomTextBubble.color(presentation.chatServiceItemColor)),
            "enabled": .bool(item.chatInteraction != nil), "canFetch": .bool(countLocation != nil),
            "metrics": .record(LoomRecord(ChatLoomDrawnService.dateMetrics))
        ])
        guard published != next else { return }
        published = next
        screen.handle("dateUpdate", [next, .bool(animated)])
        view.updateNow()
    }

    private func datePresentation() -> TelegramPresentationTheme {
        var result = item.presentation
        item.chatHistory?.enumerateItems(with: { row in
            if let message = row as? ChatHistoryMessageRow {
                result = message.presentation
                return false
            }
            if let date = row as? ChatHistoryDateSeparator {
                result = date.presentation
                return false
            }
            return true
        })
        return result
    }

    private func onEvent(_ name: String, _ arguments: [Value]) {
        switch name {
        case "dateHover":
            screen.handle("dateHoverAt", [arguments.first ?? .bool(false), .double(CFAbsoluteTimeGetCurrent())])
        case "datePress":
            let keyboard = arguments.first?.isTruthy == true
            let direct = !keyboard && ChatDatePillPolicy.evaluate("click", [
                "floating": .bool(floating), "visibleDate": .bool(visibleInlineItem())
            ])?.isTruthy == true
            item.activateDate(jumpDirectly: direct) { screen.handle("dateNavigation") }
        case "dateFetchCount":
            fetch()
        case "datePrepareCount":
            if arguments.count == 3, let label = arguments[0].asString, let width = arguments[1].asFiniteDouble {
                prepareCount(label, glass: arguments[2].isTruthy, width: width)
            }
        case "dateCancelCount":
            cancelCount()
        default:
            break
        }
    }

    private func visibleInlineItem() -> Bool {
        guard floating, let table = item.chatHistory else { return false }
        let range = table.visibleRows()
        guard range.length > 0, range.location < table.count else { return false }
        let upper = range.location + min(range.length, table.count - range.location)
        return (range.location..<upper).contains { index in
            (table.item(at: index) as? ChatHistoryDateSeparator)?.timestamp == item.timestamp
        }
    }

    private func fetch() {
        guard let interaction = item.chatInteraction, let location = countLocation, location == item.messageCountLocation else { return }
        countRevision += 1
        let revision = countRevision
        countRequest.set((chatDateMessageCount(context: interaction.interactionContext, location: location) |> deliverOnMainQueue).start(next: { [weak self] count in
            guard let self, self.countRevision == revision, self.item.messageCountLocation == location else { return }
            self.screen.handle("dateReply", [count.map(Value.int) ?? .null, .double(CFAbsoluteTimeGetCurrent())])
        }))
    }

    private func cancelCount() {
        countRevision += 1
        countLayoutRevision += 1
        countRequest.set(nil)
    }

    private func prepareCount(_ label: String, glass: Bool, width: CGFloat) {
        countLayoutRevision += 1
        let revision = countLayoutRevision
        let item = self.item
        item.prepareCountText(label, glass: glass, width: width) { [weak self, weak item] layout in
            guard let self, self.item === item, self.countLayoutRevision == revision else { return }
            let counter: Value
            if let layout {
                let generation = self.registry.register("date-count", layout.withPaletteIdentity(self.view.theme.identity))
                counter = .record(["w": .double(layout.size.width), "h": .double(layout.size.height),
                                   "spans": LoomHostText.spans(id: "date-count", generation: generation, text: layout.string as String)])
            } else {
                counter = .null
            }
            self.screen.handle("dateCounter", [counter])
        }
    }
}

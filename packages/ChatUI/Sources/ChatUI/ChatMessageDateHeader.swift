import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import CalendarUtils
import Postbox
import ChatHistoryModel
import ChatModeTypes
import InAppSettings
import Localization
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import SwiftSignalKit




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
    var isBubbled: Bool { get }
}

extension ChatHistoryDateSeparator {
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

class ChatDateStickView : ChatHistoryStickView {
    private let containerView = Control()
    private let contentView = View()
    private var separatorLabel: ChatLoomHistorySeparatorLabel?
    private var separatorCounter: ChatLoomHistorySeparatorLabel?
    private var preparedCount: LoomHostTextLayout?
    private var countRequest: (count: Int, glass: Bool, width: CGFloat)?
    private var countRevision = 0
    private let countDisposable = MetaDisposable()
    private var countLocation: SearchMessagesLocation?
    private var cachedCount: (value: Int, timestamp: CFAbsoluteTime)?
    private var expanded = false
    private var scrollVisible = true
    private var dateTrackingArea: NSTrackingArea?
    private var requestId = 0
    #if DEBUG
    static var debugForceBlur = false
    private let glassView = LiquidGlassView(frame: .zero, hasShadow: true, hasBorder: true, forceBlur: ChatDateStickView.debugForceBlur)
    #else
    private let glassView = LiquidGlassView(frame: .zero, hasShadow: true, hasBorder: true)
    #endif
    private var appliedColors: (presentation: TelegramPresentationTheme, usesGlass: Bool)?
    public required init(frame frameRect: NSRect) {
        self.contentView.isEventLess = true
        self.glassView.isEventLess = true
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        containerView.layer?.masksToBounds = false
        addSubview(containerView)
        containerView.addSubview(glassView)
        containerView.addSubview(contentView)
        containerView.set(handler: { [weak self] _ in
            self?.updateDateVisibility(animated: true)
            self?.showCachedCount()
        }, for: .Hover)
        containerView.set(handler: { [weak self] _ in
            self?.requestCount()
        }, for: .LongOver)
        containerView.set(handler: { [weak self] _ in
            self?.cancelCount()
            self?.updateDateVisibility(animated: true)
        }, for: .Normal)
        
        containerView.set(handler: { [weak self] _ in
            guard let self, let item = self.item as? ChatHistoryDateSeparator, let interaction = item.chatInteraction else { return }
            var ignore: Bool = false
            let table: ChatHistoryViewport? = item.chatHistory
            if let table {
                let row = table.visibleRows()
                if row.length > 0 {
                    let minRow = max(0, row.location)
                    let maxRow = min(table.count - 1, row.location + row.length - 1)
                    for i in minRow ... maxRow {
                        if let underItem = table.item(at: i) as? ChatHistoryDateSeparator, underItem.timestamp == item.timestamp {
                            ignore = true
                            break
                        }
                    }
                }
            }
            if self.header && !ignore {
                self.cancelCount()
                if let location = item.messageCountLocation, case let .peer(_, _, _, _, _, minDate?, _) = location {
                    interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(minDate)))
                } else {
                    let timeDifference = interaction.mode == .scheduled ? 0 : interaction.interactionContext.timeDifference
                    interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(item.timestamp) + timeDifference))
                }
                return
            }
            let canOpenCalendar: Bool
            switch interaction.mode {
            case .history, .thread:
                canOpenCalendar = true
            default:
                canOpenCalendar = false
            }
            if canOpenCalendar, !interaction.isLogInteraction, !interaction.isGlobalSearchMessage {
                let chatLocation = interaction.chatLocation
                if let controller = ChatNavigationHooks.shared.makeCalendarModal(interaction.interactionContext, interaction.peerId, chatLocation.threadId, Date(timeIntervalSince1970: TimeInterval(item.timestamp)), { [weak interaction] date in
                    guard let interaction, interaction.chatLocation == chatLocation else { return }
                    interaction.jumpToDate(date)
                }) {
                    self.cancelCount()
                    showModal(with: controller, for: interaction.interactionContext.window)
                    return
                }
            }
            if let location = item.messageCountLocation, case let .peer(_, _, _, _, _, minDate?, _) = location {
                interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(minDate)))
            } else {
                let timeDifference = interaction.mode == .scheduled ? 0 : interaction.interactionContext.timeDifference
                interaction.jumpToDate(Date(timeIntervalSince1970: TimeInterval(item.timestamp) + timeDifference))
            }
        }, for: .Click)
    }
    
    deinit {
        countDisposable.dispose()
    }

    private func cancelCount(animated: Bool = true) {
        requestId += 1
        countDisposable.set(nil)
        setExpanded(false, animated: animated)
    }

    private func showCachedCount() {
        guard window != nil, containerView.layer?.opacity != 0,
              let item = item as? ChatHistoryDateSeparator, item.messageCountLocation == countLocation,
              let cachedCount, CFAbsoluteTimeGetCurrent() - cachedCount.timestamp < 30 else {
            return
        }
        setExpanded(true, animated: true)
    }

    private func requestCount() {
        guard window != nil, containerView.layer?.opacity != 0, containerView.controlState == .Hover,
              let item = item as? ChatHistoryDateSeparator, let interaction = item.chatInteraction,
              let location = countLocation, item.messageCountLocation == location else {
            return
        }
        if let cachedCount, CFAbsoluteTimeGetCurrent() - cachedCount.timestamp < 30 {
            showCachedCount()
            return
        }
        requestId += 1
        let currentRequestId = requestId
        countDisposable.set((chatDateMessageCount(context: interaction.interactionContext, location: location)
        |> deliverOnMainQueue).start(next: { [weak self] count in
            guard let self, self.requestId == currentRequestId,
                  let item = self.item as? ChatHistoryDateSeparator, item.messageCountLocation == location,
                  self.containerView.controlState == .Hover, let count, count > 0 else {
                return
            }
            self.cachedCount = (count, CFAbsoluteTimeGetCurrent())
            self.setExpanded(true, animated: true)
        }))
    }

    private var usesGlass: Bool {
        return header && !TelegramUtilsHooks.shared.isLite(.blur)
    }

    private func updateCountLayout(_ item: ChatLoomHistoryDateItem, width: CGFloat) {
        guard expanded, let cachedCount else { return }
        let request = (count: cachedCount.value, glass: usesGlass, width: width)
        if let countRequest, countRequest == request { return }
        countRequest = request
        countRevision += 1
        let revision = countRevision
        item.countText(request.count, glass: request.glass, width: width) { [weak self, weak item] layout in
            guard let self, let item, self.item === item, self.countRevision == revision, self.expanded else { return }
            self.preparedCount = layout
            if let layout {
                let label = self.separatorCounter ?? ChatLoomHistorySeparatorLabel(container: self.contentView)
                self.separatorCounter = label
                label.update(layout)
            }
            self.updateLayout(size: self.frame.size, transition: .immediate)
        }
    }

    private func setExpanded(_ expanded: Bool, animated: Bool) {
        guard self.expanded != expanded, item is ChatHistoryDateSeparator else {
            return
        }
        self.expanded = expanded
        if !expanded {
            countRequest = nil
            countRevision += 1
        }
        let animate = animated && !TelegramUtilsHooks.shared.isLite(.animations) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let transition: ContainedViewLayoutTransition = animate ? .animated(duration: 0.25, curve: .easeOut) : .immediate
        updateLayout(size: frame.size, transition: transition)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelCount(animated: false)
        }
        updateTrackingAreas()
        updateDateVisibility(animated: false)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let dateTrackingArea {
            removeTrackingArea(dateTrackingArea)
            self.dateTrackingArea = nil
        }
        if header, window != nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area)
            dateTrackingArea = area
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateDateVisibility(animated: true)
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateDateVisibility(animated: true)
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateDateVisibility(animated: true)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return header && containerView.layer?.opacity == 0 ? nil : super.hitTest(point)
    }
    
    public override func mouseDown(with event: NSEvent) {
        if header, let model = enclosingChatHistoryModel {
            model.rowHitTest(windowPoint: event.locationInWindow)?.mouseDown(with: event)
            return
        }
        super.mouseDown(with: event)
    }
    
    public override func mouseUp(with event: NSEvent) {
        if header, let model = enclosingChatHistoryModel {
            model.rowHitTest(windowPoint: event.locationInWindow)?.mouseUp(with: event)
            return
        }
        super.mouseUp(with: event)
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override var backdorColor: NSColor {
        return .clear
    }
    
    public override func updateIsVisible(_ visible: Bool, animated: Bool) {
        scrollVisible = visible
        updateDateVisibility(animated: animated)
    }

    private func updateDateVisibility(animated: Bool) {
        let pointerNearDate: Bool
        if header, let window, window.isKeyWindow, !isHiddenOrHasHiddenAncestor {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            pointerNearDate = containerView.frame.insetBy(dx: -12, dy: -6).intersection(bounds).contains(point)
        } else {
            pointerNearDate = false
        }
        let visible = scrollVisible || pointerNearDate
        containerView.isHidden = !header && !visible
        let opacity: Float = visible ? 1 : 0
        if containerView.layer?.opacity != opacity {
            containerView.change(opacity: CGFloat(opacity), animated: animated)
        }
        if !visible {
            cancelCount(animated: false)
        }
    }
    
    
    public override func viewWillMove(toSuperview newSuperview: NSView?) {
        super.viewWillMove(toSuperview: newSuperview)
        if let newSuperview {
            glassView.parksWhenHidden = newSuperview is NSTableView || (!(newSuperview is ChatLoomStickyHeaderContainer) && item?.historyHostsRowsInLoom == true)
        }
    }

    public override var header: Bool {
        didSet {
            updateColors()
            if header != oldValue {
                updateTrackingAreas()
                updateDateVisibility(animated: false)
            }
        }
    }
    
    
    public override func updateColors() {
        super.updateColors()
        
        if let item = item as? ChatHistoryDateSeparator {
            var presentation = item.presentation
            if let table = item.chatHistory {
                table.enumerateItems(with: { item in
                    if let item = item as? ChatHistoryMessageRow {
                        presentation = item.presentation
                        return false
                    } else if let item = item as? ChatHistoryDateSeparator {
                        presentation = item.presentation
                        return false
                    }
                    return true
                })
            }
            let usesGlass = self.usesGlass
            if let appliedColors = self.appliedColors, appliedColors.presentation === presentation, appliedColors.usesGlass == usesGlass {
                return
            }
            let styleChanged = self.appliedColors.flatMap { $0.usesGlass != usesGlass } ?? false
            let animated = styleChanged && !TelegramUtilsHooks.shared.isLite(.animations) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            self.appliedColors = (presentation, usesGlass)
            glassView.updateLocalizationAndTheme(theme: presentation)
            if animated {
                glassView.isHidden = false
                glassView.change(opacity: usesGlass ? 1 : 0, animated: true, completion: { [weak self] _ in
                    guard let self, self.appliedColors?.usesGlass == false else {
                        return
                    }
                    self.glassView.isHidden = true
                })
            } else {
                glassView.change(opacity: usesGlass ? 1 : 0, animated: false)
                glassView.isHidden = !usesGlass
            }
            let previousBackground = containerView.layer?.presentation()?.backgroundColor ?? containerView.layer?.backgroundColor
            containerView.backgroundColor = usesGlass ? .clear : presentation.chatServiceItemColor
            if animated, let layer = containerView.layer, let previousBackground, let background = layer.backgroundColor {
                layer.animate(from: previousBackground, to: background, keyPath: "backgroundColor", timingFunction: .easeOut, duration: 0.2)
            }
            if styleChanged {
                if animated {
                    let fade = CATransition()
                    fade.type = .fade
                    fade.duration = 0.2
                    contentView.layer?.add(fade, forKey: "styleFade")
                }
                updateLayout(size: frame.size, transition: .immediate)
            }
        }
        
    }
    
    
    public override var wantsUpdateLayer: Bool { border == nil }

    public override func updateLayer() {}
    
    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        
        guard let item = item as? ChatLoomHistoryDateItem else {
            return
        }
        
        let metrics = ChatHistoryMetrics.current
        let columnWidth = ChatLoomDrawnService.centeringWidth(rowWidth: size.width, list: !item.isBubbled)
        let availableWidth = max(0, columnWidth - (item.monoforumState == .vertical ? metrics.datePillVerticalTopicWidthInset : metrics.datePillMaximumWidthInset))
        let label = separatorLabel ?? ChatLoomHistorySeparatorLabel(container: contentView)
        separatorLabel = label
        let layout = item.label(glass: usesGlass) { [weak self] in guard let self else { return }; self.updateLayout(size: self.frame.size, transition: .immediate) }
        label.update(layout)
        let text = label.view
        let textSize = layout?.size ?? .zero
        updateCountLayout(item, width: size.width)
        let countSize = preparedCount?.size ?? .zero
        let dateWidth = min(textSize.width, availableWidth)
        let countWidth = expanded && countSize.width > 0 ? countSize.width + metrics.dateCounterGap : 0
        let pillSize = NSMakeSize(dateWidth + countWidth + metrics.servicePillHorizontalInset * 2, textSize.height + metrics.servicePillVerticalInset * 2)
        let offset = item.monoforumState == .vertical ? metrics.serviceVerticalTopicOffset : 0
        let rect = NSRect(x: floor((columnWidth - pillSize.width) / 2) + offset, y: floor((size.height - pillSize.height) / 2), width: pillSize.width, height: pillSize.height)
        containerView.layer?.cornerRadius = pillSize.height / 2
        contentView.layer?.cornerRadius = pillSize.height / 2
        glassView.cornerRadius = pillSize.height / 2
        transition.updateFrame(view: containerView, frame: rect)
        transition.updateFrame(view: glassView, frame: rect.size.bounds)
        glassView.updateLayout(size: rect.size, transition: transition)
        transition.updateFrame(view: contentView, frame: rect.size.bounds)
        transition.updateFrame(view: text, frame: NSRect(x: metrics.servicePillHorizontalInset, y: metrics.servicePillVerticalInset, width: dateWidth, height: textSize.height))
        if let counter = separatorCounter?.view {
            transition.updateFrame(view: counter, frame: NSRect(x: metrics.servicePillHorizontalInset + dateWidth + metrics.dateCounterGap, y: expanded ? metrics.servicePillVerticalInset : 11, width: countSize.width, height: countSize.height))
            transition.updateAlpha(view: counter, alpha: expanded ? 1 : 0)
        }
    }

    public override func set(item: HostedRowItem, animated: Bool) {
        if let date = item as? ChatHistoryDateSeparator {
            let previous = self.item as? ChatHistoryDateSeparator
            let location = date.messageCountLocation
            if previous !== date {
                countRequest = nil
                countRevision += 1
            }
            if previous?.chatInteraction !== date.chatInteraction || previous?.timestamp != date.timestamp || previous?.presentation !== date.presentation || countLocation != location {
                cancelCount(animated: false)
                cachedCount = nil
                preparedCount = nil
                separatorCounter?.update(nil)
                countLocation = location
            }
            containerView.setAccessibilityLabel(item.accessibilityLabel ?? "")
        }
        super.set(item: item, animated: animated)
        updateLayout(size: frame.size, transition: .immediate)
    }
    
    public override func onInsert(_ animation: NSTableView.AnimationOptions, appearAnimated: Bool) {
        if let item = item as? ChatHistoryDateSeparator, !TelegramUtilsHooks.shared.isLite(.animations) {
            if item.isBubbled, appearAnimated {
                self.containerView.layer?.animateScaleSpring(from: 0.5, to: 1, duration: 0.4, bounce: false)
                self.containerView.layer?.animateAlpha(from: 0, to: 1, duration: 0.35)
            }
        }
    }
}

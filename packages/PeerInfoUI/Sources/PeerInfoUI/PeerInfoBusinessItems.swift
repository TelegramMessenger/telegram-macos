import Foundation
import AppKit
import TelegramCore
import Postbox
import TGUIKit
import TelegramMediaResources
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import GeneralRows
import TelegramMediaUtils
import DateUtils


private let businessCardInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)

private func updateBusinessText(_ view: TextView, layout: TextViewLayout, color: NSColor) {
    let original = layout.attributedString
    if original.length > 0, original.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != color {
        let text = NSMutableAttributedString(attributedString: original)
        text.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: text.length))
        layout.setAttributedString(text)
        layout.measure(width: layout.constrainedWidth)
    }
    view.update(layout)
}

private class PeerInfoBusinessRowView: GeneralContainableRowView, PeerInfoColoredRow {
    private(set) var profileAppearance: PeerInfoCardAppearance?

    var profileCardContainer: GeneralRowContainerView? { containerView }
    override var backdorColor: NSColor { profileAppearance == nil ? super.backdorColor : .clear }
    override var borderColor: NSColor { profileAppearance?.separator ?? super.borderColor }

    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?) {
        guard appearance != profileAppearance else { return }
        profileAppearance = appearance
        if appearance == nil {
            containerView.setBackgroundGradient(nil)
        }
        updateColors()
    }
}

private func dayBusinessHoursText(_ day: TelegramBusinessHours.WeekDay, offsetMinutes: Int) -> String {
    var businessHoursText: String = ""
    switch day {
    case .open:
        businessHoursText += strings().peerInfoBusinessHoursOpens24Hours
    case .closed:
        businessHoursText += strings().peerInfoBusinessHoursClosed
    case let .intervals(intervals):
        var resultText: String = ""
        for range in intervals {
            if !resultText.isEmpty {
                resultText.append("\n")
            }
            let start = profileDayMinute(range.startMinute, shiftedBy: offsetMinutes)
            let end = profileDayMinute(range.endMinute, shiftedBy: offsetMinutes)
            let startText = stringForShortTimestamp(hours: Int32(start / 60), minutes: Int32(start % 60))
            let endText = stringForShortTimestamp(hours: Int32(end / 60), minutes: Int32(end % 60))
            resultText.append("\(startText) - \(endText)")
        }
        businessHoursText += resultText
    }

    return businessHoursText
}



final class PeerInfoLocationRowItem : GeneralRowItem {


    let context: any AccountContextProtocol
    let location: TelegramBusinessLocation
    let addressLayout: TextViewLayout
    let titleLayout: TextViewLayout
    let arguments: TransformImageArguments?
    let media: TelegramMediaImage?
    let resource: MapSnapshotMediaResource?
    let open:()->Void
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, location: TelegramBusinessLocation, viewType: GeneralViewType, open:@escaping()->Void) {
        self.context = context
        self.open = open
        self.location = location
        self.titleLayout = .init(.initialize(string: strings().peerInfoBusinessLocation.localizedLowercase, color: theme.colors.grayText, font: .normal(.text)))
        self.addressLayout = .init(.initialize(string: location.address, color: theme.colors.text, font: .normal(.title)))

        if let coordinates = location.coordinates {
            let resource = MapSnapshotMediaResource(latitude: coordinates.latitude, longitude: coordinates.longitude, width: 320 * 2, height: 120 * 2, zoom: 15)

            self.resource = resource

            let imageSize = NSMakeSize(50, 50)

            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(imageSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)

            self.media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id((resource.latitude * resource.longitude).hashValue)), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

            self.arguments = TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: imageSize, boundingSize: imageSize, intrinsicInsets: NSEdgeInsets())
        } else {
            self.resource = nil
            self.media = nil
            self.arguments = nil
        }



        super.init(initialSize, stableId: stableId, viewType: viewType.withUpdatedInsets(businessCardInsets),
                   customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
    }



    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)

        var textWidth: CGFloat = blockWidth
        textWidth -= viewType.innerInset.left * 2
        if resource != nil {
            textWidth -= 50
            textWidth -= 10
        }
        titleLayout.measure(width: max(1, textWidth))
        addressLayout.measure(width: max(1, textWidth))

        return true
    }

    override var height: CGFloat {
        return viewType.innerInset.top + max(50, titleLayout.layoutSize.height + 4 + addressLayout.layoutSize.height) + viewType.innerInset.bottom
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
    }

    override var accessibilityValue: String? {
        return TGUIKitAccessibility.spokenText(addressLayout.attributedString)
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func accessibilityPerformPress() -> Bool {
        open()
        return true
    }

    override func viewClass() -> AnyClass {
        return PeerInfoLocationRowView.self
    }
}

private final class PeerInfoLocationRowView: PeerInfoBusinessRowView {
    private let title = TextView()
    private let text = TextView()
    private let imageView = TransformImageView()
    private let pinView = ImageView()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(title)
        addSubview(text)
        addSubview(imageView)
        imageView.addSubview(pinView)
        pinView.isAccessibilityDecorative = true
        imageView.setFrameSize(NSMakeSize(50, 50))

        imageView.layer?.cornerRadius = 4

        title.userInteractionEnabled = false
        title.isSelectable = false



        containerView.set(handler: { [weak self] _ in
            if let item = self?.item as? PeerInfoLocationRowItem {
                item.open()
            }
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)

        guard let item = item as? PeerInfoLocationRowItem else {
            return
        }

        pinView.image = theme.icons.locationPin
        pinView.setFrameSize(NSMakeSize(25, 25))


        if let arguments = item.arguments, let media = item.media, let resource = item.resource {
            imageView.setSignal(signal: cachedMedia(media: media, arguments: arguments, scale: backingScaleFactor, positionFlags: nil), clearInstantly: false)

            imageView.setSignal( chatMapSnapshotImage(account: item.context.account, resource: resource), clearInstantly: false, animate: false, cacheImage: { result in
                cacheMedia(result, media: media, arguments: arguments, scale: System.backingScale, positionFlags: nil)
            })

            imageView.set(arguments: arguments)
            imageView.isHidden = false
        } else {
            imageView.isHidden = true
        }

        updateColors()
    }

    override func updateColors() {
        super.updateColors()
        guard let item = item as? PeerInfoLocationRowItem else { return }
        updateBusinessText(title, layout: item.titleLayout, color: profileAppearance?.label ?? theme.colors.grayText)
        updateBusinessText(text, layout: item.addressLayout, color: profileAppearance == nil ? theme.colors.text : .white)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)

        guard let item = item as? PeerInfoLocationRowItem else { return }
        let insets = item.viewType.innerInset
        title.update(item.titleLayout, origin: CGPoint(x: insets.left, y: insets.top), transition: transition)
        text.update(item.addressLayout, origin: CGPoint(x: insets.left, y: insets.top + item.titleLayout.layoutSize.height + 4), transition: transition)

        transition.updateFrame(view: imageView, frame: imageView.centerFrameY(x: containerView.frame.width - imageView.frame.width - item.viewType.innerInset.right))

        transition.updateFrame(view: pinView, frame: pinView.centerFrame())

    }
}



final class PeerInfoHoursRowItem : GeneralRowItem {

    struct Day {
        let day: TextViewLayout
        let hours: [TextViewLayout]
        init(day: String, hours: String) {
            self.day = .init(.initialize(string: day, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1)
            var list:[TextViewLayout] = []
            let hours = hours.components(separatedBy: "\n")
            for hour in hours {
                list.append(.init(.initialize(string: hour, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1))
            }
            self.hours = list
        }

        var height: CGFloat {
            return 8 + max(day.layoutSize.height, hours.reduce(0) { $0 + $1.layoutSize.height } + CGFloat(max(0, hours.count - 1)) * 4)
        }
    }

    let days: [Day]
    let isOpen: Bool
    let titleLayout: TextViewLayout
    let statusLayout: TextViewLayout
    let todayHoursLayout: TextViewLayout
    let revealed: Bool
    let open:()->Void
    let displayZoneText: TextViewLayout?
    let toggleDisplayZoneTime:()->Void
    init(_ initialSize: NSSize, stableId: AnyHashable, revealed: Bool, businessHours: TelegramBusinessHours, displayLocalTimezone: Bool, date: Date = Date(), deviceZone: TimeZone = .current, viewType: GeneralViewType, open:@escaping()->Void, toggleDisplayZoneTime:@escaping()->Void) {
        self.open = open
        self.revealed = revealed
        self.toggleDisplayZoneTime = toggleDisplayZoneTime

        let businessZone = TimeZone(identifier: businessHours.timezoneId) ?? deviceZone
        let now = profileBusinessWeekNow(zone: businessZone, date: date)
        let localOffset = profileTimezoneOffsetMinutes(businessZone: businessZone, deviceZone: deviceZone, date: date)
        let timezoneOffsetMinutes = displayLocalTimezone ? localOffset : 0
        let businessDays = businessHours.splitIntoWeekDays()

        if localOffset != 0 && businessDays.contains(where: {
            dayBusinessHoursText($0, offsetMinutes: 0) != dayBusinessHoursText($0, offsetMinutes: localOffset)
        }) {
            displayZoneText = .init(.initialize(string: displayLocalTimezone ? strings().peerInfoBusinessHoursLocal : strings().peerInfoBusinessHoursMy, color: theme.colors.accent, font: .normal(.small)), maximumNumberOfLines: 1, alignment: .center)
        } else {
            displayZoneText = nil
        }

        let intervals = businessHours.weeklyTimeIntervals.map { ProfileWeekInterval(start: $0.startMinute, end: $0.endMinute) }
        let state = profileBusinessHoursState(intervals: intervals, nowWeekMinute: now.weekMinute)
        isOpen = state == .open
        let openStatusText = isOpen ? strings().peerInfoBusinessHoursCurrentOpen : strings().peerInfoBusinessHoursCurrentClosed
        var currentDayStatusText = dayBusinessHoursText(businessDays[now.dayIndex], offsetMinutes: timezoneOffsetMinutes)
        if case let .closed(minutesUntilOpen?) = state {
            if minutesUntilOpen < 60 {
                currentDayStatusText = strings().peerInfoBusinessHoursCurrentOpenInMinutesOther(minutesUntilOpen)
            } else if minutesUntilOpen < 6 * 60 {
                currentDayStatusText = strings().peerInfoBusinessHoursCurrentOpenInHoursOther(minutesUntilOpen / 60)
            } else {
                let openDate = date.addingTimeInterval(Double(minutesUntilOpen * 60))
                let openTimestamp = Int32(openDate.timeIntervalSince1970)
                let displayOffset = displayLocalTimezone ? 0 : Int32(businessZone.secondsFromGMT(for: openDate) - deviceZone.secondsFromGMT(for: openDate))
                let dateText = stringForRelativeSymbolicTimestamp(relativeTimestamp: openTimestamp + displayOffset, relativeTo: Int32(date.timeIntervalSince1970))
                currentDayStatusText = strings().peerInfoBusinessHoursCurrentOpenIn(dateText)
            }
        }

        titleLayout = .init(.initialize(string: strings().peerInfoBusinessHours.localizedLowercase, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1)
        statusLayout = .init(.initialize(string: openStatusText, color: isOpen ? theme.colors.greenUI : theme.colors.redUI, font: .normal(.title)), maximumNumberOfLines: 1)
        todayHoursLayout = .init(.initialize(string: currentDayStatusText, color: theme.colors.grayText, font: .normal(.text)), alignment: .right)

        var days: [Day] = []

        for i in profileBusinessDaysAfterToday(todayIndex: now.dayIndex) {
            let dayTitleValue: String
            switch i {
            case 0:
                dayTitleValue = strings().weekdayMonday
            case 1:
                dayTitleValue = strings().weekdayTuesday
            case 2:
                dayTitleValue = strings().weekdayWednesday
            case 3:
                dayTitleValue = strings().weekdayThursday
            case 4:
                dayTitleValue = strings().weekdayFriday
            case 5:
                dayTitleValue = strings().weekdaySaturday
            case 6:
                dayTitleValue = strings().weekdaySunday
            default:
                dayTitleValue = " "
            }
            let businessHoursText = dayBusinessHoursText(businessDays[i], offsetMinutes: timezoneOffsetMinutes)
            days.append(.init(day: dayTitleValue, hours: businessHoursText))
        }

        self.days = days

        super.init(initialSize, stableId: stableId, viewType: viewType.withUpdatedInsets(businessCardInsets),
                   customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
    }



    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)

        let textWidth = max(1, blockWidth - viewType.innerInset.left - viewType.innerInset.right)
        let rightColumnWidth = max(1, textWidth - chevronInset)
        titleLayout.measure(width: textWidth)
        statusLayout.measure(width: textWidth)
        todayHoursLayout.measure(width: max(1, rightColumnWidth - statusLayout.layoutSize.width - 8))
        displayZoneText?.measure(width: max(1, rightColumnWidth - 10))
        for day in days {
            day.day.measure(width: rightColumnWidth)
            for hour in day.hours {
                hour.measure(width: max(1, rightColumnWidth - day.day.layoutSize.width - 8))
            }
        }
        return true
    }

    var chevronInset: CGFloat {
        theme.icons.general_chevron_down.systemSize.width + 6
    }

    override func resizeAnchor(previous: TableRowItem) -> TableRowResizeAnchor? {
        guard let previous = previous as? PeerInfoHoursRowItem,
              previous.revealed != revealed || abs(previous.height - height) > 0.5 else {
            return nil
        }
        return .top
    }

    override var height: CGFloat {
        basicHeight + (revealed ? days.reduce(0) { $0 + $1.height } : 0) + viewType.innerInset.bottom
    }

    var statusY: CGFloat {
        viewType.innerInset.top + titleLayout.layoutSize.height + 4
    }

    var summaryBottom: CGFloat {
        statusY + max(statusLayout.layoutSize.height, todayHoursLayout.layoutSize.height)
    }

    var basicHeight: CGFloat {
        summaryBottom + (displayZoneText.map { $0.layoutSize.height + 8 } ?? 0)
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
    }

    override var accessibilityValue: String? {
        var parts = [TGUIKitAccessibility.spokenText(statusLayout.attributedString), TGUIKitAccessibility.spokenText(todayHoursLayout.attributedString)]
        if revealed {
            for day in days {
                parts.append(TGUIKitAccessibility.spokenText(day.day.attributedString) + " " + day.hours.map { TGUIKitAccessibility.spokenText($0.attributedString) }.joined(separator: ", "))
            }
        }
        return parts.joined(separator: ", ")
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }

    override func accessibilityPerformPress() -> Bool {
        open()
        return true
    }

    override func viewClass() -> AnyClass {
        return PeerInfoHoursRowView.self
    }
}

private final class PeerInfoHoursRowView: PeerInfoBusinessRowView {

    private class Day: View {
        private let status = TextView()
        private let hours = View()
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(status)
            addSubview(hours)

            status.userInteractionEnabled = false
            status.isSelectable = false

            isEventLess = true
            hours.isEventLess = true
            hours.layer?.masksToBounds = false

        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(day: PeerInfoHoursRowItem.Day, appearance: PeerInfoCardAppearance?) {
            updateBusinessText(status, layout: day.day, color: appearance == nil ? theme.colors.text : .white)

            while hours.subviews.count > day.hours.count {
                hours.subviews.last?.removeFromSuperview()
            }
            while hours.subviews.count < day.hours.count {
                let view = TextView()
                view.isEventLess = true
                view.isSelectable = false
                hours.addSubview(view)
            }

            var y: CGFloat = 0
            var w: CGFloat = 0
            for (i, hour) in day.hours.enumerated() {
                let view = hours.subviews[i] as! TextView
                updateBusinessText(view, layout: hour, color: appearance?.label ?? theme.colors.grayText)
                view.frame = NSMakeRect(0, y, view.frame.width, view.frame.height)
                y += view.frame.height + 4
                w = max(w, view.frame.width)
            }
            hours.setFrameSize(NSMakeSize(w, max(0, y - 4)))

            for hour in hours.subviews {
                hour.setFrameOrigin(hours.frame.width - hour.frame.width, hour.frame.minY)
            }
            needsLayout = true
        }

        override func layout() {
            super.layout()
            self.status.setFrameOrigin(NSMakePoint(0, 8))
            self.hours.setFrameOrigin(NSMakePoint(frame.width - hours.frame.width, 8))
        }
    }

    private let title = TextView()
    private let status = TextView()
    private let today = TextView()
    private let disclosure = ImageView()
    private let daysContainer: View = View()
    private var displayZoneView: TextView?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(title)
        addSubview(status)
        addSubview(today)
        addSubview(disclosure)
        disclosure.isEventLess = true
        disclosure.isAccessibilityDecorative = true
        addSubview(daysContainer)
        title.userInteractionEnabled = false
        title.isSelectable = false

        today.userInteractionEnabled = false
        today.isSelectable = false

        status.userInteractionEnabled = false
        status.isSelectable = false

        containerView.set(handler: { [weak self] _ in
            if let item = self?.item as? PeerInfoHoursRowItem {
                item.open()
            }
        }, for: .Click)

        daysContainer.isEventLess = true
        daysContainer.layer?.masksToBounds = true
        containerView.layer?.mask = nil
        containerView.layer?.masksToBounds = true

    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)

        guard let item = item as? PeerInfoHoursRowItem else {
            return
        }

        if item.revealed || !daysContainer.subviews.isEmpty {
            while daysContainer.subviews.count > item.days.count {
                daysContainer.subviews.last?.removeFromSuperview()
            }
            while daysContainer.subviews.count < item.days.count {
                daysContainer.addSubview(Day(frame: .zero))
            }
        }

        if item.displayZoneText != nil {
            if displayZoneView == nil {
                let button = TextView()
                button.isSelectable = false
                button.scaleOnClick = true
                button.set(handler: { [weak self] _ in
                    (self?.item as? PeerInfoHoursRowItem)?.toggleDisplayZoneTime()
                }, for: .Click)
                addSubview(button)
                displayZoneView = button
            }
        } else if let view = displayZoneView {
            performSubviewRemoval(view, animated: animated)
            self.displayZoneView = nil
        }
        updateColors()
    }

    override func updateColors() {
        super.updateColors()
        guard let item = item as? PeerInfoHoursRowItem else { return }
        let labelColor = profileAppearance?.label ?? theme.colors.grayText
        let statusColor = item.isOpen
            ? (profileAppearance == nil ? theme.colors.greenUI : .white)
            : (profileAppearance?.label ?? theme.colors.redUI)
        updateBusinessText(title, layout: item.titleLayout, color: labelColor)
        updateBusinessText(status, layout: item.statusLayout, color: statusColor)
        updateBusinessText(today, layout: item.todayHoursLayout, color: labelColor)
        let arrow = item.revealed ? theme.icons.general_chevron_up : theme.icons.general_chevron_down
        disclosure.image = profileAppearance.map {
            TelegramThemeHooks.shared.image(.iconHorizontalChevron).precomposed($0.label, flipVertical: item.revealed)
        } ?? arrow
        disclosure.setFrameSize(arrow.systemSize)

        for (view, day) in zip(daysContainer.subviews.compactMap { $0 as? Day }, item.days) {
            view.update(day: day, appearance: profileAppearance)
        }
        if let displayZone = item.displayZoneText, let displayZoneView {
            let accent: NSColor = profileAppearance == nil ? theme.colors.accent : .white
            updateBusinessText(displayZoneView, layout: displayZone, color: accent)
            displayZoneView.setFrameSize(NSMakeSize(displayZone.layoutSize.width + 10, displayZone.layoutSize.height + 4))
            displayZoneView.layer?.cornerRadius = displayZoneView.frame.height / 2
            displayZoneView.backgroundColor = accent.withAlphaComponent(0.1)
        }
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        guard let item = item as? PeerInfoHoursRowItem else { return }
        if let layer = containerView.layer {
            layer.maskedCorners = containerView.morphCorners
            layer.cornerRadius = containerView.morphCornerRadius
        }
        let insets = item.viewType.innerInset
        let right = containerView.bounds.width - insets.right
        let rightColumn = right - item.chevronInset
        title.update(item.titleLayout, origin: CGPoint(x: insets.left, y: insets.top))
        status.update(item.statusLayout, origin: CGPoint(x: insets.left, y: item.statusY))
        today.update(item.todayHoursLayout, origin: CGPoint(x: rightColumn - item.todayHoursLayout.layoutSize.width, y: item.statusY))
        disclosure.setFrameOrigin(right - disclosure.frame.width, status.frame.midY - disclosure.frame.height / 2)

        if let displayZoneView, let displayZone = item.displayZoneText {
            let size = CGSize(width: displayZone.layoutSize.width + 10, height: displayZone.layoutSize.height + 4)
            displayZoneView.update(displayZone, origin: CGPoint(x: rightColumn - size.width, y: item.summaryBottom + 4))
            displayZoneView.setFrameSize(size)
        }
        let dayWidth = max(0, rightColumn - insets.left)
        let dayHeight = max(0, item.height - item.basicHeight - insets.bottom)
        transition.updateFrame(view: daysContainer, frame: CGRect(x: insets.left, y: item.basicHeight, width: dayWidth, height: dayHeight))
        var y: CGFloat = 0
        for (view, day) in zip(daysContainer.subviews.compactMap { $0 as? Day }, item.days) {
            view.update(day: day, appearance: profileAppearance)
            view.frame = CGRect(x: 0, y: y, width: dayWidth, height: day.height)
            y += day.height
        }
    }
}

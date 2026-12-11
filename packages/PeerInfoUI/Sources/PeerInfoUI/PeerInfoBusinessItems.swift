import Foundation
import AppKit
import TelegramCore
import Postbox
import HostedRows
import TGUIKit
import TelegramMediaResources
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import TelegramMediaImages
import DateUtils
import LoomUI


private let businessCardInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)

private func dayBusinessHoursText(_ day: TelegramBusinessHours.WeekDay, offsetMinutes: Int) -> String {
    var businessHoursText: String = ""
    switch day {
    case .open:
        businessHoursText += L.peerInfo.businessHoursOpens24Hours
    case .closed:
        businessHoursText += L.peerInfo.businessHoursClosed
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



final class PeerInfoLocationRowItem : PeerInfoRowItem {


    let context: any AccountContextProtocol
    let location: TelegramBusinessLocation
    let title: String
    let titleFont: NSFont = .normal(.text)
    let addressFont: NSFont = .normal(.title)
    private var measuredTextWidth: CGFloat?
    private var titleSize: CGSize = .zero
    private var addressSize: CGSize = .zero
    let arguments: TransformImageArguments?
    let media: TelegramMediaImage?
    let resource: MapSnapshotMediaResource?
    let open:()->Void
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, location: TelegramBusinessLocation, viewType: PeerInfoViewType, open:@escaping()->Void) {
        self.context = context
        self.open = open
        self.location = location
        self.title = L.peerInfo.businessLocation.localizedLowercase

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

        let width = availableTextWidth
        if measuredTextWidth != width {
            measuredTextWidth = width
            let titleText = NSAttributedString.initialize(string: title, color: theme.colors.grayText, font: titleFont)
            let addressText = NSAttributedString.initialize(string: location.address, color: theme.colors.text, font: addressFont)
            titleSize = TextSystem.shapeAttributedText(titleText, maxWidth: width, alignment: .natural)?.size ?? .zero
            addressSize = TextSystem.shapeAttributedText(addressText, maxWidth: width, alignment: .natural)?.size ?? .zero
        }
        return true
    }

    var availableTextWidth: CGFloat {
        max(1, blockWidth - viewType.innerInset.left * 2 - (resource == nil ? 0 : 60))
    }

    override var height: CGFloat {
        return viewType.innerInset.top + max(50, titleSize.height + 4 + addressSize.height) + viewType.innerInset.bottom
    }

    override var accessibilityLabel: String? {
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    override var accessibilityValue: String? {
        return location.address.trimmingCharacters(in: .whitespacesAndNewlines)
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
}



final class PeerInfoHoursCaption {
    let text: String
    let color: NSColor
    let font: NSFont
    private let alignment: TextSystem.AttributedTextAlignment
    private let lineLimit: Int?
    private(set) var width: CGFloat?
    private var measuredLayout: LoomHostTextLayout?

    init(_ text: String, color: NSColor, font: NSFont, alignment: TextSystem.AttributedTextAlignment = .natural, lineLimit: Int? = 1) {
        self.text = text
        self.color = color
        self.font = font
        self.alignment = alignment
        self.lineLimit = lineLimit
    }

    var size: CGSize { measuredLayout?.size ?? .zero }

    var spokenText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func measure(width: CGFloat) {
        guard self.width != width else { return }
        self.width = width
        measuredLayout = shape(color: color, width: width)
    }

    func layout(color: NSColor) -> LoomHostTextLayout? {
        guard let width, color != self.color else { return measuredLayout }
        return shape(color: color, width: width)
    }

    private func shape(color: NSColor, width: CGFloat) -> LoomHostTextLayout? {
        TextSystem.shapeAttributedText(.initialize(string: text, color: color, font: font), maxWidth: width,
                                       alignment: alignment, lineLimit: lineLimit)
    }
}

final class PeerInfoHoursRowItem : PeerInfoRowItem {

    struct Day {
        let day: PeerInfoHoursCaption
        let hours: [PeerInfoHoursCaption]

        init(day: String, hours: String) {
            self.day = .init(day, color: theme.colors.text, font: .normal(.text))
            self.hours = hours.components(separatedBy: "\n").map {
                .init($0, color: theme.colors.grayText, font: .normal(.text))
            }
        }

        var height: CGFloat {
            8 + max(day.size.height, hours.reduce(0) { $0 + $1.size.height } + CGFloat(max(0, hours.count - 1)) * 4)
        }
    }

    let days: [Day]
    let isOpen: Bool
    let titleLayout: PeerInfoHoursCaption
    let statusLayout: PeerInfoHoursCaption
    let todayHoursLayout: PeerInfoHoursCaption
    let revealed: Bool
    let open:()->Void
    let displayZoneText: PeerInfoHoursCaption?
    let toggleDisplayZoneTime:()->Void
    init(_ initialSize: NSSize, stableId: AnyHashable, revealed: Bool, businessHours: TelegramBusinessHours, displayLocalTimezone: Bool, date: Date = Date(), deviceZone: TimeZone = .current, viewType: PeerInfoViewType, open:@escaping()->Void, toggleDisplayZoneTime:@escaping()->Void) {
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
            displayZoneText = .init(displayLocalTimezone ? L.peerInfo.businessHoursLocal : L.peerInfo.businessHoursMy, color: theme.colors.accent, font: .normal(.small), alignment: .center)
        } else {
            displayZoneText = nil
        }

        let intervals = businessHours.weeklyTimeIntervals.map { ProfileWeekInterval(start: $0.startMinute, end: $0.endMinute) }
        let state = profileBusinessHoursState(intervals: intervals, nowWeekMinute: now.weekMinute)
        isOpen = state == .open
        let openStatusText = isOpen ? L.peerInfo.businessHoursCurrentOpen : L.peerInfo.businessHoursCurrentClosed
        var currentDayStatusText = dayBusinessHoursText(businessDays[now.dayIndex], offsetMinutes: timezoneOffsetMinutes)
        if case let .closed(minutesUntilOpen?) = state {
            if minutesUntilOpen < 60 {
                currentDayStatusText = L.peerInfo.businessHoursCurrentOpenInMinutes(minutesUntilOpen)
            } else if minutesUntilOpen < 6 * 60 {
                currentDayStatusText = L.peerInfo.businessHoursCurrentOpenInHours(minutesUntilOpen / 60)
            } else {
                let openDate = date.addingTimeInterval(Double(minutesUntilOpen * 60))
                let openTimestamp = Int32(openDate.timeIntervalSince1970)
                let displayOffset = displayLocalTimezone ? 0 : Int32(businessZone.secondsFromGMT(for: openDate) - deviceZone.secondsFromGMT(for: openDate))
                let dateText = stringForRelativeSymbolicTimestamp(relativeTimestamp: openTimestamp + displayOffset, relativeTo: Int32(date.timeIntervalSince1970))
                currentDayStatusText = L.peerInfo.businessHoursCurrentOpenIn(dateText)
            }
        }

        titleLayout = .init(L.peerInfo.businessHours.localizedLowercase, color: theme.colors.grayText, font: .normal(.text))
        statusLayout = .init(openStatusText, color: isOpen ? theme.colors.greenUI : theme.colors.redUI, font: .normal(.title))
        todayHoursLayout = .init(currentDayStatusText, color: theme.colors.grayText, font: .normal(.text), alignment: .naturalTrailing, lineLimit: nil)

        var days: [Day] = []

        for i in profileBusinessDaysAfterToday(todayIndex: now.dayIndex) {
            let dayTitleValue: String
            switch i {
            case 0:
                dayTitleValue = L.weekday.monday
            case 1:
                dayTitleValue = L.weekday.tuesday
            case 2:
                dayTitleValue = L.weekday.wednesday
            case 3:
                dayTitleValue = L.weekday.thursday
            case 4:
                dayTitleValue = L.weekday.friday
            case 5:
                dayTitleValue = L.weekday.saturday
            case 6:
                dayTitleValue = L.weekday.sunday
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
        todayHoursLayout.measure(width: max(1, rightColumnWidth - statusLayout.size.width - 8))
        displayZoneText?.measure(width: max(1, rightColumnWidth - 10))
        for day in days {
            day.day.measure(width: rightColumnWidth)
            for hour in day.hours {
                hour.measure(width: max(1, rightColumnWidth - day.day.size.width - 8))
            }
        }
        return true
    }

    var chevronInset: CGFloat {
        theme.icons.general_chevron_down.systemSize.width + 6
    }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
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
        viewType.innerInset.top + titleLayout.size.height + 4
    }

    var summaryBottom: CGFloat {
        statusY + max(statusLayout.size.height, todayHoursLayout.size.height)
    }

    var basicHeight: CGFloat {
        summaryBottom + (displayZoneText.map { $0.size.height + 8 } ?? 0)
    }

    override var accessibilityLabel: String? {
        return titleLayout.spokenText
    }

    override var accessibilityValue: String? {
        var parts = [statusLayout.spokenText, todayHoursLayout.spokenText]
        if revealed {
            for day in days {
                parts.append(day.day.spokenText + " " + day.hours.map { $0.spokenText }.joined(separator: ", "))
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
}

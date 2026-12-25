import Foundation
import TelegramCore
import Postbox
import HostedRows
import PlatformServices
import TelegramMediaResources
import TelegramContext
import TelegramUtils
import TelegramTheme
import TelegramMediaImages
import LoomCore
import LoomUI

private let businessCardInsets = PlatformEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)

private func businessHoursPresentation(_ hours: TelegramBusinessHours, date: Date, deviceZone: TimeZone,
                                       displayLocalTimezone: Bool, revealed: Bool) -> LoomRecord {
    let businessZone = FoundationTimeZone.zone(identifier: hours.timezoneId) ?? deviceZone
    let now = profileBusinessWeekNow(zone: businessZone, date: date)
    let localOffset = profileTimezoneOffsetMinutes(businessZone: businessZone, deviceZone: deviceZone, date: date)
    guard let runtime = try? PeerInfoStructure.makeRuntime(document: "peer.info.business-hours",
                                                          environment: PeerInfoPresentationLocalization.shared) else { return [:] }
    let intervals = hours.weeklyTimeIntervals.map { Value.record(["start": .int($0.startMinute), "end": .int($0.endMinute)]) }
    let data: Value = .record([
        "today": .int(now.dayIndex), "weekMinute": .int(now.weekMinute), "intervals": .list(intervals),
        "localOffset": .int(localOffset), "local": .bool(displayLocalTimezone), "revealed": .bool(revealed),
    ])
    guard runtime.handle("schedule", [data]), case let .record(plan)? = runtime.value(of: "result") else { return [:] }
    var clock: LoomRecord = [:]
    for minute in (plan["clockMinutes"]?.asList ?? []).compactMap(\.asInt) {
        let key = String(minute)
        if clock[key] == nil {
            clock[key] = .string(stringForShortTimestamp(hours: Int32(minute / 60), minutes: Int32(minute % 60)))
        }
    }
    let openingDate = plan["openingSeconds"]?.asInt.map { offset in
        let opening = date.addingTimeInterval(Double(offset))
        let shift = plan["shiftOpeningDate"] == .bool(true) ? businessZone.secondsFromGMT(for: opening) - deviceZone.secondsFromGMT(for: opening) : 0
        return stringForRelativeSymbolicTimestamp(relativeTimestamp: Int32(opening.timeIntervalSince1970) + Int32(shift),
                                                  relativeTo: Int32(date.timeIntervalSince1970))
    }
    guard runtime.handle("presentation", [.record(plan), .record(clock), openingDate.map(Value.string) ?? .null]),
          case let .record(presentation)? = runtime.value(of: "result") else { return [:] }
    return presentation
}

final class PeerInfoLocationRowItem: PeerInfoButtonRowItem {
    let context: any AccountContextProtocol
    let location: TelegramBusinessLocation
    let title: String
    let arguments: TransformImageArguments?
    let media: TelegramMediaImage?
    let resource: MapSnapshotMediaResource?
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, location: TelegramBusinessLocation, viewType: PeerInfoViewType, open:@escaping()->Void) {
        self.context = context
        self.location = location
        self.title = L.peerInfo.businessLocation.localizedLowercase

        if let coordinates = location.coordinates {
            let resource = MapSnapshotMediaResource(latitude: coordinates.latitude, longitude: coordinates.longitude, width: 320 * 2, height: 120 * 2, zoom: 15)

            self.resource = resource

            let imageSize = NSMakeSize(50, 50)

            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(imageSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)

            self.media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id((resource.latitude * resource.longitude).hashValue)), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

            self.arguments = TransformImageArguments(corners: LoomImageOptions(radius: 8), imageSize: imageSize, boundingSize: imageSize)
        } else {
            self.resource = nil
            self.media = nil
            self.arguments = nil
        }

        super.init(initialSize, stableId: stableId, viewType: viewType.withUpdatedInsets(businessCardInsets), action: open,
                   customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
    }

    override var height: CGFloat { documentHeight > 0 ? documentHeight : 70 }

    override var accessibilityLabel: String? {
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    override var accessibilityValue: String? {
        return location.address.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

final class PeerInfoHoursRowItem: PeerInfoButtonRowItem {
    let schedule: LoomRecord
    let revealed: Bool
    let toggleDisplayZoneTime: () -> Void
    private var measuredWidth: CGFloat?
    private var appearance: PeerInfoCardAppearance?
    private(set) var layout: LoomRecord = [:]

    init(_ initialSize: NSSize, stableId: AnyHashable, revealed: Bool, businessHours: TelegramBusinessHours, displayLocalTimezone: Bool, date: Date = Date(), deviceZone: TimeZone = .current, viewType: PeerInfoViewType, open: @escaping () -> Void, toggleDisplayZoneTime: @escaping () -> Void) {
        self.revealed = revealed
        self.toggleDisplayZoneTime = toggleDisplayZoneTime
        schedule = businessHoursPresentation(businessHours, date: date, deviceZone: deviceZone, displayLocalTimezone: displayLocalTimezone, revealed: revealed)
        super.init(initialSize, stableId: stableId, viewType: viewType.withUpdatedInsets(businessCardInsets), action: open,
                   customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        measure(appearance)
        return result
    }

    func measure(_ ink: PeerInfoCardAppearance?) {
        guard blockWidth != measuredWidth || ink != appearance else { return }
        measuredWidth = blockWidth
        appearance = ink
        func color(_ value: PlatformColor) -> Value { .string(PeerInfoLoomRowsItem.hex(value)) }
        layout = PeerInfoStructure.record("layout", [
            "schedule": .record(schedule), "width": .double(blockWidth), "leading": .double(PeerInfoCardAppearance.valueLeading), "trailing": .double(PeerInfoCardAppearance.valueTrailing), "revealed": .bool(revealed),
            "arrow": .double(theme.icons[.general_chevron_down].systemSize.width), "label": color(ink?.label ?? theme.colors.grayText), "text": color(ink == nil ? theme.colors.text : .white),
            "accent": color(ink == nil ? theme.colors.accent : .white), "closed": color(ink?.label ?? theme.colors.redUI), "open": color(ink == nil ? theme.colors.greenUI : .white)
        ], document: "peer.info.business-hours")
    }

    var displayZoneText: String? { schedule["zone"]?.asString }
    override var height: CGFloat { layout.dimension("height") }
    override var accessibilityLabel: String? { layout["accessibilityLabel"]?.asString }
    override var accessibilityValue: String? { schedule["accessibility"]?.asString }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        guard let previous = previous as? PeerInfoHoursRowItem else { return nil }
        return previous.revealed != revealed || abs(previous.height - height) > 0.5 ? .top : nil
    }
}

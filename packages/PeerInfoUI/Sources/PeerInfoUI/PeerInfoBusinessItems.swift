import InputDataUI
import Foundation
import Localization
import TelegramCore
import HostedRows
import PlatformServices
import TelegramMediaResources
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import LoomCore
import LoomUI

private let businessCardInsets = PlatformEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)

func businessOpening(from date: Date, afterMinutes minutes: Int, in zone: TimeZone) -> Date? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    var wallTime = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    wallTime.minute = (wallTime.minute ?? 0) + minutes
    return calendar.date(from: wallTime)
}

private func businessHoursPresentation(_ hours: TelegramBusinessHours, date: Date, deviceZone: TimeZone,
                                       displayLocalTimezone: Bool, revealed: Bool) -> LoomRecord {
    let businessZone = FoundationTimeZone.zone(identifier: hours.timezoneId) ?? deviceZone
    let now = profileBusinessWeekNow(zone: businessZone, date: date)
    let localOffset = profileTimezoneOffsetMinutes(businessZone: businessZone, deviceZone: deviceZone, date: date)
    guard let runtime = try? PeerInfoStructure.makeRuntime(document: "peer.info.business-hours", environment: LoomStrings.shared) else { return [:] }
    let intervals = hours.weeklyTimeIntervals.map { Value.record(["start": .int($0.startMinute), "end": .int($0.endMinute)]) }
    guard case let .record(plan)? = runtime.run("schedule", [.record([
        "today": .int(now.dayIndex), "weekMinute": .int(now.weekMinute), "intervals": .list(intervals),
        "localOffset": .int(localOffset), "local": .bool(displayLocalTimezone), "revealed": .bool(revealed),
    ])], reading: "result") else { return [:] }
    let clock = LoomRecord(pairs: Set((plan["clockMinutes"]?.asList ?? []).compactMap(\.asInt)).map { minute in
        (String(minute), .string(stringForShortTimestamp(hours: Int32(minute / 60), minutes: Int32(minute % 60))))
    })
    let openingDate = plan["openingSeconds"]?.asInt.flatMap { offset -> String? in
        guard let opening = businessOpening(from: date, afterMinutes: offset / 60, in: businessZone) else { return nil }
        let shift = plan["shiftOpeningDate"] == .bool(true) ? businessZone.secondsFromGMT(for: opening) - deviceZone.secondsFromGMT(for: opening) : 0
        return stringForRelativeSymbolicTimestamp(relativeTimestamp: Int32(opening.timeIntervalSince1970) + Int32(shift),
                                                  relativeTo: Int32(date.timeIntervalSince1970))
    }
    guard case let .record(presentation)? = runtime.run("presentation", [.record(plan), .record(clock), openingDate.map(Value.string) ?? .null], reading: "result") else { return [:] }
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
        let imageSize = NSMakeSize(50, 50)
        resource = location.coordinates.map { MapSnapshotMediaResource(latitude: $0.latitude, longitude: $0.longitude, width: 640, height: 240, zoom: 15) }
        arguments = resource.map { _ in TransformImageArguments(corners: LoomImageOptions(radius: 8), imageSize: imageSize, boundingSize: imageSize) }
        media = resource.map { resource in
            let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(imageSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: EngineMedia.Id.Id((resource.latitude * resource.longitude).hashValue)), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        super.init(initialSize, stableId: stableId, viewType: viewType.withUpdatedInsets(businessCardInsets), action: open)
    }

    override var height: CGFloat { documentHeight > 0 ? documentHeight : 70 }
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
        super.init(initialSize, stableId: stableId, viewType: viewType.withUpdatedInsets(businessCardInsets), action: open)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        defer { measure(appearance) }
        return super.makeSize(width, oldWidth: oldWidth)
    }

    func measure(_ ink: PeerInfoCardAppearance?) {
        guard blockWidth != measuredWidth || ink != appearance else { return }
        measuredWidth = blockWidth
        appearance = ink
        layout = PeerInfoStructure.record("layout", [
            "schedule": .record(schedule), "language": .string(appCurrentLanguage.baseLanguageCode), "width": .double(blockWidth), "leading": .double(PeerInfoCardAppearance.valueLeading), "trailing": .double(PeerInfoCardAppearance.valueTrailing), "revealed": .bool(revealed),
            "ink": ink?.record["label"] ?? .null
        ], document: "peer.info.business-hours")
    }

    var displayZoneText: String? { schedule["zone"]?.asString }
    override var height: CGFloat { layout.dimension("height") }

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        guard let previous = previous as? PeerInfoHoursRowItem else { return nil }
        return previous.revealed != revealed || abs(previous.height - height) > 0.5 ? .top : nil
    }
}

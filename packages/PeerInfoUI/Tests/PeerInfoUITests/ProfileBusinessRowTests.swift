import Foundation
import LoomCore
import PlatformServices
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class ProfileBusinessRowTests: PeerInfoInstalledTestCase {
    func testSundayOpeningAcrossNewYorkClockChanges() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var cursor = Date(timeIntervalSince1970: 220_924_800)
        for _ in 0..<100 {
            let change = try XCTUnwrap(zone.nextDaylightSavingTimeTransition(after: cursor))
            let saturday = change.addingTimeInterval(-6 * 3600)
            let hours = zone.isDaylightSavingTime(for: saturday) ? 14 : 12
            XCTAssertEqual(businessOpening(from: saturday, afterMinutes: 780, in: zone), saturday.addingTimeInterval(Double(hours * 3600)))
            let ordinary = saturday.addingTimeInterval(-7 * 86400)
            XCTAssertEqual(businessOpening(from: ordinary, afterMinutes: 780, in: zone), ordinary.addingTimeInterval(13 * 3600))
            cursor = change.addingTimeInterval(86400)
        }
    }

    func testBusinessMapUsesTheProfileNameAndStreet() {
        let peer = testUser(firstName: "Workshop"), profile = testUserArgs(peerId: peer.id)
        let location = TelegramBusinessLocation(address: "Main St", coordinates: .init(latitude: 40.5, longitude: 10.5))
        XCTAssertEqual(profile.locationVenue(peer, location), ["title": "Workshop", "address": "Main St", "latitude": 40.5, "longitude": 10.5])
        XCTAssertNil(profile.locationVenue(peer, TelegramBusinessLocation(address: "Main St", coordinates: nil)))
    }

    func testLocationAddressHoursAndCardWidthAlignment() throws {
        let size = CGSize(width: 360, height: 50)
        var opens = 0
        let location = PeerInfoLocationRowItem(size, stableId: "location", context: EntryTestContext(),
                                               location: TelegramBusinessLocation(address: "  Boston, MA  ", coordinates: nil), viewType: .singleItem, open: { opens += 1 })
        try checkProfileButton(location, value: "Boston, MA", press: "row")
        XCTAssertEqual(opens, 1)

        let address = "ساحة البلدية، الدور الخامس\nالحي الشرقي، المدخل الجنوبي\nالطابق الرابع، الباب ١٨\nالبريد ٢٢٥١"
        let addr = TextAndLabelItem(size, stableId: "address", label: "Location", copyMenuText: "Copy", text: address, context: nil, viewType: .singleItem, profileStyle: true)
        _ = addr.makeSize(360, oldWidth: 0)
        XCTAssertFalse(addr.expanded || addr.showsCopyButton)
        XCTAssertTrue(addr.selectsWholeText && addr.displayedValue.string == address)
        addr.expanded = true
        _ = addr.makeSize(210, oldWidth: 360)
        addr.updateProfileText(PeerInfoCardAppearance(edge: PlatformColor(red: 0.33, green: 0.43, blue: 0.74, alpha: 1)))
        XCTAssertTrue(addr.expanded && addr.displayedValue.string == address)

        let hours = TelegramBusinessHours(timezoneId: "UTC", weeklyTimeIntervals: [.init(startMinute: 10, endMinute: 90)])
        let zone = TimeZone(secondsFromGMT: -7_200)!
        let expanded = PeerInfoHoursRowItem(CGSize(width: 390, height: 50), stableId: "hours", revealed: true, businessHours: hours, displayLocalTimezone: true, deviceZone: zone, viewType: .lastItem, open: {}, toggleDisplayZoneTime: {})
        let collapsed = PeerInfoHoursRowItem(CGSize(width: 390, height: 50), stableId: "hours", revealed: false, businessHours: hours, displayLocalTimezone: true, deviceZone: zone, viewType: .lastItem, open: {}, toggleDisplayZoneTime: {})
        _ = expanded.makeSize(390, oldWidth: 0); _ = collapsed.makeSize(390, oldWidth: 0)
        XCTAssertEqual(expanded.cardLayout?.cornerRadius, 26)
        XCTAssertEqual(expanded.blockWidth, 350)
        XCTAssertGreaterThan(expanded.height, collapsed.height)
        XCTAssertEqual(expanded.resizeAnchor(previous: collapsed), .top)
        _ = expanded.makeSize(340, oldWidth: 390)
        XCTAssertEqual(expanded.blockWidth, 300)

        let wide = CGSize(width: 800, height: 50)
        let about = TextAndLabelItem(wide, stableId: "about", label: "About", copyMenuText: "Copy", text: "Bot information", context: nil, viewType: .singleItem, profileStyle: true)
        let action = PeerInfoActionRowItem(wide, stableId: "add", role: ["title": "Add To Group", "tone": "accent"], viewType: .singleItem)
        let footer = PeerInfoSectionTextItem.make(wide, stableId: "footer", text: "Bot description", viewType: .textBottomItem)
        XCTAssertEqual(action.blockWidth, 600)
        for item in [action as PeerInfoRowItem, footer] {
            PeerInfoCardAppearance.applyCardLayout(to: item)
            XCTAssertEqual(item.blockWidth, 674)
        }
        var previous = wide.width
        for width: CGFloat in [800, 390, 706, 800] {
            _ = about.makeSize(width, oldWidth: previous); _ = action.makeSize(width, oldWidth: previous); _ = footer.makeSize(width, oldWidth: previous)
            XCTAssertEqual(action.blockWidth, about.blockWidth); XCTAssertEqual(footer.blockWidth, about.blockWidth)
            previous = width
        }
        var launched = false
        let bot = TextAndLabelItem(wide, stableId: "app", label: "", copyMenuText: "", text: "", context: nil, viewType: .innerItem, profileStyle: true, canCopy: false, launchApp: { launched = true })
        bot.profileRole = ["kind": "about"]
        _ = bot.makeSize(wide.width, oldWidth: 0)
        try checkProfileButton(bot, id: "launch:r0", press: "launch")
        XCTAssertTrue(launched && bot.isProfileLaunchButtonOnly && bot.blockWidth == 674)
        XCTAssertEqual(about.menu(in: nil).map(\.title), ["Copy"])
        XCTAssertTrue(bot.menu(in: nil).isEmpty && action.menu(in: nil).isEmpty)
    }

    func testCaptionsHandTheirTextToTheDocumentAndTakeItsHeight() throws {
        let size = CGSize(width: 390, height: 50), text = "🤡 See example.com\nlet x"
        func range(_ part: String) -> Range<Int> { let found = (text as NSString).range(of: part); return found.location ..< NSMaxRange(found) }
        let entities = [MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 77)), MessageTextEntity(range: range("example.com"), type: .Url),
                        MessageTextEntity(range: range("let x"), type: .Pre(language: "swift"))]
        let value = PeerInfoRowText(entities, text, EntryTestContext(), fontSize: 13, openInfo: { _, _, _, _ in })
        let rows = [PeerInfoSectionTextItem.make(size, stableId: "title", text: "Checks", viewType: .textTopItem),
                    PeerInfoSectionTextItem.make(size, stableId: "caption", text: .text(value), viewType: .textBottomItem)]
        let card = PeerInfoLoomRowsItem(size, stableId: "card", context: EntryTestContext(), rows: rows)
        let records = fields(card.record())["rows"]?.asList?.map(fields) ?? []
        XCTAssertEqual(records.map { $0["kind"] }, ["header", "footer"])
        XCTAssertEqual(records.map { [$0["top"], $0["bottom"]] }, [[.double(0), .double(5)], [.double(9), .double(2)]])
        let spans = try XCTUnwrap(records.last?["spans"]?.asList).map(fields)
        XCTAssertEqual(spans.compactMap { $0["emoji"] }, ["77"])
        XCTAssertNotNil(card.linkValue(try XCTUnwrap(spans.compactMap { $0["link"]?.asString }.first)))
        XCTAssertEqual(spans.compactMap { $0["pre"].flatMap { fields($0)["language"] } }, ["swift"])
        XCTAssertTrue(card.containsInfoText && card.height == 0)
        let frames = ["r0": CGRect(x: 0, y: 0, width: 350, height: 19), "r1": CGRect(x: 0, y: 19, width: 350, height: 61)]
        XCTAssertTrue(card.readDocumentHeights { frames[$0] })
        XCTAssertEqual(rows.map(\.height), [19, 61])
        XCTAssertEqual(card.height, 80)
    }

    private func fields(_ value: Value) -> LoomRecord {
        guard case let .record(fields) = value else { return [:] }
        return fields
    }
}

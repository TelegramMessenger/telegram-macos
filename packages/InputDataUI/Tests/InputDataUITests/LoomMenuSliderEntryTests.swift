import LoomCore
import LoomTelegram
import XCTest
@testable import InputDataUI

final class LoomMenuSliderEntryTests: XCTestCase {
    func testSliderItemBecomesAnInertSliderRowThatKeepsItsPick() throws {
        let items = LoomMenuItem.parse(.list([
            .record(["title": .string("Playback speed"), "id": .string("rate"), "slider": .record(["min": .double(0.2), "max": .double(2.5), "mid": .int(1), "value": .double(1.5), "icon": .string("menu_speed")])]),
            .record(["title": .string("1.5x"), "id": .string("label"), "iconSpace": .bool(true), "picks": .bool(false)]),
        ]))
        let (entries, leaves) = LoomMenuDocument.entries(items, hasIcon: { _ in true }, sliderLine: "#3a3a3c")
        XCTAssertEqual(leaves.map(\.reply), [.string("rate"), .string("label")])
        XCTAssertTrue(entries[0].inert)
        XCTAssertFalse(entries[1].inert)
        guard case let .record(fields) = entries[0].data else { return XCTFail("slider row has no record") }
        XCTAssertEqual(fields["row"], .string("slider"))
        XCTAssertEqual(fields["pick"], .int(0))
        XCTAssertEqual(fields["lottieOn"], .string("menu_speed"))
        XCTAssertEqual(fields["lottieOff"], .string("menu_speed"))
        XCTAssertEqual(fields["label"], .string("Playback speed"))
        XCTAssertEqual(fields["slider"], .record(["min": .double(0.2), "max": .double(2.5), "value": .double(1.5), "mid": .double(1), "line": .string("#3a3a3c")]))
        guard case let .record(label) = entries[1].data else { return XCTFail("label row has no record") }
        XCTAssertEqual(label["iconSpace"], .bool(true))
        XCTAssertEqual(label["pick"], .int(1))
        XCTAssertFalse(leaves[1].picks)
    }

    func testSliderEventsKeepTheMenuOpenAndReportFinalValuesLikeTheLegacyRow() throws {
        let items = LoomMenuItem.parse(.list([
            .record(["title": .string("Speed"), "id": .string("rate"), "slider": .record(["min": .double(0.2), "max": .double(2.5), "value": .double(1)])]),
            .record(["title": .string("Auto"), "id": .string("auto")]),
        ]))
        let session = LoomDocumentMenuSession(view: nil, leaves: LoomMenuDocument.entries(items, hasIcon: { _ in true }, sliderLine: "#000000").leaves, sliderLine: "#000000")
        var slides: [(Value, Double, Bool)] = []
        var picks: [Value] = []
        let pick: (LoomMenuItem) -> Void = { picks.append($0.reply) }
        let slide: (LoomMenuItem, Double, Bool) -> Void = { slides.append(($0.reply, $1, $2)) }
        XCTAssertFalse(session.rowEvent([.int(0), .string("slider"), .double(1.5)], pick: pick, slide: slide))
        XCTAssertFalse(session.rowEvent([.int(0), .string("sliderStart")], pick: pick, slide: slide))
        XCTAssertFalse(session.rowEvent([.int(0), .string("slider"), .double(9)], pick: pick, slide: slide))
        XCTAssertFalse(session.rowEvent([.int(0), .string("sliderEnd")], pick: pick, slide: slide))
        XCTAssertFalse(session.rowEvent([.int(1), .string("slider"), .double(1)], pick: pick, slide: slide))
        XCTAssertEqual(slides.map(\.0), [.string("rate"), .string("rate"), .string("rate")])
        XCTAssertEqual(slides.map(\.1), [1.5, 2.5, 2.5])
        XCTAssertEqual(slides.map(\.2), [true, false, true])
        XCTAssertEqual(session.leaves[0].slider?.value, 2.5)
        XCTAssertTrue(picks.isEmpty)
        XCTAssertTrue(session.rowEvent([.int(1), .string("strip"), .string("tile")], pick: pick, slide: slide))
        XCTAssertEqual(picks, [.string("tile")])
    }

    func testRowsWithoutSliderKeepTheirOrdinaryFields() throws {
        let (entries, _) = LoomMenuDocument.entries(LoomMenuItem.parse(.list([.record(["title": .string("Reset"), "id": .string("reset"), "icon": .string("menu_reset")])])), hasIcon: { _ in true }, sliderLine: "#000000")
        guard case let .record(fields) = entries[0].data else { return XCTFail("row has no record") }
        XCTAssertNil(fields["row"])
        XCTAssertNil(fields["slider"])
        XCTAssertEqual(fields["lottie"], .string("menu_reset"))
    }
}

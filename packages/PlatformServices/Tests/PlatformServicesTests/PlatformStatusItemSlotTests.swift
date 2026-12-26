import XCTest
@testable import PlatformServices

final class PlatformStatusItemSlotTests: XCTestCase {
    private let recorder = Recorder()
    private lazy var slot = recorder.slot()
    private final class Recorder {
        final class Item: PlatformStatusItem {
            let id: Int
            let recorder: Recorder

            init(id: Int, recorder: Recorder) {
                self.id = id
                self.recorder = recorder
            }

            func remove() { recorder.events.append("remove \(id)") }
        }

        var events: [String] = []
        var supported = true

        func slot() -> PlatformStatusItemSlot {
            PlatformStatusItemSlot { [unowned self] in
                guard self.supported else { return nil }
                self.events.append("create \(self.events.count / 2 + 1)")
                return Item(id: self.events.count / 2 + 1, recorder: self)
            }
        }
    }

    func testOnOnOffOffCreatesAndRemovesOnce() {
        slot.show(true)
        let first = slot.item
        slot.show(true)
        XCTAssertTrue(slot.item === first)
        slot.show(false)
        slot.show(false)
        XCTAssertNil(slot.item)
        XCTAssertEqual(recorder.events, ["create 1", "remove 1"])
    }

    func testOnlyANewItemAsksForSetup() {
        XCTAssertTrue(slot.show(true))
        XCTAssertFalse(slot.show(true))
        XCTAssertFalse(slot.show(false))
        XCTAssertTrue(slot.show(true))
        recorder.supported = false
        XCTAssertFalse(slot.show(false))
        XCTAssertFalse(slot.show(true))
    }

    func testTeardownWhileShownRemovesTheItem() {
        var slot: PlatformStatusItemSlot? = recorder.slot()
        slot?.show(true)
        slot?.show(false)
        slot?.show(true)
        slot = nil
        XCTAssertEqual(recorder.events, ["create 1", "remove 1", "create 2", "remove 2"])
    }

    func testTeardownWhileHiddenRemovesNothing() {
        var slot: PlatformStatusItemSlot? = recorder.slot()
        slot?.show(false)
        slot = nil
        XCTAssertEqual(recorder.events, [])
    }

    func testAnUnsupportedProviderShowsNoItem() {
        recorder.supported = false
        slot.show(true)
        XCTAssertNil(slot.item)
        slot.show(false)
        XCTAssertEqual(recorder.events, [])
    }

    func testTheHeadlessApplicationHasNoStatusItem() {
        XCTAssertNil(HeadlessPlatform().application.makeStatusItem())
    }
}

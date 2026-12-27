import AppKit
import CoreSpotlight
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacSearchIndexTests: XCTestCase {
    private var added: [[CSSearchableItem]] = []
    private var deleted: [[String]] = []
    private lazy var index = MacSearchIndex(add: { [unowned self] in self.added.append($0) }, delete: { [unowned self] in self.deleted.append($0) })

    private func entry(_ id: String, thumbnail: PlatformImage? = nil) -> PlatformSearchEntry {
        PlatformSearchEntry(id: id, title: "Anna → home", detail: "Popular contact in telegram", thumbnail: thumbnail, kind: "Contact")
    }

    func testEntriesKeepTheirSpotlightAttributes() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 0, 255, 255]))
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: pixels))
        index.update([entry("1", thumbnail: image), entry("2"), entry("3", thumbnail: image)])
        XCTAssertEqual(added.count, 1)
        let items = try XCTUnwrap(added.first)
        XCTAssertEqual(items.map(\.uniqueIdentifier), ["1", "2", "3"])
        for item in items {
            XCTAssertEqual(item.domainIdentifier, Bundle.main.bundleIdentifier)
            XCTAssertEqual(item.attributeSet.title, "Anna → home")
            XCTAssertEqual(item.attributeSet.contentDescription, "Popular contact in telegram")
            XCTAssertEqual(item.attributeSet.creator, "Telegram")
            XCTAssertEqual(item.attributeSet.kind, "Contact")
        }
        let expected = try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(image.cgImage)).representation(using: .png, properties: [:]))
        XCTAssertEqual(items.map(\.attributeSet.thumbnailData), [expected, nil, expected])
        XCTAssertEqual(NSBitmapImageRep(data: expected)?.pixelsWide, 2)
        XCTAssertEqual(deleted, [])
    }

    func testThumbnailsKeepTheirDimensionsWhenTheyShareTheSamePixels() throws {
        let horizontal = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255, 0, 0, 255, 255]))))
        let vertical = PlatformImage(width: 1, height: 2, storage: horizontal.storage)
        index.update([entry("1", thumbnail: horizontal), entry("2", thumbnail: vertical)])
        let items = try XCTUnwrap(added.first)
        let images = try items.map { item in try XCTUnwrap(item.attributeSet.thumbnailData.flatMap { NSBitmapImageRep(data: $0) }) }
        XCTAssertEqual(images.map(\.pixelsWide), [2, 1])
        XCTAssertEqual(images.map(\.pixelsHigh), [1, 2])
    }

    func testEraseFinishesBeforeNewSearchResultsAppear() throws {
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        MacSearchIndex().prepare(erasing: true, defaults: defaults) { $0(CocoaError(.userCancelled)) }
        var finish: ((Error?) -> Void)?
        index.prepare(erasing: false, defaults: defaults) { finish = $0 }
        index.update([entry("new"), entry("hidden")])
        index.remove(ids: ["hidden"])
        XCTAssertEqual(deleted, [["hidden"]])
        XCTAssertTrue(added.isEmpty)
        try XCTUnwrap(finish)(nil)
        XCTAssertEqual(added.flatMap { $0.map(\.uniqueIdentifier) }, ["new"])
        index.prepare(erasing: false, defaults: defaults) { _ in XCTFail("Already erased") }
    }

    func testRemovalPassesTheIdentifiers() {
        index.remove(ids: ["1", "2"])
        XCTAssertEqual(deleted, [["1", "2"]])
        XCTAssertEqual(added.count, 0)
    }

    func testOnlyAChosenResultIsReported() {
        var requests: [PlatformSearchRequest] = []
        index.onRequest = { requests.append($0) }
        let chosen = NSUserActivity(activityType: CSSearchableItemActionType)
        index.open(chosen)
        chosen.userInfo = [CSSearchableItemActivityIdentifier: "1"]
        index.open(chosen)
        let other = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        other.userInfo = [CSSearchableItemActivityIdentifier: "2"]
        index.open(other)
        XCTAssertEqual(requests, [.open(id: "1", terms: [])])
    }
}

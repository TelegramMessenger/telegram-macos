import AppKit
import InputDataUI
import Localization
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI
import PeerInfoRules
import SwiftSignalKit
import TelegramCore
import TelegramLinks
import XCTest
@testable import PeerInfoUI

final class PeerMediaLoomRulesWindowTests: PeerInfoInstalledTestCase {
    func testProfilePageFrameHeaderEdgeAndAttachedViews() throws {
        let bar = PeerMediaLoomTabsBar(isProfileIntended: true)
        XCTAssertEqual(bar.facts, peerMediaInitialTabs)
        bar.set(titles: ["Posts", "Gifts", "Groups"], selected: 1)
        bar.set(tabs: [.stories, .gifts, .commonGroups], own: true, canEdit: false)
        XCTAssertEqual(bar.facts["titles"], ["Posts", "Gifts", "Groups"])
        XCTAssertEqual(bar.facts["selected"], 1)
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 77), partialReference: nil,
                                     resource: LocalFileMediaResource(fileId: 77), previewRepresentations: [], videoThumbnails: [],
                                     immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [], alternativeRepresentations: [])
        bar.set(gifts: [.init(id: "a", file: file)])
        XCTAssertEqual(bar.facts["gifts"], [["id": "a", "file": "77"]])
        XCTAssertEqual(bar.facts["giftTab"], 1)
        XCTAssertEqual(bar.facts["mainIds"], [.int(Int(PeerMediaCollectionMode.stories.rawValue)), -5, .null])
        XCTAssertEqual(bar.contentFrame(NSRect(x: 0, y: 64, width: 420, height: 692)), NSRect(x: 20, y: 64, width: 380, height: 692))
        bar.headerOverflow = 64
        XCTAssertEqual(bar.contentFrame(NSRect(x: 0, y: 64, width: 420, height: 692)), NSRect(x: 20, y: -64, width: 380, height: 820))
        XCTAssertEqual(bar.contentFrame(NSRect(x: 0, y: 64, width: 420, height: 622)), NSRect(x: 20, y: -64, width: 380, height: 750))

        let (edgeBar, tabs) = try mountedTabs(isProfileIntended: true)
        let host = View(frame: NSRect(x: 0, y: 0, width: 420, height: 756))
        let pages = LoomPlatformView.openPage(document: Document())
        let shown = NSView()
        let neighbor = NSView()
        shown.addSubview(NSView())
        pages.addSubview(shown)
        host.addSubview(pages)
        host.addSubview(tabs.view)
        tabs.view.frame = NSRect(x: 0, y: 12, width: 420, height: 64)
        XCTAssertTrue(edgeBar.attachedPageViews.isEmpty)
        edgeBar.attach(sections: pages)
        XCTAssertEqual(edgeBar.attachedPageViews.map(ObjectIdentifier.init), [shown].map(ObjectIdentifier.init))
        pages.addSubview(neighbor)
        XCTAssertEqual(edgeBar.attachedPageViews.map(ObjectIdentifier.init), [shown, neighbor].map(ObjectIdentifier.init))
        neighbor.removeFromSuperview()
        XCTAssertEqual(edgeBar.attachedPageViews.map(ObjectIdentifier.init), [shown].map(ObjectIdentifier.init))
        XCTAssertEqual(tabs.view.layer?.masksToBounds, false)
        XCTAssertEqual(edgeBar.facts["edge"], .null)

        edgeBar.headerOverflow = 64
        edgeBar.isHeaderPinned = true
        guard case let .record(pinned) = edgeBar.facts["edge"] else { return XCTFail() }
        XCTAssertEqual(pinned["x"]?.asDouble, 20)
        XCTAssertEqual(pinned["width"]?.asDouble, 380)
        XCTAssertEqual(pinned["pinned"], .bool(true))
        edgeBar.isHeaderPinned = false
        guard case let .record(unpinned) = edgeBar.facts["edge"] else { return XCTFail() }
        XCTAssertEqual(unpinned["pinned"], .bool(false))
        tabs.removeFromSuperview()
        XCTAssertEqual(edgeBar.facts["edge"], .null)
    }
}

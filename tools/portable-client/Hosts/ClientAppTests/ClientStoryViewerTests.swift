@testable import ClientApp
import Foundation
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientStoryViewerTests: SampleStoriesTests {
    private typealias People = SampleStories

    private func at(_ peer: PeerId, _ id: Int64) -> [Int64] { [peer.toInt64(), id] }

    func testAStoryOpensAtTheFirstNewOne() throws {
        let run = try sample()
        try run.open(People.mira)
        XCTAssertEqual(run.focus, at(People.mira, 2))
        let chrome = try XCTUnwrap(run.viewer?.keyScreen?.nestedScreens.first), bar = try XCTUnwrap(chrome.value("bar").fields)
        XCTAssertEqual([bar["count"], bar["selected"], bar["seekable"]], [3, 1, false])
        XCTAssertEqual(chrome.value("head").fields?["author"]?.fields?["label"], "Mira Lindqvist")
        XCTAssertNotEqual(chrome.value("clock"), .null)
    }

    func testStoriesAndPeopleFollowInTheOrderOfTheStripAndTheViewerClosesAfterTheLast() throws {
        let run = try sample()
        try run.open(People.mira)
        var seen = [run.focus]
        while run.viewer != nil {
            let last = run.focus
            run.end()
            try run.app.settle("the story after \(last)") { run.viewer == nil || run.focus != last && run.media?.phase == .playing }
            if run.viewer != nil { seen.append(run.focus) }
        }
        XCTAssertEqual(seen, [at(People.mira, 2), at(People.mira, 3), at(People.noor, 1), at(People.noor, 2), at(People.ada, 1)])
        try run.app.settle("the chats") { run.app.app.window?.value("story") == .null }
        XCTAssertNil(run.app.app.screens["story"])
    }

    func testKeysMoveBetweenStoriesAndPeople() throws {
        let run = try sample()
        try run.open(People.noor)
        XCTAssertEqual(run.focus, at(People.noor, 1))
        run.app.app.window?.key("right", modifiers: 0)
        for (key, target) in [("right", at(People.noor, 2)), ("left", at(People.noor, 1)), ("down", at(People.mira, 2)), ("up", at(People.noor, 1))] {
            XCTAssertEqual(run.app.app.window?.takes(key, modifiers: 0), true, key)
            try run.app.settle(key) { run.focus == target && run.media?.phase == .playing }
        }
        XCTAssertEqual(run.app.app.window?.takes("escape", modifiers: 0), false)
        run.app.app.window?.send("escape")
        try run.app.settle("closed") { run.viewer == nil }
    }

    func testSpaceHoldingAndADialogPauseThePictureAndItsClock() throws {
        let run = try sample()
        try run.open(People.mira)
        let window = try XCTUnwrap(run.app.app.window), chrome = try XCTUnwrap(run.viewer?.keyScreen?.nestedScreens.first)
        func pauses(_ what: String) throws {
            try run.app.settle("pause by \(what)") { run.media?.phase == .paused }
            XCTAssertEqual(chrome.value("clock"), .null, what)
            let position = try XCTUnwrap(run.media?.position)
            run.app.draw(10)
            XCTAssertEqual(run.media?.position, position, what)
        }
        func plays(_ what: String) throws {
            try run.app.settle("play after \(what)") { run.media?.phase == .playing }
            XCTAssertNotEqual(chrome.value("clock"), .null, what)
        }
        XCTAssertTrue(window.takes("space", modifiers: 0))
        XCTAssertTrue(window.takes("space", modifiers: 32))
        try pauses("space")
        XCTAssertTrue(window.takes("space", modifiers: 0))
        try plays("space")
        let middle = CGPoint(x: 560, y: 350)
        window.down(middle, button: 0, clicks: 1, modifiers: 0)
        try pauses("holding")
        XCTAssertEqual(run.focus, at(People.mira, 2))
        run.app.draw(6)
        window.up(middle, button: 0, clicks: 1, modifiers: 0)
        try plays("holding")
        XCTAssertEqual(run.focus, at(People.mira, 2))
        run.app.app.ask(ClientDialog(text: "Question")) { _ in }
        try pauses("a dialog")
        try run.app.tap("dialog-ok")
        try plays("a dialog")
    }

    func testAShownStoryIsMarkedThroughTheEngineAndItsRingChanges() throws {
        let run = try sample()
        XCTAssertEqual(run.unseen(People.mira), 2)
        XCTAssertEqual(run.reads(), [])
        try run.open(People.mira)
        try run.app.settle("one new story") { run.unseen(People.mira) == 1 }
        XCTAssertEqual(run.reads(), [People.mira])
        try run.step("the next story") { run.unseen(People.mira) == 0 }
        XCTAssertEqual(run.unseen(People.noor), 2)
        run.viewer?.escape()
        try run.app.settle("closed") { run.viewer == nil }
        XCTAssertEqual(run.app.app.screens["stories"]?.value("stories").asList?.first { $0.fields?["title"] == "Mira" }?.fields?["unseen"], false)
    }

    func testAStoryIsNotMarkedBeforeItsPictureIsThere() throws {
        let run = try sample()
        run.change { transaction in
            guard let entry = transaction.getStoryItems(peerId: People.ada).first, case let .item(item)? = entry.value.get(Stories.StoredItem.self) else { return XCTFail("no story") }
            let missing = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 1), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 9, height: 16), resource: LocalFileMediaResource(fileId: 9999), progressiveSizes: [], immediateThumbnailData: nil)],
                                             immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let changed = Stories.Item(id: item.id, timestamp: item.timestamp, expirationTimestamp: item.expirationTimestamp, media: missing, alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false,
                                       isPublic: true, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, authorId: nil, folderIds: nil)
            if let value = CodableEntry(Stories.StoredItem.item(changed)) { transaction.setStoryItems(peerId: People.ada, items: [StoryItemsTableEntry(value: value, id: item.id, expirationTimestamp: item.expirationTimestamp, isCloseFriends: false, isLiveStream: false)]) }
        }
        try run.app.tap("story-card-\(People.ada.toInt64())")
        try run.app.settle("a viewer that waits") { run.viewer != nil }
        run.app.draw(20)
        XCTAssertEqual(run.media?.isLoaded, false)
        XCTAssertNotEqual(run.media?.phase, .playing)
        XCTAssertEqual(run.viewer?.keyScreen?.nestedScreens.first?.value("loading").fields?["on"], true)
        run.viewer?.escape()
        try run.app.settle("closed") { run.viewer == nil }
        XCTAssertEqual(run.reads(), [])
        XCTAssertEqual(run.unseen(People.ada), 1)
    }

    func testADeletedStoryGivesWayAndTheLastOneClosesTheViewer() throws {
        let run = try sample()
        try run.open(People.noor)
        try run.step("the second story") { run.focus == self.at(People.noor, 2) && run.media?.phase == .playing }
        run.change { $0.setStoryItems(peerId: People.noor, items: Array($0.getStoryItems(peerId: People.noor).prefix(1))) }
        try run.app.settle("the story before") { run.focus == self.at(People.noor, 1) }
        run.change { $0.setStoryItems(peerId: People.noor, items: []) }
        try run.app.settle("somebody else or nobody") { run.viewer == nil || run.focus.first != People.noor.toInt64() }
        XCTAssertFalse(run.stories?.entries.contains { $0.story.peer.id == People.noor } == true)
    }

    func testAVideoPlaysSeeksAndIsMuted() throws {
        let run = try sample()
        try run.open(People.mira)
        try run.step("the video") { run.focus == self.at(People.mira, 3) && run.media?.phase == .playing }
        let media = try XCTUnwrap(run.media), chrome = try XCTUnwrap(run.viewer?.keyScreen?.nestedScreens.first)
        XCTAssertTrue(media.isVideo)
        XCTAssertEqual(chrome.value("bar").fields?["seekable"], true)
        XCTAssertEqual(chrome.value("head").fields?["muted"]?.fields?["on"], true)
        chrome.send("seek", [0.5])
        XCTAssertNotNil(chrome.emitted?("seek", [0.5]))
        XCTAssertEqual(media.position, 30, accuracy: 2)
        XCTAssertEqual(chrome.value("clock").fields?["seek"], 1)
        _ = chrome.emitted?("mute", [])
        XCTAssertEqual(chrome.value("mute").fields?["silent"], true)
    }

    func testAVideoThatCannotBeReadStaysAsLongAsItLasts() throws {
        readsVideos = false
        let run = try sample()
        try run.open(People.noor)
        XCTAssertEqual(run.focus, at(People.noor, 1))
        XCTAssertEqual(run.media?.isVideo, true)
        XCTAssertEqual(run.media?.duration, 4)
        run.app.draw(60)
        XCTAssertEqual(run.focus, at(People.noor, 1))
        XCTAssertEqual(run.media?.phase, .playing)
    }

    func testTheMenuKeepsWhatTheClientCanDo() throws {
        let run = try sample()
        try run.open(People.noor)
        _ = run.viewer?.keyScreen?.nestedScreens.first?.emitted?("more", [])
        run.app.draw(3)
        let titles = run.app.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString }
        XCTAssertEqual(titles, ["Save Media...", "Hide Stories"])
        try run.app.settle("pause") { run.media?.phase == .paused }
    }

    #if os(Linux)
    func testAHiddenAddressIsShownAndOpensOnlyAfterAYes() throws {
        let portal = Portal()
        Platform.install(ClientServices.linux(helpers: helpers, portal: portal, notifications: nil))
        let run = try sample(), address = "https://example.org/hidden"
        try run.open(People.mira)
        let window = try XCTUnwrap(run.app.app.window), chrome = try XCTUnwrap(run.viewer?.keyScreen?.nestedScreens.first)
        let caption = ClientStoryCaption("Read this, telegram.org", [MessageTextEntity(range: 5 ..< 9, type: .TextUrl(url: address)), MessageTextEntity(range: 11 ..< 23, type: .Url)])
        let links = caption.runs.map(\.link).filter { !$0.isEmpty }
        XCTAssertEqual(links.count, 2)
        for (answer, opened) in [("cancel", []), ("ok", [address])] {
            _ = chrome.emitted?("captionLink", [.string(links[0])])
            try run.app.settle("a question and a pause") { window.value("dialog") != .null && run.media?.phase == .paused }
            XCTAssertEqual(window.value("dialog").fields?["text"], .string(address))
            XCTAssertEqual(portal.opened, [])
            try run.app.tap("dialog-" + answer)
            try run.app.settle("the story goes on after \(answer)") { window.value("dialog") == .null && run.media?.phase == .playing }
            XCTAssertEqual(portal.opened, opened)
        }
        _ = chrome.emitted?("captionLink", [.string(links[1])])
        XCTAssertEqual(window.value("dialog"), .null)
        XCTAssertEqual(portal.opened.count, 2)
    }
    #endif

    func testTheTimeOfAStoryReadsAsOnTheMac() throws {
        let labels = try sample().labels, noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(43_200)
        func time(_ minutes: Double, isExpired: Bool = false) -> String { labels.story(Int32(noon.timeIntervalSince1970 - minutes * 60), isExpired: isExpired, now: noon) }
        XCTAssertEqual([time(0), time(1), time(45), time(60), time(300)], ["just now", "1 minute ago", "45 minutes ago", "1 hour ago", "5 hours ago"])
        XCTAssertTrue(time(1000).hasPrefix("yesterday at "))
        XCTAssertTrue(time(300, isExpired: true).contains(String(Calendar.current.component(.year, from: noon))))
    }

    func testTheClockStopsAndGoesOn() {
        var clock = ClientStoryClock(7)
        XCTAssertEqual(clock.position(at: 100), 0)
        clock.play(at: 100)
        XCTAssertEqual(clock.position(at: 102), 2)
        clock.pause(at: 103)
        XCTAssertEqual(clock.position(at: 200), 3)
        clock.play(at: 200)
        clock.play(at: 201)
        XCTAssertEqual(clock.position(at: 202), 5)
        XCTAssertEqual(clock.position(at: 300), 7)
        clock.restart(at: 300)
        XCTAssertEqual(clock.position(at: 301), 1)
    }

    func testALongCaptionIsCutBeforeShowMore() throws {
        let letter = 7.0
        let measure: ClientStoryCaption.Measure = { runs, width in
            let length = runs.map(\.text).joined().utf8.count, row = width.isFinite ? Int(Double(width) / letter) : length, starts = Array(stride(from: 0, to: length, by: row))
            return ClientStoryCaption.Shape(starts: starts, widths: starts.map { Double(min(row, length - $0)) * letter }, height: Double(starts.count) * 16)
        }
        let text = "The first light over the old bridge. " + String(repeating: "We walked along the lake. ", count: 12) + "telegram.org", place = (text as NSString).range(of: "telegram.org")
        let caption = ClientStoryCaption(text, [MessageTextEntity(range: place.location ..< place.location + place.length, type: .Url)])
        func shown(_ record: LoomRecord) -> String { (record["text"]?.asList ?? []).compactMap { $0.fields?["text"]?.asString }.joined() }
        let closed = caption.record(300, isRevealed: false, isAnimated: false, more: "Show More", measure: measure), open = caption.record(300, isRevealed: true, isAnimated: false, more: "Show More", measure: measure)
        XCTAssertEqual([closed["overflows"], open["overflows"]], [true, true])
        XCTAssertTrue(shown(closed).hasSuffix("…"))
        XCTAssertEqual(shown(closed).filter { $0 == "\n" }.count, 1)
        XCTAssertNotEqual(closed["more"], .null)
        XCTAssertEqual(open["more"], .null)
        XCTAssertEqual(shown(open).replacingOccurrences(of: "\n", with: ""), text)
        XCTAssertGreaterThan(try XCTUnwrap(open["textH"]?.asDouble), try XCTUnwrap(closed["textH"]?.asDouble))
        let link = try XCTUnwrap(open["text"]?.asList?.last?.fields)
        XCTAssertEqual([link["link"], link["color"], link["underline"]], ["https://telegram.org", "white", true])
        XCTAssertEqual(ClientStoryCaption("Short", []).record(300, isRevealed: false, isAnimated: false, more: "Show More", measure: measure)["overflows"], false)
    }
}

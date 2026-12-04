import CoreGraphics
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class InstantPageFlowTests: XCTestCase {
    private enum LegacyBehavior {
        static let initialLoad = "First ready document load applies stored details state, reports progress 1 when complete, and scrolls to pending anchor, message anchor or saved read position once without re-scrolling on later updates."
        static let actualizedWebpage = "When an incomplete article actualizes to complete, progress reaches 1 and any pending anchor queued while incomplete scrolls into view animated."
        static let samePageAnchorUrl = "Opening a URL whose base matches the article pageUrl with a percent-encoded #anchor scrolls to that anchor in place without starting a network webpage load."
        static let externalAndLinkedUrl = "Opening any other URL or same-page URL without an anchor sets progress to 0.07, invokes InstantPageHooks.openUrl with URL and webpageId, and forwards progress updates."
        static let anchorEmptyToTop = "scrollToAnchor with an empty anchor clears any pending anchor and scrolls to the top."
        static let anchorNestedDetails = "scrollToAnchor expands every enclosing collapsed details section (both in screen state and session), reveals nested blocks, and scrolls with -5 for reference anchors or info.offset otherwise."
        static let anchorPending = "scrollToAnchor queues an unknown anchor while the page is incomplete and ignores an unknown anchor once complete."
        static let detailsToggle = "Tapping a details header toggles its expanded state, shows or hides nested blocks including multi-level nesting, persists via setDetailsExpanded, and preserves user toggles across stored-state updates."
        static let webEmbedHeight = "Web embed resize_frame updates accept only heights strictly larger than the previous height and invoke setWebEmbedHeight; equal or smaller heights are ignored."
        static let mediaGallery = "Interactive image/video media events open the gallery at mediaIndex; slideshow events pass both mediaIndex and slideIndex."
        static let mediaMap = "Map media events open Google Maps with the map latitude and longitude via openExternalUrl."
        static let mediaWebEmbedCover = "Embedded video cover clicks open their external URL via openExternalUrl and ignore empty URLs."
        static let audioToggle = "The audio row's play and pause icon toggles inline playback of that audio."
        static let audioScrubber = "The audio scrubber follows the playing audio only and seeks that audio live while dragged."
        static let slideshowGallery = "Clicking a slideshow opens the gallery at the displayed slide."
        static let slideshowPaging = "A swipe or a page dot changes the slide, wrapping forward and stopping at the first slide backward, and the 4 s timer advances every slideshow with several slides."
        static let tableCellLinks = "Links tapped inside table cells route through openUrl, scrolling in place for same-page anchors and fetching via openUrl for external/linked pages."
        static let relatedArticles = "Related article rows display title, description and cover, and tapping opens their URL and webpageId."
        static let keyboardScroll = "scrollPage up scrolls by -50 pt animated, down scrolls by +50 pt animated, and unknown directions do nothing."
        static let openInfo = "openInfo opens the peer via openPeer (which opens chat or profile and closes open modals)."
        static let lifecycle = "willAppear reports active chrome state, willDisappear reports inactive chrome state, and stopSources cancels document and viewport subscriptions."
        static let blocksAndStyles = "Text, preformatted code (with/without language header), dividers, ordered/unordered lists, block quotes, pull quotes, post embeds, collages, tables, anchors, serif/sans font design and RTL alignment render accurately."
        static let codeHighlightRefresh = "Code syntax highlight updates emit refreshed spans and highlightVersion without clobbering user-toggled details."
        static let pureHelpers = "parseLink decodes #fragments, mergeDetails preserves existing user overrides, and withDetailsExpanded marks every listed index expanded."
    }

    func testInitialLoadAppliesStoredDetailsReportsCompleteAndRestoresSavedScrollOnce() throws {
        let harness = try Harness(docOverrides: [
            "isComplete": .bool(true),
            "storedDetails": .record(["0": .bool(true)]),
            "savedScrollBlockId": .string("block_body"),
            "savedScrollOffset": .double(24)
        ])
        XCTAssertEqual(harness.calls, [
            .init("reportProgress", [.int(1)]),
            .init("scrollToBlock", [.string("block_body"), .double(24), .bool(false)])
        ], LegacyBehavior.initialLoad)
        XCTAssertNotNil(harness.element("block_nested"))

        harness.calls.removeAll()
        harness.pushDoc(["highlightVersion": .int(1)])
        XCTAssertEqual(harness.calls, [], LegacyBehavior.initialLoad)
    }

    func testInitialAnchorFromMessageTakesPrecedenceOverSavedScroll() throws {
        let harness = try Harness(docOverrides: [
            "isComplete": .bool(true),
            "initialAnchor": .string("sec1"),
            "savedScrollBlockId": .string("block_body"),
            "savedScrollOffset": .double(100)
        ])
        XCTAssertEqual(harness.calls, [
            .init("reportProgress", [.int(1)]),
            .init("scrollToBlock", [.string("block_heading"), .double(-10), .bool(false)])
        ], LegacyBehavior.initialLoad)
    }

    func testPendingAnchorQueuedWhileIncompleteScrollsWhenActualizedComplete() throws {
        let harness = try Harness(
            initialState: ["pendingAnchor": .string("late")],
            docOverrides: ["isComplete": .bool(false)]
        )
        XCTAssertEqual(harness.calls, [], LegacyBehavior.anchorPending)
        XCTAssertEqual(harness.runtime.value(of: "pendingAnchor"), .string("late"))

        harness.handle("scrollToAnchor", [.string("laterStill"), .bool(true)])
        XCTAssertEqual(harness.runtime.value(of: "pendingAnchor"), .string("laterStill"), LegacyBehavior.anchorPending)

        harness.pushDoc([
            "isComplete": .bool(true),
            "anchors": .record([
                "laterStill": .record([
                    "blockId": .string("block_body"),
                    "details": .list([]),
                    "offset": .double(-10),
                    "reference": .bool(false)
                ])
            ])
        ])
        XCTAssertEqual(harness.calls, [
            .init("reportProgress", [.int(1)]),
            .init("scrollToBlock", [.string("block_body"), .double(-10), .bool(true)])
        ], LegacyBehavior.actualizedWebpage)
        XCTAssertEqual(harness.runtime.value(of: "pendingAnchor"), .string(""))

        harness.calls.removeAll()
        harness.handle("scrollToAnchor", [.string("missingOnComplete"), .bool(true)])
        XCTAssertEqual(harness.calls, [])
        XCTAssertEqual(harness.runtime.value(of: "pendingAnchor"), .string(""), LegacyBehavior.anchorPending)
    }

    func testAnchorScrollExpandsNestedDetailsAndEmptyAnchorScrollsToTop() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()
        XCTAssertNil(harness.element("block_deep"))

        harness.handle("scrollToAnchor", [.string("deepRef"), .bool(true)])
        XCTAssertEqual(harness.calls, [
            .init("expandDetails", [.list([.int(0), .int(1)])]),
            .init("scrollToBlock", [.string("block_deep"), .int(-5), .bool(true)])
        ], LegacyBehavior.anchorNestedDetails)
        XCTAssertNotNil(harness.element("block_deep"), LegacyBehavior.anchorNestedDetails)

        harness.calls.removeAll()
        harness.handle("scrollToAnchor", [.string(""), .bool(false)])
        XCTAssertEqual(harness.calls, [
            .init("scrollToBlock", [.string(""), .int(0), .bool(false)])
        ], LegacyBehavior.anchorEmptyToTop)
    }

    func testSamePageLinkScrollsToAnchorAndExternalLinkFetchesWithProgress() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()

        harness.handle("link", [.string("link_same")])
        XCTAssertEqual(harness.calls, [
            .init("scrollToBlock", [.string("block_heading"), .double(-10), .bool(true)])
        ], LegacyBehavior.samePageAnchorUrl)

        harness.calls.removeAll()
        harness.handle("link", [.string("link_ext")])
        harness.runReplies()
        XCTAssertEqual(harness.calls, [
            .init("reportProgress", [.double(0.07)]),
            .init("openUrl", [.string("https://example.com/other"), .string("0:55"), .string("urlProgress")]),
            .init("reportProgress", [.double(0.6)]),
            .init("reportProgress", [.double(1)])
        ], LegacyBehavior.externalAndLinkedUrl)

        harness.calls.removeAll()
        harness.handle("link", [.string("https://example.com/article")])
        XCTAssertEqual(harness.calls.prefix(2), [
            .init("reportProgress", [.double(0.07)]),
            .init("openUrl", [.string("https://example.com/article"), .string(""), .string("urlProgress")])
        ], LegacyBehavior.externalAndLinkedUrl)
    }

    func testTableCellLinksScrollInPlaceForSamePageAnchorsAndOpenUrlForExternalPages() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])

        func firstText(in element: Element) -> Element? {
            if element.kind == .text { return element }
            return element.children.lazy.compactMap { firstText(in: $0) }.first
        }
        let sameCell = try XCTUnwrap(harness.element("block_table_cell_0"))
        let externalCell = try XCTUnwrap(harness.element("block_table_cell_1"))
        let sameText = try XCTUnwrap(firstText(in: sameCell))
        let externalText = try XCTUnwrap(firstText(in: externalCell))
        XCTAssertEqual(LoomSpans.plainText(sameText.style.spans), "Cell")
        XCTAssertEqual(LoomSpans.plainText(externalText.style.spans), "Other")

        harness.calls.removeAll()
        harness.runtime.perform(action: try XCTUnwrap(sameText.style.onLink), on: sameText, arguments: [.string("link_same")])
        harness.runReplies()
        XCTAssertEqual(harness.calls, [
            .init("scrollToBlock", [.string("block_heading"), .double(-10), .bool(true)])
        ], LegacyBehavior.tableCellLinks)

        harness.calls.removeAll()
        harness.runtime.perform(action: try XCTUnwrap(externalText.style.onLink), on: externalText, arguments: [.string("link_ext")])
        harness.runReplies()
        XCTAssertEqual(harness.calls, [
            .init("reportProgress", [.double(0.07)]),
            .init("openUrl", [.string("https://example.com/other"), .string("0:55"), .string("urlProgress")]),
            .init("reportProgress", [.double(0.6)]),
            .init("reportProgress", [.double(1)])
        ], LegacyBehavior.tableCellLinks)
    }

    func testDetailsToggleShowsAndHidesNestedBlocksAndSurvivesStoredStateUpdates() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()

        XCTAssertNil(harness.element("block_nested"))
        XCTAssertNil(harness.element("block_deep"))

        try harness.tap("details_toggle_0")
        XCTAssertEqual(harness.calls, [
            .init("setDetailsExpanded", [.int(0), .bool(true)])
        ], LegacyBehavior.detailsToggle)
        XCTAssertNotNil(harness.element("block_nested"))
        XCTAssertNotNil(harness.element("details_toggle_1"))
        XCTAssertNil(harness.element("block_deep"))

        try harness.tap("details_toggle_1")
        XCTAssertNotNil(harness.element("block_deep"), LegacyBehavior.detailsToggle)

        harness.calls.removeAll()
        try harness.tap("details_toggle_0")
        XCTAssertEqual(harness.calls, [
            .init("setDetailsExpanded", [.int(0), .bool(false)])
        ], LegacyBehavior.detailsToggle)
        XCTAssertNil(harness.element("block_nested"))
        XCTAssertNil(harness.element("block_deep"))

        harness.pushDoc(["storedDetails": .record(["0": .bool(true)])])
        XCTAssertNil(harness.element("block_nested"), LegacyBehavior.detailsToggle)
    }

    func testWebEmbedHeightOnlyGrowsAndIgnoresShrinkingOrEqualHeights() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()

        harness.handle("mediaEvent", [.string("embed_0"), .record(["kind": .string("embedHeight"), "embedIndex": .int(0), "height": .double(240)])])
        harness.handle("mediaEvent", [.string("embed_0"), .record(["kind": .string("embedHeight"), "embedIndex": .int(0), "height": .double(240)])])
        harness.handle("mediaEvent", [.string("embed_0"), .record(["kind": .string("embedHeight"), "embedIndex": .int(0), "height": .double(180)])])
        harness.handle("mediaEvent", [.string("embed_0"), .record(["kind": .string("embedHeight"), "embedIndex": .int(0), "height": .double(320)])])

        XCTAssertEqual(harness.calls, [
            .init("setWebEmbedHeight", [.int(0), .double(240)]),
            .init("setWebEmbedHeight", [.int(0), .double(320)])
        ], LegacyBehavior.webEmbedHeight)
    }

    func testMediaEventsDispatchGallerySlideshowMapAndExternalUrl() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()

        harness.handle("mediaEvent", [.string("image_0"), .record(["kind": .string("gallery"), "mediaIndex": .int(2), "slideIndex": .int(0)])])
        harness.handle("mediaEvent", [.string("map_2"), .record(["kind": .string("map"), "lat": .double(37.77), "lon": .double(-122.42)])])
        harness.handle("mediaEvent", [.string("embed_cover"), .record(["kind": .string("externalUrl"), "url": .string("https://youtube.com/watch?v=123")])])
        harness.handle("mediaEvent", [.string("embed_empty"), .record(["kind": .string("externalUrl"), "url": .string("")])])

        XCTAssertEqual(harness.calls, [
            .init("openMedia", [.int(2), .int(0)]),
            .init("openExternalUrl", [.string("https://maps.google.com/maps?q=37.77,-122.42")]),
            .init("openExternalUrl", [.string("https://youtube.com/watch?v=123")])
        ], "\(LegacyBehavior.mediaGallery) / \(LegacyBehavior.mediaMap) / \(LegacyBehavior.mediaWebEmbedCover)")
    }

    func testAudioRowTogglesPlaybackAndScrubsOnlyTheCurrentAudio() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()

        try harness.tap("audio_toggle_audio_3")
        XCTAssertEqual(harness.calls, [.init("toggleAudio", [.string("0:77")])], LegacyBehavior.audioToggle)

        XCTAssertNil(try XCTUnwrap(harness.element("audio_progress_audio_3")).style.onChange, LegacyBehavior.audioScrubber)
        harness.calls.removeAll()

        harness.pushAudio(.record([
            "id": .string("0:77"), "playing": .bool(true), "progress": .double(0.25),
            "clock": .null, "fetching": .double(0.5)
        ]))
        XCTAssertEqual(try XCTUnwrap(harness.element("audio_progress_audio_3")).style.value, 0.25, accuracy: 0.0001, LegacyBehavior.audioScrubber)

        try harness.change("audio_progress_audio_3", .double(0.6))
        XCTAssertEqual(harness.calls, [.init("seekAudio", [.string("0:77"), .double(0.6)])], LegacyBehavior.audioScrubber)

        harness.pushAudio(.record([
            "id": .string("0:99"), "playing": .bool(true), "progress": .double(0.75),
            "clock": .null, "fetching": .double(0)
        ]))
        XCTAssertNil(try XCTUnwrap(harness.element("audio_progress_audio_3")).style.onChange, LegacyBehavior.audioScrubber)
    }

    func testSlideshowOpensGalleryAtDisplayedSlideAndSwipesAndDotsChangeSlide() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()
        XCTAssertNotNil(harness.element("block_slideshow_slide_0"))

        try harness.tap("block_slideshow_open")
        XCTAssertEqual(harness.calls, [.init("openMedia", [.int(3), .int(0)])], LegacyBehavior.slideshowGallery)

        try harness.swipe("block_slideshow_slides", direction: 1)
        XCTAssertNil(harness.element("block_slideshow_slide_0"), LegacyBehavior.slideshowPaging)
        XCTAssertNotNil(harness.element("block_slideshow_slide_1"), LegacyBehavior.slideshowPaging)
        harness.calls.removeAll()
        try harness.tap("block_slideshow_open")
        XCTAssertEqual(harness.calls, [.init("openMedia", [.int(3), .int(1)])], LegacyBehavior.slideshowGallery)

        harness.handle("page", [.string("block_slideshow"), .int(2)])
        XCTAssertNotNil(harness.element("block_slideshow_slide_2"), LegacyBehavior.slideshowPaging)

        try harness.swipe("block_slideshow_slides", direction: 1)
        XCTAssertNotNil(harness.element("block_slideshow_slide_0"), LegacyBehavior.slideshowPaging)
        try harness.swipe("block_slideshow_slides", direction: -1)
        XCTAssertNotNil(harness.element("block_slideshow_slide_0"), LegacyBehavior.slideshowPaging)
    }

    func testSlideshowTimerAdvancesEverySlideshow() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        XCTAssertNotNil(harness.element("block_slideshow_slide_0"))
        XCTAssertEqual(harness.slideTickArgs?.first, .int(4000))
        XCTAssertEqual(harness.slideTickArgs?.last, .bool(true))
        harness.tickSlides(1)
        XCTAssertNotNil(harness.element("block_slideshow_slide_1"), LegacyBehavior.slideshowPaging)
        harness.tickSlides(2)
        XCTAssertNotNil(harness.element("block_slideshow_slide_2"), LegacyBehavior.slideshowPaging)
        harness.tickSlides(3)
        XCTAssertNotNil(harness.element("block_slideshow_slide_0"), LegacyBehavior.slideshowPaging)
    }

    func testMediaRingFollowsStatusAndFetchTapSendsTileKey() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true), "ringBackground": .string("#00000099")])
        XCTAssertNil(harness.element("media_image_0_ring"))
        XCTAssertNil(harness.element("media_image_0_fetch"))
        harness.pushMediaStatus(.record(["image_0": .record(["ring": .string("fetching"), "progress": .double(0.4)])]))
        XCTAssertNotNil(harness.element("media_image_0_ring"))
        harness.calls.removeAll()
        try harness.tap("media_image_0_fetch")
        XCTAssertEqual(harness.calls, [.init("toggleMediaFetch", [.string("image_0")])])
        harness.pushMediaStatus(.record(["image_0": .record(["ring": .string("play"), "progress": .double(0)])]))
        XCTAssertNotNil(harness.element("media_image_0_ring"))
        XCTAssertNil(harness.element("media_image_0_fetch"))
    }

    func testVideoTileRingPlayGlyphAndInlineGifFollowStatus() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true), "ringBackground": .string("#00000099")])
        XCTAssertNotNil(harness.element("media_collage_1"))
        XCTAssertNotNil(harness.element("media_collage_1_open"))
        XCTAssertNil(harness.element("media_collage_1_ring"))
        XCTAssertNil(harness.element("media_collage_1_gif"))
        harness.pushMediaStatus(.record(["collage_1": .record(["ring": .string("remote"), "progress": .double(0), "live": .bool(false)])]))
        XCTAssertNotNil(harness.element("media_collage_1_ring"))
        harness.calls.removeAll()
        try harness.tap("media_collage_1_fetch")
        XCTAssertEqual(harness.calls, [.init("toggleMediaFetch", [.string("collage_1")])])
        harness.pushMediaStatus(.record(["collage_1": .record(["ring": .string("play"), "progress": .double(0), "live": .bool(false)])]))
        XCTAssertNotNil(harness.element("media_collage_1_ring"))
        XCTAssertNil(harness.element("media_collage_1_fetch"))
        XCTAssertNil(harness.element("media_collage_1_gif"))
        harness.pushMediaStatus(.record(["collage_1": .record(["ring": .string(""), "progress": .double(0), "live": .bool(true)])]))
        XCTAssertNil(harness.element("media_collage_1_ring"))
        XCTAssertNotNil(harness.element("media_collage_1_gif"))
        harness.pushMediaStatus(.record([:]))
        XCTAssertNil(harness.element("media_collage_1_gif"))
    }

    func testRelatedArticleTapKeyboardScrollOpenInfoAndLifecycle() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        harness.calls.removeAll()

        try harness.tap("article_0")
        harness.handle("scrollPage", [.string("up")])
        harness.handle("scrollPage", [.string("down")])
        harness.handle("scrollPage", [.string("sideways")])
        harness.handle("openInfo", [.string("4242"), .bool(true), .string("4242:0:99")])
        harness.handle("willAppear")
        harness.handle("willDisappear")

        XCTAssertEqual(harness.calls, [
            .init("reportProgress", [.double(0.07)]),
            .init("openUrl", [.string("https://example.com/related"), .string("0:88"), .string("urlProgress")]),
            .init("scrollBy", [.int(-50), .bool(true)]),
            .init("scrollBy", [.int(50), .bool(true)]),
            .init("openPeer", [.string("4242"), .bool(true), .string("4242:0:99")]),
            .init("syncChrome", [.bool(true)]),
            .init("syncChrome", [.bool(false)])
        ], "\(LegacyBehavior.relatedArticles) / \(LegacyBehavior.keyboardScroll) / \(LegacyBehavior.openInfo) / \(LegacyBehavior.lifecycle)")

        harness.runtime.stopSources()
        XCTAssertEqual(harness.cancellations, ["document", "syncViewport", "audio"], LegacyBehavior.lifecycle)
    }

    func testBlocksRenderAllKindsCodeHighlightsRefreshAndViewportSyncsWithoutRestartingDocument() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        XCTAssertNotNil(harness.element("articleScroll"))
        XCTAssertNotNil(harness.element("block_heading"))
        XCTAssertNotNil(harness.element("block_body"))
        XCTAssertNotNil(harness.element("block_code"))
        XCTAssertEqual(harness.element("block_code_lang")?.style.text, "swift", LegacyBehavior.blocksAndStyles)
        XCTAssertNotNil(harness.element("block_divider"))
        XCTAssertNotNil(harness.element("block_list"))
        XCTAssertNotNil(harness.element("block_quote"))
        XCTAssertNotNil(harness.element("block_pull"))
        XCTAssertNotNil(harness.element("block_post_header"))
        XCTAssertNotNil(harness.element("block_post_body"))
        XCTAssertNotNil(harness.element("block_collage"))
        XCTAssertNotNil(harness.element("block_table"))
        XCTAssertNotNil(harness.element("media_image_0"))
        XCTAssertNotNil(harness.element("block_audio"))
        XCTAssertNotNil(harness.element("block_slideshow_slide_0"))
        XCTAssertNotNil(harness.element("block_table_scroll"))
        XCTAssertNotNil(harness.element("block_table_cell_0"))

        XCTAssertEqual(harness.documentSubscriptions, 1)
        harness.runtime.set("width", .int(540))
        _ = harness.runtime.flush()
        XCTAssertEqual(harness.documentSubscriptions, 1, LegacyBehavior.blocksAndStyles)
        XCTAssertEqual(harness.viewportWidths.last, 540)

        try harness.tap("details_toggle_0")
        XCTAssertNotNil(harness.element("block_nested"))
        harness.pushDoc([
            "serif": .bool(true),
            "highlightVersion": .int(2)
        ])
        XCTAssertNotNil(harness.element("block_nested"), LegacyBehavior.codeHighlightRefresh)
    }

    func testPureHelpersParseLinksMergeDetailsAndExpandIndices() throws {
        let harness = try Harness(docOverrides: ["isComplete": .bool(true)])
        let parsed = harness.callPure("instantPage.parseLink", [.string("https://example.com/a#hello%20world")])
        XCTAssertEqual(parsed, .record(["base": .string("https://example.com/a"), "anchor": .string("hello world")]), LegacyBehavior.pureHelpers)

        let noAnchor = harness.callPure("instantPage.parseLink", [.string("https://example.com/a")])
        XCTAssertEqual(noAnchor, .record(["base": .string("https://example.com/a"), "anchor": .string("")]), LegacyBehavior.pureHelpers)

        let merged = harness.callPure("instantPage.mergeDetails", [
            .record(["0": .bool(false)]),
            .record(["0": .bool(true), "1": .bool(true)])
        ])
        XCTAssertEqual(merged, .record(["0": .bool(false), "1": .bool(true)]), LegacyBehavior.pureHelpers)

        let expanded = harness.callPure("instantPage.withDetailsExpanded", [
            .record(["0": .bool(false)]),
            .list([.int(0), .int(2)])
        ])
        XCTAssertEqual(expanded, .record(["0": .bool(true), "2": .bool(true)]), LegacyBehavior.pureHelpers)
    }

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Harness {
        private(set) var runtime: LoomRuntime!
        private let libraries: LoomLibraries
        var calls: [Call] = []
        var cancellations: [String] = []
        var documentSubscriptions = 0
        var viewportWidths: [Int] = []
        private var docRecord: [String: Value]
        private var updateDoc: ((Value) -> Void)?
        private var updateAudio: ((Value) -> Void)?
        private var updateMediaStatus: ((Value) -> Void)?
        private var updateSlideTicks: ((Value) -> Void)?
        private(set) var slideTickArgs: [Value]?

        init(initialState: [String: Value] = [:], docOverrides: [String: Value] = [:]) throws {
            let libraries = LoomTelegramLibraries.registry()
            self.libraries = libraries
            self.docRecord = Harness.defaultDoc()
            self.docRecord.merge(docOverrides) { _, next in next }

            libraries.implementSource("instantPage.document") { [weak self] _, _, update in
                guard let self else { return {} }
                self.documentSubscriptions += 1
                self.updateDoc = update
                update(.record(self.docRecord))
                return { [weak self] in self?.cancellations.append("document") }
            }
            libraries.implementSource("instantPage.syncViewport") { [weak self] args, _, update in
                let w = args.first?.asInt ?? 720
                self?.viewportWidths.append(w)
                update(.int(w))
                return { [weak self] in self?.cancellations.append("syncViewport") }
            }
            libraries.implementSource("instantPage.audio") { [weak self] _, _, update in
                self?.updateAudio = update
                return { [weak self] in self?.cancellations.append("audio") }
            }
            libraries.implementSource("instantPage.mediaStatus") { [weak self] _, _, update in
                self?.updateMediaStatus = update
                update(.record([:]))
                return {}
            }
            libraries.implementSource("time.tick") { [weak self] args, _, update in
                self?.slideTickArgs = args
                self?.updateSlideTicks = update
                update(.int(0))
                return {}
            }
            libraries.implement("instantPage.containsRTL") { _ in .bool(false) }
            libraries.implement("instantPage.parseLink") { args in
                let url = args.first?.asString ?? ""
                if let range = url.range(of: "#") {
                    let base = String(url[..<range.lowerBound])
                    let raw = String(url[range.upperBound...])
                    return .record(["base": .string(base), "anchor": .string(raw.removingPercentEncoding ?? raw)])
                }
                return .record(["base": .string(url), "anchor": .string("")])
            }
            libraries.implement("instantPage.mergeDetails") { args in
                var current = (args.first?.asRecord) ?? [:]
                if let stored = args.count > 1 ? args[1].asRecord : nil {
                    for (k, v) in stored where current[k] == nil {
                        current[k] = v
                    }
                }
                return .record(current)
            }
            libraries.implement("instantPage.withDetailsExpanded") { args in
                var current = (args.first?.asRecord) ?? [:]
                if args.count > 1, case let .list(list) = args[1] {
                    for v in list {
                        if let i = v.asInt {
                            current["\(i)"] = .bool(true)
                        }
                    }
                }
                return .record(current)
            }
            libraries.implementAction("instantPage.openUrl") { [weak self] args, call in
                self?.calls.append(.init("openUrl", args))
                if args.count > 2, let event = args[2].asString, !event.isEmpty {
                    call.send(event, [.double(0.6)])
                    call.send(event, [.double(1)])
                }
            }
            for (cap, name) in [
                ("instantPage.openExternalUrl", "openExternalUrl"),
                ("instantPage.openPeer", "openPeer"),
                ("instantPage.openMedia", "openMedia"),
                ("instantPage.toggleAudio", "toggleAudio"),
                ("instantPage.toggleMediaFetch", "toggleMediaFetch"),
                ("instantPage.seekAudio", "seekAudio"),
                ("instantPage.setDetailsExpanded", "setDetailsExpanded"),
                ("instantPage.expandDetails", "expandDetails"),
                ("instantPage.setWebEmbedHeight", "setWebEmbedHeight"),
                ("instantPage.scrollToBlock", "scrollToBlock"),
                ("instantPage.scrollBy", "scrollBy"),
                ("instantPage.reportProgress", "reportProgress"),
                ("instantPage.syncChrome", "syncChrome")
            ] {
                libraries.implementAction(cap) { [weak self] args, _ in
                    self?.calls.append(.init(name, args))
                }
            }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("InstantPageUI/Sources/InstantPageUI/Loom/instantPage.article.loom"), encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            self.runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            for (k, v) in initialState {
                runtime.set(k, v)
            }
            runtime.activateSources()
            realizeAll()
        }

        static func drawnTile(key: String, size: Double, height: Double, kind: String = "photo", gif: String = "") -> Value {
            .record([
                "key": .string(key), "native": .bool(false), "image": .string("media:\(key)"), "kind": .string(kind),
                "w": .double(size), "h": .double(height), "radius": .double(0), "pin": .string(""), "gif": .string(gif),
                "pinW": .double(0), "pinH": .double(0), "tappable": .bool(true),
                "event": .record(["kind": .string("gallery"), "mediaIndex": .int(0), "slideIndex": .int(0)])
            ])
        }

        func realizeAll() {
            _ = runtime.flush()
            var realized = -1
            while runtime.lazyForEaches.count != realized {
                let lists = runtime.lazyForEaches
                realized = lists.count
                for list in lists {
                    for index in 0..<list.rowCount {
                        _ = runtime.realize(list, row: index)
                    }
                }
                _ = runtime.flush()
            }
        }

        func callPure(_ name: String, _ args: [Value]) -> Value {
            libraries.callPure(name, args)
        }

        func tickSlides(_ count: Int) {
            updateSlideTicks?(.int(count))
            realizeAll()
        }

        func pushMediaStatus(_ value: Value) {
            updateMediaStatus?(value)
            realizeAll()
        }

        func pushAudio(_ value: Value) {
            updateAudio?(value)
            realizeAll()
        }

        func change(_ id: String, _ value: Value) throws {
            let target = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(target.style.onChange), on: target, arguments: [value])
            realizeAll()
        }

        func swipe(_ id: String, direction: Int) throws {
            let target = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(target.style.onSwipe), on: target, arguments: [.int(direction)])
            realizeAll()
        }

        func pushDoc(_ overrides: [String: Value]) {
            docRecord.merge(overrides) { _, next in next }
            updateDoc?(.record(docRecord))
            realizeAll()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                for child in element.children {
                    if let found = find(child) { return found }
                }
                return nil
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let target = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
            realizeAll()
        }

        func handle(_ event: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, args), event)
            realizeAll()
        }

        func runReplies() {
            let drained = XCTestExpectation(description: "Loom action replies")
            DispatchQueue.main.async { drained.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [drained], timeout: 1), .completed)
            realizeAll()
        }

        private static func defaultDoc() -> [String: Value] {
            let emptyDetails: Value = .list([])
            let d0: Value = .list([.record(["index": .int(0), "initial": .bool(false)])])
            let d01: Value = .list([
                .record(["index": .int(0), "initial": .bool(false)]),
                .record(["index": .int(1), "initial": .bool(false)])
            ])
            return [
                "ready": .bool(true),
                "pageUrl": .string("https://example.com/article"),
                "title": .string("Test Article"),
                "websiteName": .string("Example"),
                "isComplete": .bool(true),
                "rtl": .bool(false),
                "serif": .bool(false),
                "backgroundColor": .string("#ffffff"),
                "textColor": .string("#000000"),
                "secondaryColor": .string("#79828b"),
                "linkColor": .string("#007ee5"),
                "codeBg": .string("#f5f8fc"),
                "codeHeaderBg": .string("#007ee533"),
                "separatorColor": .string("#79828b"),
                "controlColor": .string("#c7c7cd"),
                "grayBg": .string("#f3f4f5"),
                "detailsArrowColor": .string("#79828b"),
                "links": .record([
                    "link_same": .record(["url": .string("https://example.com/article#sec%201"), "webpageId": .string("")]),
                    "link_ext": .record(["url": .string("https://example.com/other"), "webpageId": .string("0:55")])
                ]),
                "anchors": .record([
                    "sec1": .record(["blockId": .string("block_heading"), "details": .list([]), "offset": .double(-10), "reference": .bool(false)]),
                    "sec 1": .record(["blockId": .string("block_heading"), "details": .list([]), "offset": .double(-10), "reference": .bool(false)]),
                    "deepRef": .record(["blockId": .string("block_deep"), "details": .list([.int(0), .int(1)]), "offset": .double(-10), "reference": .bool(true)])
                ]),
                "storedDetails": .record([:]),
                "initialAnchor": .string(""),
                "savedScrollBlockId": .string(""),
                "savedScrollOffset": .double(0),
                "highlightVersion": .int(0),
                "slideshows": .list([.record(["key": .string("block_slideshow"), "count": .int(3)])]),
                "blocks": .list([
                    .record([
                        "id": .string("block_heading"), "kind": .string("text"),
                        "spans": .list([.record(["text": .string("Heading")])]),
                        "plainText": .string("Heading"), "fontSize": .double(24), "lineHeight": .double(1.2),
                        "color": .string("#000000"), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(25), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_body"), "kind": .string("text"),
                        "spans": .list([.record(["text": .string("Body text"), "link": .string("link_same")])]),
                        "plainText": .string("Body text"), "fontSize": .double(17), "lineHeight": .double(1.35),
                        "color": .string("#000000"), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(25), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_code"), "kind": .string("preformatted"),
                        "hasHeader": .bool(true), "language": .string("swift"),
                        "spans": .list([.record(["text": .string("let x = 1"), "mono": .bool(true)])]),
                        "fontSize": .double(17), "leadingInset": .double(0), "trailingInset": .double(0),
                        "topSpacing": .double(19), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_divider"), "kind": .string("divider"),
                        "lineWidth": .double(360), "topSpacing": .double(25), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_list"), "kind": .string("listItem"),
                        "ordered": .bool(true), "marker": .string("1."), "markerWidth": .double(16),
                        "markerSpacing": .double(12), "bulletOffsetY": .double(8),
                        "spans": .list([.record(["text": .string("Item one")])]),
                        "fontSize": .double(17), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_quote"), "kind": .string("blockQuote"),
                        "spans": .list([.record(["text": .string("Quoted"), "italic": .bool(true)])]),
                        "fontSize": .double(17), "hasCaption": .bool(true),
                        "captionSpans": .list([.record(["text": .string("Source")])]),
                        "captionFontSize": .double(15), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(27), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_pull"), "kind": .string("pullQuote"),
                        "spans": .list([.record(["text": .string("Pull quote"), "italic": .bool(true)])]),
                        "fontSize": .double(17), "hasCaption": .bool(false), "captionSpans": .list([]),
                        "captionFontSize": .double(15), "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(27), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_post_header"), "kind": .string("postEmbedHeader"),
                        "hasAvatar": .bool(false), "avatar": .record([:]), "author": .string("Channel"),
                        "dateText": .string("Nov 2026"), "fontSize": .double(17), "captionFontSize": .double(15),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(20), "bottomSpacing": .double(10),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_post_body"), "kind": .string("text"),
                        "spans": .list([.record(["text": .string("Embedded post body")])]),
                        "plainText": .string("Embedded post body"), "fontSize": .double(17), "lineHeight": .double(1.35),
                        "color": .string("#000000"), "align": .string("leading"),
                        "leadingInset": .double(37), "trailingInset": .double(17),
                        "topSpacing": .double(0), "bottomSpacing": .double(4),
                        "detailsPath": emptyDetails, "embedDepth": .int(1), "embedBarX": .double(17)
                    ]),
                    .record([
                        "id": .string("block_media"), "kind": .string("media"),
                        "itemKey": .string("image_0"), "mediaWidth": .double(400), "mediaHeight": .double(300),
                        "tile": Harness.drawnTile(key: "image_0", size: 400, height: 300),
                        "isCover": .bool(false), "captionInset": .double(17),
                        "hasCaption": .bool(false), "captionSpans": .list([]), "captionAlign": .string("leading"), "captionFontSize": .double(15),
                        "hasCredit": .bool(false), "creditSpans": .list([]), "creditAlign": .string("leading"), "creditFontSize": .double(13),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_audio"), "kind": .string("audio"),
                        "itemKey": .string("audio_3"), "audioId": .string("0:77"), "hasTitle": .bool(true),
                        "titleSpans": .list([.record(["text": .string("Artist"), "weight": .string("medium")])]),
                        "titlePlain": .string("Artist - Song"),
                        "textColor": .string("#000000"), "grayColor": .string("#79828b"), "borderColor": .string("#c7c7cd"),
                        "playImage": .string("media:ivaudio_0_play"), "pauseImage": .string("media:ivaudio_0_pause"),
                        "mediaWidth": .double(360), "mediaHeight": .double(48),
                        "isCover": .bool(false), "captionInset": .double(17),
                        "hasCaption": .bool(false), "captionSpans": .list([]), "captionAlign": .string("leading"), "captionFontSize": .double(15),
                        "hasCredit": .bool(false), "creditSpans": .list([]), "creditAlign": .string("leading"), "creditFontSize": .double(13),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_slideshow"), "kind": .string("slideshow"),
                        "itemKey": .string("slideshow_5"), "firstMediaIndex": .int(3), "slideCount": .int(3),
                        "slides": .list([
                            .record(["id": .string("slide_0"), "image": .string("media:slide_0")]),
                            .record(["id": .string("slide_1"), "image": .string("media:slide_1")]),
                            .record(["id": .string("slide_2"), "image": .string("media:slide_2")])
                        ]),
                        "mediaWidth": .double(360), "mediaHeight": .double(240),
                        "isCover": .bool(false), "captionInset": .double(17),
                        "hasCaption": .bool(false), "captionSpans": .list([]), "captionAlign": .string("leading"), "captionFontSize": .double(15),
                        "hasCredit": .bool(false), "creditSpans": .list([]), "creditAlign": .string("leading"), "creditFontSize": .double(13),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_collage"), "kind": .string("collage"),
                        "rows": .list([.record([
                            "id": .string("row_0"),
                            "tiles": .list([
                                Harness.drawnTile(key: "collage_0", size: 180, height: 180),
                                Harness.drawnTile(key: "collage_1", size: 180, height: 180, kind: "video", gif: "instant-page-gif:collage_1_9")
                            ])
                        ])]),
                        "captionInset": .double(17),
                        "hasCaption": .bool(false), "captionSpans": .list([]), "captionAlign": .string("leading"), "captionFontSize": .double(15),
                        "hasCredit": .bool(false), "creditSpans": .list([]), "creditAlign": .string("leading"), "creditFontSize": .double(13),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_table"), "kind": .string("table"),
                        "hasTitle": .bool(true), "titleSpans": .list([.record(["text": .string("Table")])]),
                        "captionFontSize": .double(15),
                        "cells": .list([
                            .record([
                                "i": .string("block_table_cell_0"), "x": .double(16.5), "y": .double(-0.5),
                                "w": .double(120), "h": .double(48), "tx": .double(12.5), "ty": .double(14.5), "tw": .double(96), "lh": .double(20),
                                "hasText": .bool(true),
                                "spans": .list([.record(["text": .string("Cell"), "link": .string("link_same")])]),
                                "align": .string("leading"), "filled": .bool(true), "rounded": .bool(true),
                                "tl": .double(5), "tr": .double(0), "bl": .double(5), "br": .double(0)
                            ]),
                            .record([
                                "i": .string("block_table_cell_1"), "x": .double(136.5), "y": .double(-0.5),
                                "w": .double(120), "h": .double(48), "tx": .double(12.5), "ty": .double(14.5), "tw": .double(96), "lh": .double(20),
                                "hasText": .bool(true),
                                "spans": .list([.record(["text": .string("Other"), "link": .string("link_ext")])]),
                                "align": .string("trailing"), "filled": .bool(false), "rounded": .bool(false),
                                "tl": .double(0), "tr": .double(0), "bl": .double(0), "br": .double(0)
                            ])
                        ]),
                        "contentWidth": .double(360), "tableHeight": .double(47), "rtl": .bool(false), "flat": .bool(true),
                        "fontSize": .double(15), "lineHeight": .double(1.35), "textColor": .string("#000000"),
                        "fillColor": .string("#f3f4f5"), "borderColor": .string("#e2e2e2"), "borderWidth": .double(1),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_details_0"), "kind": .string("detailsHeader"),
                        "detailsIndex": .int(0), "initialExpanded": .bool(false),
                        "spans": .list([.record(["text": .string("Outer details")])]),
                        "plainText": .string("Outer details"), "fontSize": .double(17), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_nested"), "kind": .string("text"),
                        "spans": .list([.record(["text": .string("Nested content")])]),
                        "plainText": .string("Nested content"), "fontSize": .double(17), "lineHeight": .double(1.35),
                        "color": .string("#000000"), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": d0, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_details_1"), "kind": .string("detailsHeader"),
                        "detailsIndex": .int(1), "initialExpanded": .bool(false),
                        "spans": .list([.record(["text": .string("Inner details")])]),
                        "plainText": .string("Inner details"), "fontSize": .double(17), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(0), "bottomSpacing": .double(0),
                        "detailsPath": d0, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_deep"), "kind": .string("text"),
                        "spans": .list([.record(["text": .string("Deeply nested")])]),
                        "plainText": .string("Deeply nested"), "fontSize": .double(17), "lineHeight": .double(1.35),
                        "color": .string("#000000"), "align": .string("leading"),
                        "leadingInset": .double(17), "trailingInset": .double(17),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": d01, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_rel_header"), "kind": .string("relatedHeader"),
                        "spans": .list([.record(["text": .string("Related"), "weight": .string("bold")])]),
                        "fontSize": .double(17), "align": .string("leading"),
                        "topSpacing": .double(20), "bottomSpacing": .double(0),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ]),
                    .record([
                        "id": .string("block_rel_0"), "kind": .string("relatedArticle"),
                        "articleIndex": .int(0), "title": .string("Next Story"), "titleFontSize": .double(18),
                        "author": .string("Author"), "descFontSize": .double(15),
                        "hasCover": .bool(false), "itemKey": .string(""),
                        "url": .string("https://example.com/related"), "webpageId": .string("0:88"),
                        "isLast": .bool(true),
                        "topSpacing": .double(0), "bottomSpacing": .double(25),
                        "detailsPath": emptyDetails, "embedDepth": .int(0), "embedBarX": .double(0)
                    ])
                ])
            ]
        }
    }
}

private extension Value {
    var asRecord: [String: Value]? {
        guard case let .record(dict) = self else { return nil }
        var out: [String: Value] = [:]
        for (k, v) in dict {
            out[k] = v
        }
        return out
    }
}

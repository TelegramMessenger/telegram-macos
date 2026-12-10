import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

// Legacy behaviour (S-255):
// - NewsListLoomLibrary.Page hosts each feed tab (For You, Added) as its own page with its own pill, edge fade, pull-to-refresh drop and jump skeleton; NewsFeedModel drives the rows (posts, feedback panels, interests, loading and empty rows), insets, scroll, jump slide, read tracking and pull-to-refresh
// - each tab's rows are listed in order; a row keeps its identity while it stays in the feed (S-468: keyed rows of a Loom List fed by newsList.rows)
// - the empty row (NewsEmptyRowItem: no channels, no posts, load failed) shows centred grey text with 32 pt side and top insets and, when it has an action, an accent Refresh or Retry button 12 pt under the text; the button runs NewsFeedModel.performEmptyAction (P-S-468-emptyrow: drawn in Loom, newsList.rowAction(key))
// - the loading row (NewsShimmerRowItem) is a skeleton of channel posts: per post a circle for the avatar, a line for the channel name (its measured width, clamped to the row) and three text lines (the last 60 % wide), repeated every post height down the row and clipped at its bottom; a card-coloured fill with grayBackground shapes inset 1 pt from both sides, one vertical shimmer band (250 pt, 1.5 s) swept across the whole row; a filling row reaches the bottom of the viewport, the load-more row is one post tall; VoiceOver reads it as Loading (P-S-468-shimmer: drawn in Loom from the skeleton record, `kind` "shimmer")
// - the jump slide and the fade-out of a replaced skeleton draw the same skeleton as overlays of news.list (P-S-468-shimmer: chrome.jump and chrome.fades)
// - the feedback panel (NewsPostFeedbackRowItem) replaces a post marked Not Interested: a grayBackground card (radius 18, continuous) inset 8 pt from the sides and 3 pt from the top and bottom, 132 pt tall; while asking it shows the eye-slash icon, "Post hidden" and an accent Undo button in a 20 pt header 12 pt from the card's edges, then two 36 pt choices 8 pt apart (rounded 10, text colour at 4.5 %, 8 % hovered, 12 % pressed, scale on click): Hide all posts from <channel> with the channel's 22 pt avatar, Show fewer posts like this with the dislike icon; the icon box is 24 pt at 12 pt, the text at 46 pt (P-S-468-feedback: drawn in Loom, kind "feedback")
// - Undo runs NewsFeedModel.undoFeedback (the post comes back and is voted like again); a choice runs NewsFeedModel.chooseFeedback only while the panel is asking and not fading (P-S-468-feedback: newsList.feedback(key, action))
// - choosing switches the panel to its done state: the asking content fades out (spring 0.4) while a green check circle (26 pt, white 2.2 pt check) and the centred confirmation (medium, text at 80 %, up to two lines) fade and scale in from 0.92, the check popping from 0.7 (spring 0.5, bounce 0.35); a panel first shown done shows it at once
// - a panel appears with a fade and a scale from 0.94 (spring 0.5, bounce 0.3) 0.08 s after its appear time when it is shown within 0.3 s of it; a fading panel fades out in 0.16 s easeOut, and one first shown fading is hidden at once
// - the interests row (NewsInterestsRowItem) asks for topics: a header 12 pt from the top and 14 pt from the sides (the 📰 icon centred in an 18 pt column, the title in medium 13 pt 6 pt after it, its change rolling as a counter), then the topic chips 11 pt under it, wrapped with 6 pt between them, and a 1 pt separator 14 pt from the sides at the bottom, 12 pt under the last line of chips (P-S-468-interests: drawn in Loom, kind "interests")
// - a chip is a 28 pt capsule (continuous corners) filled with accent at 10 % with its emoji (20 pt box, 6 pt before the title; a custom emoji is its image) and the title in medium 13 pt accent, 12 pt from its sides, as wide as the item measured it; a selected chip is accent with the title in accentText (legacy also sets an accent layer shadow, which AppKit never draws on a layer-backed view, so there is none); VoiceOver reads the title with the value 1 or 0
// - clicking a chip runs NewsFeedModel.toggleInterest with its id (the selection is saved after a delay) (P-S-468-interests: newsList.interest(key, id))
// - toggling animates from the moment the row changes: the accent ink grows from the click point to cover the chip (0.42 s easeOut) or shrinks back to it (0.32 s easeIn), the chip pops (1.08 or 0.94, then a spring) and its emoji pops and, when turning on, wobbles; turning on also sweeps a shine across the chip (0.8 s after 0.12 s), sends a 1.5 pt accent ripple 7 pt out (0.66 s) and, for a chip with an emoji, five small copies of the emoji flying out and fading (P-S-468-interests: springs sampled into keyframes anchored with since at the toggle moment)
// - a compact post (NewsPostRowItem, displayMode compact) is a block inset 8 pt from the sides and 3 pt from the top and bottom (radius 14, continuous): the selection plate (listSelection) when the post is open, grayHighlight at 50 % hovered and grayHighlight pressed otherwise; inside it, 14 pt from the row's sides and 12 pt from its top, an 18 pt avatar, the channel name in medium 13 pt (one line, truncated before the time) 6 pt after it, the premium badge 4 pt after the name, the time in 13 pt grey 6 pt after them, all centred on the header (max of 18 and the name height); the text in grey at the theme font size, up to three lines, 4 pt under the header; a 72 pt thumbnail at the top right, 14 pt from the side; a 1 pt separator 14 pt from the sides at the bottom unless hidden; an open post draws name and text in the list selection colours (P-S-468-postcompact: drawn in Loom, kind "post")
// - clicking a post opens it (NewsPostRowItem.open), right click shows its context menu, a horizontal swipe reveals Expand/Collapse on the leading side and Interesting / Not interested on the trailing side when the post accepts feedback (RevealOptionsController .news pills, border-coloured surface 14 pt round inset 3 pt) (P-S-468-postcompact: newsList.open/menu/swipe(key, action))
// - a post marked Not Interested fades out in 0.16 s easeOut (first shown fading: hidden at once); a post coming back from its feedback panel rises 12 pt and fades in (springs 0.45) 0.08 s after its appear time
// - a post is drawn in Loom in both display modes: the display-mode morph, the lens-in and the cascade-in are keyframes and matched geometry of its own drawing
// - the New posts pill of each tab is drawn by news.list from the pill record (news_pill, present only while a title is set and no pull-to-refresh overlay is up; it appears and leaves with a 0.2 s easeOut fade when the record says animated, at once otherwise: a hide that is not animated, such as the pull overlay appearing, is published once more with the pill still shown so it leaves with a zero duration; the overlay leaving fades it back)
// - the pill is clickable only while it is present: its tap runs newsList.openNewPosts
// - the pull-to-refresh drop (refresh source), the top edge fade (edge source), the jump slide and the skeleton fade-outs (chrome source) are drawn by news.list over the feed in one raised subtree, the skeletons below the edge, the pill and the drop, all event-less except the pill
// - Added pill click calls NewsFeedModel.pillTapped (scroll to newest or fetch and jump); For You pill click scrolls the table to the top
// - each tab's pill state and action are independent
// - the page lives as long as the news screen; its pill source is disposed with it
// - the feed is a Loom scroll, so a theme change reaches the pill, the edge and the drop through the document

final class NewsListFlowTests: XCTestCase {
    func testFeedListFillsThePageAndKeepsItsIdentityDuringPillChanges() throws {
        let flow = try Flow()
        let feed = try flow.feed()
        let pageSize = CGSize(width: 520, height: 600)
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: pageSize)
        XCTAssertEqual(feed.frame, CGRect(origin: .zero, size: pageSize))
        flow.update(unreadAbove: 0, animated: true)
        flow.update(unreadAbove: 0, refreshing: true)
        flow.update(unreadAbove: nil)
        XCTAssertTrue(try flow.feed() === feed)
        XCTAssertEqual(flow.opens, 0)
    }

    func testEachTabScrollsItsOwnFeedUnderTheHeaderWithItsOwnInsets() throws {
        let flow = try Flow()
        let feed = try flow.feed()
        let added = try XCTUnwrap(flow.element("feed1"))
        XCTAssertEqual(feed.contentInsetTop, 0)
        flow.publishChrome(Flow.chrome(top: 136, bottom: 20))
        XCTAssertEqual(feed.contentInsetTop, 136)
        XCTAssertEqual(feed.contentInsetBottom, 20)
        XCTAssertEqual(feed.styleScrollerInsets?.top, 136)
        XCTAssertEqual(feed.styleScrollerInsets?.bottom, 20)
        XCTAssertEqual(added.contentInsetTop, 0)
        XCTAssertEqual(added.contentInsetBottom, 0)
        XCTAssertFalse(added === feed)
        XCTAssertEqual(feed.kind, .scroll)
        XCTAssertEqual(added.kind, .scroll)
    }

    func testFeedRowsAreHostedRowsKeyedByTheRowsSource() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.rowSources, [])
        flow.publishRows([3, 1, 2])
        XCTAssertEqual(flow.rowSources, ["news-row:3", "news-row:1", "news-row:2"])
        flow.publishRows([5, 3, 1, 2])
        XCTAssertEqual(flow.rowSources, ["news-row:5", "news-row:3", "news-row:1", "news-row:2"])
        flow.update(unreadAbove: 0, animated: true)
        flow.publishRows([5, 1])
        XCTAssertEqual(flow.rowSources, ["news-row:5", "news-row:1"])
        XCTAssertEqual(flow.rowSubscriptions, 1)
        XCTAssertNotNil(try flow.feed())
    }

    func testEmptyRowsAreDrawnInLoomBetweenHostedRowsAndRunTheirOwnAction() throws {
        let flow = try Flow()
        flow.publish([
            Flow.post(key: 3),
            Flow.empty(key: 4, text: "No posts yet", action: "Refresh"),
            Flow.empty(key: 5, text: "Add channels", action: nil),
        ])
        XCTAssertEqual(flow.rowSources, ["news-row:3"])
        XCTAssertEqual(flow.element("news_row_text_4")?.style.text, "No posts yet")
        XCTAssertEqual(flow.element("news_row_text_5")?.style.text, "Add channels")
        XCTAssertNotNil(flow.element("news_row_4"))
        XCTAssertNotNil(flow.element("news_row_action_4"))
        XCTAssertNil(flow.element("news_row_action_5"))
        try flow.tap("news_row_action_4")
        XCTAssertEqual(flow.rowActions, [[.int(4)]])
        XCTAssertEqual(flow.opens, 0)

        flow.publish([Flow.empty(key: 4, text: "Failed to load", action: "Retry")])
        XCTAssertEqual(flow.rowSources, [])
        XCTAssertEqual(flow.element("news_row_text_4")?.style.text, "Failed to load")
        try flow.tap("news_row_action_4")
        XCTAssertEqual(flow.rowActions, [[.int(4)], [.int(4)]])
    }

    func testEmptyRowInsetsMatchTheLegacyRowHeight() throws {
        let flow = try Flow()
        flow.publish([Flow.empty(key: 1, text: "No posts yet", action: nil), Flow.empty(key: 2, text: "No posts yet", action: "Refresh")])
        flow.realizeRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 600))
        let plain = try XCTUnwrap(flow.element("news_row_1"))
        let text = try XCTUnwrap(flow.element("news_row_text_1"))
        XCTAssertEqual(text.frame.minY, 32)
        XCTAssertEqual(plain.frame.height, 32 + text.frame.height + 32)
        let withAction = try XCTUnwrap(flow.element("news_row_2"))
        let actionText = try XCTUnwrap(flow.element("news_row_text_2"))
        let button = try XCTUnwrap(flow.element("news_row_action_2"))
        XCTAssertEqual(actionText.frame.minY, 32)
        XCTAssertEqual(button.frame.minY - actionText.frame.maxY, 12)
        XCTAssertEqual(withAction.frame.height - button.frame.maxY, 24)
        XCTAssertEqual(plain.frame.width, 520)
    }

    func testShimmerRowsAreDrawnInLoomWithTheLegacySkeletonShapes() throws {
        let flow = try Flow()
        flow.publish([
            Flow.post(key: 3),
            Flow.shimmer(key: 4, width: 520, height: 300),
        ])
        XCTAssertEqual(flow.rowSources, ["news-row:3"])
        flow.realizeRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 600))
        let row = try XCTUnwrap(flow.element("news_row_4"))
        XCTAssertEqual(row.frame.width, 520)
        XCTAssertEqual(row.frame.height, 300)
        XCTAssertEqual(row.style.accessibilityLabel.isEmpty, false)
        let bones = Flow.bones(row)
        XCTAssertEqual(bones.count, 4 * 5)
        XCTAssertEqual(bones[0], CGRect(x: 14, y: 12, width: 18, height: 18))
        XCTAssertEqual(bones[1], CGRect(x: 38, y: 16, width: 120, height: 10))
        XCTAssertEqual(bones[2], CGRect(x: 14, y: 38, width: 490, height: 10))
        XCTAssertEqual(bones[3], CGRect(x: 14, y: 57, width: 490, height: 10))
        XCTAssertEqual(bones[4], CGRect(x: 14, y: 76, width: 294, height: 10))
        XCTAssertEqual(bones[5], CGRect(x: 14, y: 111, width: 18, height: 18))
        let body = try XCTUnwrap(Flow.body(row))
        XCTAssertEqual(body.frame, CGRect(x: 0, y: 0, width: 518, height: 300))
        XCTAssertEqual(body.style.offsetX, 1)
    }

    func testFillingShimmerFollowsThePublishedHeightAndWidth() throws {
        let flow = try Flow()
        func bones(width: Double, height: Double) throws -> [CGRect] {
            flow.publish([Flow.shimmer(key: 1, width: width, height: height)])
            flow.realizeRows()
            LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: width, height: 600))
            let row = try XCTUnwrap(flow.element("news_row_1"))
            XCTAssertEqual(row.frame.height, CGFloat(height))
            return Flow.bones(row)
        }
        XCTAssertEqual(try bones(width: 520, height: 99).count, 5)
        XCTAssertEqual(try bones(width: 520, height: 500).count, 6 * 5)
        let narrow = try bones(width: 100, height: 99)
        XCTAssertEqual(narrow.count, 5)
        XCTAssertEqual(narrow[1].width, 46)
        XCTAssertEqual(narrow[2].width, 70)
        XCTAssertEqual(narrow[4].width, 42)
        XCTAssertEqual(try bones(width: 60, height: 99).count, 4)
    }

    func testFeedbackPanelIsDrawnInLoomAndAnswersThroughTheFeed() throws {
        let flow = try Flow()
        flow.publish([
            Flow.post(key: 3),
            Flow.feedback(key: 4),
        ])
        XCTAssertEqual(flow.rowSources, ["news-row:3"])
        XCTAssertEqual(flow.element("news_feedback_title_4")?.style.text, "Post hidden")
        XCTAssertEqual(flow.element("news_feedback_text_4_hideChannel")?.style.text, "Hide all posts from Channel")
        XCTAssertEqual(flow.element("news_feedback_text_4_fewerLikeThis")?.style.text, "Show fewer posts like this")
        XCTAssertNotNil(flow.element("news_feedback_undo_4"))
        let hide = try XCTUnwrap(flow.element("news_feedback_4_hideChannel"))
        XCTAssertEqual(hide.style.pressScale, 0.98)
        XCTAssertEqual(hide.style.accessibilityLabel, "Hide all posts from Channel")
        var images: [String] = []
        hide.forEachDescendant { if !$0.style.image.isEmpty { images.append($0.style.image) } }
        XCTAssertEqual(images, ["peer:42"])
        images = []
        try XCTUnwrap(flow.element("news_feedback_4_fewerLikeThis")).forEachDescendant { if !$0.style.image.isEmpty { images.append($0.style.image) } }
        XCTAssertEqual(images, ["icon.newsFeedbackDislike"])

        try flow.tap("news_feedback_4_hideChannel")
        try flow.tap("news_feedback_4_fewerLikeThis")
        try flow.tap("news_feedback_undo_4")
        XCTAssertEqual(flow.feedbackActions, [[.int(4), .string("hideChannel")], [.int(4), .string("fewerLikeThis")], [.int(4), .string("undo")]])

        flow.publish([Flow.feedback(key: 4, fading: true, fadeAt: 10)])
        try flow.tap("news_feedback_4_hideChannel")
        flow.publish([Flow.feedback(key: 4, phase: "done", confirmation: "You will see fewer posts like this", doneAt: 10)])
        try flow.tap("news_feedback_4_fewerLikeThis")
        XCTAssertEqual(flow.feedbackActions.count, 3)
        XCTAssertEqual(flow.rowActions, [])
        XCTAssertEqual(flow.opens, 0)
    }

    func testFeedbackPanelGeometryMatchesTheLegacyRow() throws {
        let flow = try Flow()
        flow.publish([Flow.feedback(key: 1)])
        flow.realizeRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 600))
        let row = try XCTUnwrap(flow.element("news_row_1"))
        XCTAssertEqual(row.frame.width, 520)
        XCTAssertEqual(row.frame.height, 138)
        let card = try XCTUnwrap(flow.element("news_feedback_card_1"))
        XCTAssertEqual(card.frame, CGRect(x: 8, y: 3, width: 504, height: 132))
        let first = try XCTUnwrap(flow.element("news_feedback_1_hideChannel"))
        let second = try XCTUnwrap(flow.element("news_feedback_1_fewerLikeThis"))
        XCTAssertEqual(first.frame, CGRect(x: 12, y: 40, width: 480, height: 36))
        XCTAssertEqual(second.frame, CGRect(x: 12, y: 84, width: 480, height: 36))
        let text = try XCTUnwrap(flow.element("news_feedback_text_1_hideChannel"))
        XCTAssertEqual(text.frame.minX, 46)
        let done = try XCTUnwrap(flow.element("news_feedback_done_1"))
        XCTAssertEqual(done.frame.size, CGSize(width: 504, height: 132))
        XCTAssertEqual(try XCTUnwrap(flow.element("news_feedback_check_1")).frame.size, CGSize(width: 26, height: 26))
    }

    func testFeedbackPhasesAndMotionFollowTheRecordedMoments() throws {
        let flow = try Flow()
        flow.publish([Flow.feedback(key: 1)])
        XCTAssertEqual(flow.element("news_feedback_asking_1")?.style.opacity, 1)
        XCTAssertEqual(flow.element("news_feedback_done_1")?.style.opacity, 0)
        XCTAssertNil(flow.element("news_feedback_card_1")?.style.keyframes)
        XCTAssertNil(flow.element("news_feedback_done_1")?.style.keyframes)
        XCTAssertNil(flow.element("news_row_1")?.style.keyframes)

        flow.publish([Flow.feedback(key: 1, appearAt: 5)])
        let appear = try XCTUnwrap(flow.element("news_feedback_card_1")?.style.keyframes)
        XCTAssertEqual(appear.since, 5)
        XCTAssertEqual(appear.delay, 0.08)
        XCTAssertEqual(appear.values["opacity"], [0, 0.8, 1])
        XCTAssertEqual(appear.values["scale"], [0.94, 0.99, 1])

        flow.publish([Flow.feedback(key: 1, phase: "done", confirmation: "Channel hidden", appearAt: 5, doneAt: 7)])
        XCTAssertEqual(flow.element("news_feedback_asking_1")?.style.opacity, 0)
        XCTAssertEqual(flow.element("news_feedback_done_1")?.style.opacity, 1)
        XCTAssertEqual(flow.element("news_feedback_confirmation_1")?.style.text, "Channel hidden")
        XCTAssertEqual(flow.element("news_feedback_asking_1")?.style.keyframes?.since, 7)
        XCTAssertEqual(flow.element("news_feedback_asking_1")?.style.keyframes?.values["opacity"], [1, 0.3, 0])
        XCTAssertEqual(flow.element("news_feedback_done_1")?.style.keyframes?.values["scale"], [0.92, 0.98, 1])
        XCTAssertEqual(flow.element("news_feedback_check_1")?.style.keyframes?.values["scale"], [0.7, 1.05, 1])
        XCTAssertEqual(flow.element("news_feedback_check_1")?.style.keyframes?.since, 7)

        flow.publish([Flow.feedback(key: 1, phase: "done", confirmation: "Channel hidden", fading: true, doneAt: 7, fadeAt: 9)])
        let outer = try XCTUnwrap(flow.element("news_row_1"))
        let fade = try XCTUnwrap(Flow.fader(outer)?.style.keyframes)
        XCTAssertEqual(Flow.fader(outer)?.style.opacity, 0)
        XCTAssertEqual(fade.values["opacity"], [1, 0])
        XCTAssertEqual(fade.since, 9)
        XCTAssertEqual(fade.duration, 0.16)
    }

    func testInterestsRowIsDrawnInLoomAndTogglesThroughTheFeed() throws {
        let flow = try Flow()
        flow.publish([
            Flow.post(key: 3),
            Flow.interests(key: 4, chips: [Flow.chip(id: 1, title: "Technology", emoji: "💻", selected: true), Flow.chip(id: 2, title: "Science", image: "emoji:77"), Flow.chip(id: 3, title: "Travel")]),
        ])
        XCTAssertEqual(flow.rowSources, ["news-row:3"])
        XCTAssertEqual(flow.element("news_interests_title_4")?.style.text, "Pick your interests")
        let technology = try XCTUnwrap(flow.element("news_interest_4_1"))
        XCTAssertEqual(technology.style.accessibilityLabel, "Technology")
        XCTAssertEqual(technology.style.accessibilityValue, .string("1"))
        XCTAssertEqual(flow.element("news_interest_4_3")?.style.accessibilityValue, .string("0"))
        var texts: [String] = []
        technology.forEachDescendant { if !$0.style.text.isEmpty { texts.append($0.style.text) } }
        XCTAssertEqual(texts, ["💻", "Technology", "💻", "Technology"])
        var images: [String] = []
        try XCTUnwrap(flow.element("news_interest_4_2")).forEachDescendant { if !$0.style.image.isEmpty { images.append($0.style.image) } }
        XCTAssertEqual(images, ["emoji:77", "emoji:77"])
        XCTAssertEqual(flow.element("news_interest_ink_4_1")?.style.opacity, 1)
        XCTAssertEqual(flow.element("news_interest_ink_4_3")?.style.opacity, 0)
        XCTAssertEqual(Flow.shadowOpacity(flow.element("news_interest_body_4_1"))?.asDouble ?? 0, 0)

        try flow.tap("news_interest_4_3")
        try flow.tap("news_interest_4_1")
        XCTAssertEqual(flow.interestActions, [[.int(4), .int(3)], [.int(4), .int(1)]])
        XCTAssertEqual(flow.rowActions, [])
        XCTAssertEqual(flow.feedbackActions, [])
        XCTAssertEqual(flow.opens, 0)

        flow.publish([Flow.interests(key: 4, title: "Thanks", chips: [Flow.chip(id: 1, title: "Technology", emoji: "💻"), Flow.chip(id: 3, title: "Travel", selected: true)])])
        XCTAssertEqual(flow.element("news_interests_title_4")?.style.text, "Thanks")
        XCTAssertNil(flow.element("news_interest_4_2"))
        XCTAssertEqual(flow.element("news_interest_ink_4_1")?.style.opacity, 0)
        XCTAssertEqual(flow.element("news_interest_ink_4_3")?.style.opacity, 1)
    }

    func testInterestsRowGeometryMatchesTheLegacyRow() throws {
        let flow = try Flow()
        flow.publish([Flow.interests(key: 1, chips: [
            Flow.chip(id: 1, title: "Technology", emoji: "💻", width: 122),
            Flow.chip(id: 2, title: "Science", width: 74),
            Flow.chip(id: 3, title: String(repeating: "Long topic ", count: 4), width: 330),
        ])])
        flow.realizeRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 600))
        let row = try XCTUnwrap(flow.element("news_row_1"))
        XCTAssertEqual(row.frame.width, 520)
        let title = try XCTUnwrap(flow.element("news_interests_title_1"))
        XCTAssertEqual(Flow.frame(title, in: row).minX, 38)
        XCTAssertEqual(Flow.frame(title, in: row).minY, 13)
        let first = try XCTUnwrap(flow.element("news_interest_1_1"))
        let second = try XCTUnwrap(flow.element("news_interest_1_2"))
        let third = try XCTUnwrap(flow.element("news_interest_1_3"))
        XCTAssertEqual(Flow.frame(first, in: row), CGRect(x: 14, y: 41, width: 122, height: 28))
        XCTAssertEqual(Flow.frame(second, in: row), CGRect(x: 14 + 122 + 6, y: 41, width: 74, height: 28))
        XCTAssertEqual(Flow.frame(third, in: row), CGRect(x: 14, y: 41 + 28 + 6, width: 330, height: 28))
        var label: Element?
        first.forEachDescendant { if label == nil, $0.style.text == "Technology" { label = $0 } }
        XCTAssertEqual(label.map { Flow.frame($0, in: first).minX }, 38)
        XCTAssertEqual(row.frame.height, 41 + 28 + 6 + 28 + 12)
        var separator: Element?
        row.forEachDescendant { if $0.kind == .rect, $0.frame.height == 1 { separator = $0 } }
        XCTAssertEqual(separator.map { Flow.frame($0, in: row) }, CGRect(x: 14, y: row.frame.height - 1, width: 492, height: 1))
    }

    func testInterestToggleMotionFollowsTheRecordedMoment() throws {
        let flow = try Flow()
        flow.publish([Flow.interests(key: 1, chips: [Flow.chip(id: 1, title: "Technology", emoji: "💻"), Flow.chip(id: 2, title: "Science", selected: true)])])
        for id in ["news_interest_1_1", "news_interest_ink_1_1", "news_interest_body_1_1", "news_interest_1_2"] {
            XCTAssertNil(flow.element(id)?.style.keyframes, id)
        }
        XCTAssertNil(flow.element("news_interest_ripple_1_1"))

        flow.publish([Flow.interests(key: 1, chips: [Flow.chip(id: 1, title: "Technology", emoji: "💻", selected: true, at: 5, sparks: 5), Flow.chip(id: 2, title: "Science", at: 6)])])
        let pop = try XCTUnwrap(flow.element("news_interest_1_1")?.style.keyframes)
        XCTAssertEqual(pop.since, 5)
        XCTAssertEqual(pop.values["scale"], [1, 1.08, 1])
        XCTAssertNil(flow.element("news_interest_body_1_1")?.style.keyframes)
        XCTAssertNil(flow.element("news_interest_ink_1_1")?.style.keyframes)
        var circle: Element?
        try XCTUnwrap(flow.element("news_interest_ink_1_1")).forEachDescendant { if $0.kind == .circle { circle = $0 } }
        XCTAssertEqual(circle?.style.keyframes?.values["scale"], [0, 1])
        XCTAssertEqual(circle?.style.keyframes?.since, 5)
        XCTAssertEqual(circle?.style.keyframes?.duration, 0.42)
        let ripple = try XCTUnwrap(flow.element("news_interest_ripple_1_1")?.style.keyframes)
        XCTAssertEqual(ripple.values["width"], [100, 110, 114])
        XCTAssertEqual(ripple.values["height"], [28, 38, 42])
        XCTAssertEqual(ripple.delay, 0.02)
        var sparks = 0, shine: LoomKeyframes?
        try XCTUnwrap(flow.element("news_interest_1_1")).parent?.forEachDescendant { e in
            if e.style.text == "💻", e.parent?.style.keyframes?.values["x"] == [0, 10] { sparks += 1 }
            if e.style.keyframes?.values["x"] == [-100, 200] { shine = e.style.keyframes }
        }
        XCTAssertEqual(sparks, 5)
        XCTAssertEqual(shine?.delay, 0.12)
        XCTAssertEqual(shine?.duration, 0.8)

        let off = try XCTUnwrap(flow.element("news_interest_1_2")?.style.keyframes)
        XCTAssertEqual(off.values["scale"], [1, 0.94, 1])
        XCTAssertEqual(off.since, 6)
        XCTAssertEqual(flow.element("news_interest_ink_1_2")?.style.opacity, 0)
        XCTAssertEqual(flow.element("news_interest_ink_1_2")?.style.keyframes?.values["opacity"], [1, 1])
        XCTAssertEqual(flow.element("news_interest_ink_1_2")?.style.keyframes?.duration, 0.32)
        XCTAssertNil(flow.element("news_interest_ripple_1_2"))
    }

    func testCompactPostIsDrawnInLoomAndActsThroughTheFeed() throws {
        let flow = try Flow()
        flow.publish([
            Flow.post(key: 3),
            Flow.post(key: 4, status: "news-status:4", thumb: "newsmedia:thumb"),
        ])
        XCTAssertEqual(flow.rowSources, ["news-row:3", "news-row:4"])
        XCTAssertEqual(flow.element("news_post_name_4")?.style.text, "Channel")
        XCTAssertEqual(flow.element("news_post_time_4")?.style.text, "11m")
        XCTAssertEqual(flow.element("news_post_avatar_4")?.style.image, "peer:42")
        XCTAssertEqual(flow.element("news_post_status_4")?.style.image, "news-status:4")
        var thumbImage: String?
        flow.element("news_post_thumb_4")?.forEachDescendant { if $0.kind == .image { thumbImage = $0.style.image } }
        XCTAssertEqual(thumbImage, "newsmedia:thumb")
        XCTAssertEqual(flow.element("news_post_text_4")?.style.spans, .list([.record(["text": .string("Weekly ")]), .record(["text": .string("news"), "strike": .bool(true)])]))
        let block = try XCTUnwrap(flow.element("news_post_block_4"))
        XCTAssertEqual(flow.element("news_post_text_4")?.style.transition, "fade/0.5+blur8+lift|fade/0.5+blur8+lift")
        XCTAssertEqual(block.style.transition, "fade|fade/0.2")
        XCTAssertEqual(block.style.accessibilityLabel, "Channel")
        XCTAssertNotNil(block.style.hoverColor)
        XCTAssertNotNil(block.style.pressColor)

        try flow.tap("news_post_block_4")
        try flow.tap("news_row_4")
        XCTAssertEqual(flow.postActions, [[.string("open"), .int(4)], [.string("open"), .int(4)]])
        let row = try XCTUnwrap(flow.element("news_row_4"))
        runtimePerform(flow, try XCTUnwrap(row.style.onMenu), row)
        XCTAssertEqual(flow.postActions.last, [.string("menu"), .int(4)])
        XCTAssertEqual(flow.menuEvents, ["postMenu"])
        XCTAssertEqual(flow.menu.map { $0.title }, ["Expand", "Show in chat"])
        XCTAssertEqual(flow.menu.map { $0.image }, ["icon.newsMenuExpanded", ""])
        flow.pickMenu(1)
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(4), .string("open")])
        guard case let .record(reveal) = row.style.reveal else { return XCTFail("no reveal") }
        XCTAssertEqual(reveal["style"], .string("pills"))
        XCTAssertEqual(reveal["edge"]?.asDouble, 80)
        XCTAssertEqual(reveal["leading"], .list([Flow.option("displayMode")]))
        XCTAssertEqual(reveal["trailing"], .list([Flow.option("interesting"), Flow.option("notInterested")]))

        flow.publish([Flow.post(key: 4, text: [])])
        XCTAssertNil(flow.element("news_post_text_4"))
        XCTAssertNil(flow.element("news_post_status_4"))
        XCTAssertNil(flow.element("news_post_thumb_4"))
        XCTAssertEqual(flow.rowActions, [])
        XCTAssertEqual(flow.opens, 0)
    }

    func testCompactPostGeometryMatchesTheLegacyRow() throws {
        let flow = try Flow()
        flow.publish([Flow.post(key: 1, thumb: "newsmedia:thumb")])
        flow.realizeRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 600))
        let row = try XCTUnwrap(flow.element("news_row_1"))
        XCTAssertEqual(row.frame.width, 520)
        let block = try XCTUnwrap(flow.element("news_post_block_1"))
        XCTAssertEqual(Flow.frame(block, in: row), CGRect(x: 8, y: 3, width: 504, height: row.frame.height - 6))
        XCTAssertEqual(row.frame.height, 96)
        XCTAssertEqual(Flow.frame(try XCTUnwrap(flow.element("news_post_avatar_1")), in: row), CGRect(x: 14, y: 12, width: 18, height: 18))
        XCTAssertEqual(Flow.frame(try XCTUnwrap(flow.element("news_post_thumb_1")), in: row), CGRect(x: 434, y: 12, width: 72, height: 72))
        XCTAssertEqual(Flow.frame(try XCTUnwrap(flow.element("news_post_name_1")), in: row).minX, 38)
        let text = Flow.frame(try XCTUnwrap(flow.element("news_post_text_1")), in: row)
        XCTAssertEqual(text.minX, 14)
        XCTAssertEqual(text.minY, 34)
        XCTAssertLessThanOrEqual(text.maxX, 422)
        let separator = Flow.frame(try XCTUnwrap(flow.element("news_post_separator_1")), in: row)
        XCTAssertEqual(separator, CGRect(x: 14, y: row.frame.height - 1, width: 492, height: 1))
        XCTAssertEqual(flow.element("news_post_separator_1")?.style.opacity, 1)
        flow.publish([Flow.post(key: 1, hides: true)])
        XCTAssertEqual(flow.element("news_post_separator_1")?.style.opacity, 0)
    }

    func testCompactPostFadeAndReturnFollowTheRecordedMoments() throws {
        let flow = try Flow()
        flow.publish([Flow.post(key: 1)])
        XCTAssertEqual(flow.element("news_row_1")?.style.opacity, 1)
        XCTAssertNil(flow.element("news_row_1")?.style.keyframes)
        XCTAssertNil(flow.element("news_post_1")?.style.keyframes)

        flow.publish([Flow.post(key: 1, appearAt: 5)])
        let appear = try XCTUnwrap(flow.element("news_post_1")?.style.keyframes)
        XCTAssertEqual(appear.since, 5)
        XCTAssertEqual(appear.delay, 0.08)
        XCTAssertEqual(appear.values["opacity"], [0, 0.8, 1])
        XCTAssertEqual(appear.values["y"], [12, 2, 0])

        flow.publish([Flow.post(key: 1, fading: true, fadeAt: 9)])
        let row = try XCTUnwrap(flow.element("news_row_1"))
        XCTAssertEqual(row.style.opacity, 0)
        XCTAssertEqual(row.style.keyframes?.values["opacity"], [1, 0])
        XCTAssertEqual(row.style.keyframes?.since, 9)
        XCTAssertEqual(row.style.keyframes?.duration, 0.16)
    }

    func testDrawnLinkPreviewRoutesAnchorsAndLinksAndAStarChipSendsAStar() throws {
        func box(_ w: Double, _ h: Double) -> Value {
            .record(["k": .string("rb"), "i": .string("webpageBox"), "x": .double(0), "y": .double(0), "w": .double(w), "h": .double(h), "c": .string("#3478f61a"),
                     "r": .double(4), "bn": .string(""), "bx": .double(0), "by": .double(0), "bbw": .double(3), "bbh": .double(h)])
        }
        func details(hasMore: Bool) -> Value {
            .record([
                "nameH": .double(16), "columnW": .double(446), "body": .null,
                "preview": .record(["parts": .list([.record(["s": .list([.record(["text": .string("Example Domain")])]), "x": .double(10), "y": .double(6)])]),
                                    "under": .list([box(300, 80)]), "over": .list([]),
                                    "anchors": .list([.record(["id": .string("webpage"), "x": .double(0), "y": .double(0), "w": .double(300), "h": .double(80)])]),
                                    "ox": .double(0), "oy": .double(11), "y": .double(34), "w": .double(446), "h": .double(97)]),
                "hasMore": .bool(hasMore), "moreTitle": .string("Show more"), "moreY": .double(0), "moreClip": .double(0), "statusW": .double(16),
                "galleryY": .double(131), "galleryH": .double(0), "galleryW": .double(0), "tiles": .list([]),
                "selection": .string("#00000010"), "avatarMode": .string("own"), "avatarX": .double(0),
                "reactions": .record(["y": .double(140), "chips": .list([.record(["id": .string("s"), "count": .string("12"), "chosen": .bool(false), "w": .double(60), "h": .double(28),
                                                                                 "stars": .bool(true), "starIcon": .string("icon.newsReactionStar"), "chipBg": .string("#ffc00033"),
                                                                                 "chipFg": .string("#ffc000"), "selection": .string("#ffc000")])]),
                                      "canReact": .bool(false), "canAdd": .bool(false), "add": .list([]), "motion": .bool(false)]),
            ])
        }
        let flow = try Flow()
        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(hasMore: false))])
        let preview = try XCTUnwrap(flow.element("news_post_preview_7"))
        XCTAssertNotEqual(preview.kind, .media)
        XCTAssertTrue(preview.style.clip)
        XCTAssertEqual(flow.element("news_post_preview_text_7_0")?.kind, .text)
        flow.runtime.perform(action: try XCTUnwrap(preview.style.onLink), on: preview, arguments: [.string("wp.wpt#0")])
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(7), .string("link:wp.wpt#0")])
        try flow.tap("news_reaction_7_s")
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(7), .string("stars:send")])

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(hasMore: true))])
        let collapsed = try XCTUnwrap(flow.element("news_post_preview_7"))
        flow.runtime.perform(action: try XCTUnwrap(collapsed.style.onLink), on: collapsed, arguments: [.string("wp.wpt#0")])
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.postActions.last, [.string("open"), .int(7)])
    }

    func testExpandedPostDrawsItsBodyAsClippedTextAndRoutesItsLinks() throws {
        func details(hasMore: Bool, h: Double) -> Value {
            .record([
                "nameH": .double(16), "columnW": .double(446),
                "body": .record(["s": .list([.record(["text": .string("Mars rover finds water")])]), "tx": .double(0), "ty": .double(4), "y": .double(34), "w": .double(446), "h": .double(h)]),
                "preview": .null, "hasMore": .bool(hasMore), "moreTitle": .string("Show more"), "moreY": .double(34 + h), "moreClip": .double(hasMore ? 26 : 0), "statusW": .double(16),
                "galleryY": .double(34 + h), "galleryH": .double(0), "galleryW": .double(0), "tiles": .list([]),
                "selection": .string("#00000010"), "avatarMode": .string("own"), "avatarX": .double(0),
            ])
        }
        let flow = try Flow()
        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(hasMore: true, h: 60))])
        let body = try XCTUnwrap(flow.element("news_post_body_7"))
        XCTAssertNotEqual(body.kind, .media)
        XCTAssertTrue(body.style.clip)
        XCTAssertEqual(body.style.height, 60)
        XCTAssertEqual(flow.element("news_post_body_text_7")?.kind, .text)
        flow.runtime.perform(action: try XCTUnwrap(body.style.onLink), on: body, arguments: [.string("news#0")])
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.postActions.last, [.string("open"), .int(7)])

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(hasMore: false, h: 300))])
        let expanded = try XCTUnwrap(flow.element("news_post_body_7"))
        XCTAssertEqual(expanded.style.height, 300)
        flow.runtime.perform(action: try XCTUnwrap(expanded.style.onLink), on: expanded, arguments: [.string("news#0")])
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(7), .string("link:news#0")])
    }

    func testExpandedPostIsDrawnInLoomWithHostedSlotsAndAGalleryOfKeyedTiles() throws {
        func slot(_ source: String, y: Double, h: Double) -> Value {
            .record(["source": .string(source), "y": .double(y), "w": .double(446), "h": .double(h)])
        }
        func tile(_ id: Int, x: Double) -> Value {
            .record(["id": .int(id), "x": .double(x), "w": .double(120), "h": .double(270), "image": .string("newsmedia:\(id)"), "duration": .string(id == 1 ? "0:12" : ""), "protected": .bool(false), "label": .string("Photo"), "match": .string("news_tile_7_\(id)")])
        }
        let details: Value = .record([
            "nameH": .double(16), "columnW": .double(446), "body": slot("news-body:7", y: 34, h: 120), "preview": slot("news-preview:7", y: 184, h: 80),
            "hasMore": .bool(true), "moreTitle": .string("Show more"), "moreY": .double(154), "moreClip": .double(26), "statusW": .double(16),
            "galleryY": .double(270), "galleryH": .double(270), "galleryW": .double(700), "tiles": .list([tile(0, x: 60), tile(1, x: 184)]),
            "selection": .string("#00000010"), "avatarMode": .string("own"), "avatarX": .double(0),
        ])
        let flow = try Flow()
        flow.publish([Flow.post(key: 7, mode: "expanded", x: details)])
        XCTAssertEqual(flow.element("news_post_body_7")?.style.image, "news-body:7")
        XCTAssertEqual(flow.element("news_post_preview_7")?.style.image, "news-preview:7")
        XCTAssertNotNil(flow.element("news_post_more_7"))
        XCTAssertNil(flow.element("news_post_text_7"))
        XCTAssertNotNil(flow.element("news_gallery_7"))
        XCTAssertEqual(flow.element("news_post_more_7")?.style.transition, "fade/0.5+blur8+lift|fade/0.5+blur8+lift")
        XCTAssertEqual(flow.element("news_gallery_7")?.style.transition, "fade/0.5+blur8+lift|fade/0.5+blur8+lift")
        var tileImages: [String] = []
        var playBadges = 0
        flow.element("news_gallery_7")?.forEachDescendant {
            guard $0.kind == .image else { return }
            if $0.style.image.hasPrefix("newsmedia:") { tileImages.append($0.style.image) }
            if $0.style.image == "icon.newsThumbPlay" { playBadges += 1 }
        }
        XCTAssertEqual(tileImages, ["newsmedia:0", "newsmedia:1/blur", "newsmedia:1"])
        XCTAssertEqual(playBadges, 1)
        XCTAssertNil(flow.element("news_tile_fill_7_0"))
        XCTAssertEqual(flow.element("news_tile_fill_7_1")?.style.image, "newsmedia:1/blur")
        try flow.tap("news_tile_7_1")
        XCTAssertEqual(flow.postActions.last, [.string("openTile"), .int(7), .int(1)])
        try flow.tap("news_post_avatar_7")
        XCTAssertEqual(flow.postActions.last, [.string("openPeer"), .int(7)])
        try flow.tap("news_post_more_title_7")
        XCTAssertEqual(flow.postActions.last, [.string("open"), .int(7)])
        flow.publish([Flow.post(key: 7, mode: "expanded", x: .record(["nameH": .double(16), "columnW": .double(446), "body": .null, "preview": .null, "hasMore": .bool(false), "moreTitle": .string(""), "moreY": .double(0), "moreClip": .double(0), "statusW": .double(16), "galleryY": .double(34), "galleryH": .double(0), "galleryW": .double(0), "tiles": .list([]), "selection": .string("#00000010"), "avatarMode": .string("own"), "avatarX": .double(0)]))])
        XCTAssertNil(flow.element("news_post_body_7"))
        XCTAssertNil(flow.element("news_post_more_7"))
        XCTAssertNil(flow.element("news_gallery_7"))
    }

    func testReaderPostHasAnActionBarAndAMoreButtonThatActThroughTheFeed() throws {
        func bar(share: Bool = true, feedback: Bool = true, liked: Bool = false, burst: Value = .null, motion: Bool = true, views: Value = .null, forwards: Value = .null) -> Value {
            .record(["y": .double(80), "share": .bool(share), "feedback": .bool(feedback), "liked": .bool(liked), "burst": burst, "motion": .bool(motion), "views": views, "forwards": forwards])
        }
        func texts(_ id: String) -> [String] {
            var found: [String] = []
            flow.element(id)?.forEachDescendant { if $0.kind == .text { found.append($0.style.text) } }
            return found
        }
        func details(_ bar: Value) -> Value {
            .record(["nameH": .double(16), "columnW": .double(446), "body": .null, "preview": .null, "hasMore": .bool(false), "moreTitle": .string(""), "moreY": .double(0), "moreClip": .double(0), "statusW": .double(16), "galleryY": .double(34), "galleryH": .double(0), "galleryW": .double(0), "tiles": .list([]), "selection": .string("#00000010"), "avatarMode": .string("own"), "avatarX": .double(0), "bar": bar])
        }
        let flow = try Flow()
        func icon(_ id: String) -> String? {
            var name: String?
            flow.element(id)?.forEachDescendant { if $0.kind == .image, name == nil { name = $0.style.image } }
            return name
        }
        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(.null))])
        XCTAssertNil(flow.element("news_post_bar_capsule_7"))
        XCTAssertNil(flow.element("news_post_bar_forward_7"))

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(bar()))])
        flow.realizeRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 800))
        let capsule = try XCTUnwrap(flow.element("news_post_bar_capsule_7"))
        let name = try XCTUnwrap(flow.element("news_post_name_7"))
        XCTAssertEqual(capsule.frame.height, 28)
        XCTAssertLessThanOrEqual(name.frame.maxX, capsule.frame.minX)
        XCTAssertEqual(icon("news_post_bar_forward_7"), "icon.newsBarForward")
        XCTAssertNil(flow.element("news_post_bar_interesting_7"))
        XCTAssertNil(flow.element("news_post_bar_notInterested_7"))
        XCTAssertNil(flow.element("news_post_burst_7"))
        XCTAssertNil(flow.element("news_post_bar_views_7"))
        XCTAssertEqual(texts("news_post_bar_forward_7"), [])
        try flow.tap("news_post_bar_forward_7")
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(7), .string("forward")])

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(bar(share: false)))])
        XCTAssertNil(flow.element("news_post_bar_forward_7"))
        XCTAssertEqual(icon("news_post_bar_interesting_7"), "icon.newsBarInteresting")
        XCTAssertEqual(icon("news_post_bar_notInterested_7"), "icon.newsBarNotInterested")
        XCTAssertEqual(texts("news_post_bar_interesting_7"), [])
        XCTAssertEqual(texts("news_post_bar_notInterested_7"), [])
        try flow.tap("news_post_bar_interesting_7")
        XCTAssertEqual(flow.postActions.last, [.string("swipe"), .int(7), .string("interesting")])
        try flow.tap("news_post_bar_notInterested_7")
        XCTAssertEqual(flow.postActions.last, [.string("swipe"), .int(7), .string("notInterested")])
        guard case var .record(narrow) = Flow.post(key: 7, mode: "expanded", x: details(bar(views: .string("9.2K"), forwards: .string("1.2K")))), case var .record(narrowDetails) = narrow["x"] ?? .null else { return XCTFail("no record") }
        narrowDetails["columnW"] = .double(240)
        narrow["x"] = .record(narrowDetails)
        narrow["name"] = .string("Escape from Tarkov | Официальный канал проекта и его новостей")
        flow.publish([.record(narrow)])
        flow.realizeRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 800))
        let narrowCapsule = try XCTUnwrap(flow.element("news_post_bar_capsule_7"))
        let narrowName = try XCTUnwrap(flow.element("news_post_name_7"))
        let narrowTime = try XCTUnwrap(flow.element("news_post_time_7"))
        XCTAssertLessThanOrEqual(narrowName.frame.maxX, narrowTime.frame.minX)
        XCTAssertLessThanOrEqual(narrowTime.frame.maxX, narrowCapsule.frame.minX)
        XCTAssertLessThanOrEqual(narrowCapsule.frame.maxX, 240.5)
        XCTAssertGreaterThan(narrowName.frame.width, 0)
        XCTAssertEqual(narrowCapsule.frame.height, 28)
        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(bar()))])

        let block = try XCTUnwrap(flow.element("news_post_block_7"))
        runtimePerform(flow, try XCTUnwrap(block.style.onMenu), block)
        XCTAssertEqual(flow.postActions.last, [.string("menu"), .int(7)])
        XCTAssertEqual(flow.menuEvents.last, "postMenu")

        let row = try XCTUnwrap(flow.element("news_row_7"))
        guard case let .record(readerReveal) = row.style.reveal else { return XCTFail("no reveal") }
        XCTAssertEqual(readerReveal["edge"]?.asDouble, 0)
        runtimePerform(flow, try XCTUnwrap(row.style.onReveal), row, [.string("swipeNotInterested")])
        XCTAssertEqual(flow.postActions.last, [.string("swipe"), .int(7), .string("swipeNotInterested")])

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(bar(views: .string("9.2K"), forwards: .string("1.2K"))))])
        XCTAssertEqual(texts("news_post_bar_views_7"), ["9.2K"])
        XCTAssertEqual(texts("news_post_bar_forward_7"), [])
        XCTAssertNil(flow.element("news_post_glow_7"))

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(bar(share: false, liked: true, burst: .record(["kind": .string("interesting"), "at": .double(1)]))))])
        XCTAssertEqual(icon("news_post_bar_interesting_7"), "icon.newsBarInterestingActive")
        XCTAssertNotNil(flow.element("news_post_glow_7"))
        var sparks = 0
        flow.element("news_post_burst_7")?.forEachDescendant { if $0.kind == .text { sparks += 1 } }
        XCTAssertEqual(sparks, 12)

        flow.publish([Flow.post(key: 7, fading: true, mode: "expanded", x: details(bar(share: false, burst: .record(["kind": .string("notInterested"), "at": .double(2)]))))])
        XCTAssertEqual(icon("news_post_bar_notInterested_7"), "icon.newsBarNotInterestedActive")
        XCTAssertNotNil(flow.element("news_post_burst_7"))

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(bar(feedback: false, burst: .record(["kind": .string("interesting"), "at": .double(3)]), motion: false)))])
        XCTAssertNil(flow.element("news_post_bar_interesting_7"))
        XCTAssertNil(flow.element("news_post_bar_notInterested_7"))
        XCTAssertNil(flow.element("news_post_burst_7"))
        XCTAssertNil(flow.element("news_post_glow_7"))
        XCTAssertNotNil(flow.element("news_post_bar_forward_7"))
    }

    func testReaderPostReactionsAreChipsThatToggleThroughTheFeed() throws {
        func chip(_ id: String, emoji: Value = .null, file: Value = .null, count: String, chosen: Bool = false, stars: Bool = false) -> Value {
            .record(["id": .string(id), "emoji": emoji, "file": file, "count": .string(count), "chosen": .bool(chosen), "stars": .bool(stars), "w": .double(60)])
        }
        func details(canReact: Bool) -> Value {
            let chips: Value = .list([
                chip("s", count: "12", stars: true),
                chip("b:👍", emoji: .string("👍"), count: "1.2K", chosen: true),
                chip("c:42", file: .string("emoji:42"), count: "8"),
            ])
            let add: Value = .list(canReact ? [
                .record(["title": .string("👍"), "id": .list([.string("react:b:👍"), .int(7)]), "checked": .bool(true)]),
                .record(["title": .string("❤️"), "id": .list([.string("react:b:❤️"), .int(7)]), "checked": .bool(false)]),
            ] : [])
            let reactions: Value = .record(["y": .double(80), "chips": chips, "canReact": .bool(canReact), "canAdd": .bool(canReact), "add": add])
            return .record(["nameH": .double(18), "columnW": .double(446), "body": .null, "preview": .null, "hasMore": .bool(false), "moreTitle": .string(""), "moreY": .double(0), "moreClip": .double(0), "statusW": .double(16), "galleryY": .double(34), "galleryH": .double(0), "galleryW": .double(0), "tiles": .list([]), "selection": .string("#00000010"), "avatarMode": .string("own"), "avatarX": .double(0), "bar": .null, "reactions": reactions])
        }
        let flow = try Flow()
        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(canReact: true))])
        XCTAssertNotNil(flow.element("news_post_reactions_7"))
        XCTAssertNotNil(flow.element("news_reaction_7_s"))
        var media: [String] = []
        flow.element("news_reaction_7_c:42")?.forEachDescendant { if $0.kind == .media { media.append($0.style.image) } }
        XCTAssertEqual(media, ["emoji:42"])
        var texts: [String] = []
        flow.element("news_reaction_7_b:👍")?.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        XCTAssertEqual(texts, ["👍", "1.2K"])

        try flow.tap("news_reaction_7_b:👍")
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(7), .string("react:b:👍")])
        try flow.tap("news_reaction_7_c:42")
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(7), .string("react:c:42")])
        try flow.tap("news_reaction_7_s")
        XCTAssertEqual(flow.postActions.last, [.string("menuPick"), .int(7), .string("stars:send")])

        XCTAssertNil(flow.element("news_reaction_add_7"))

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(canReact: false))])
        XCTAssertNotNil(flow.element("news_reaction_7_b:👍"))
        XCTAssertNil(flow.element("news_reaction_add_7"))
        let disallowed = flow.postActions.count
        try flow.tap("news_reaction_7_b:👍")
        XCTAssertEqual(flow.postActions.count, disallowed)
    }

    func testExpandedAvatarIsDrawnWhereItsRunPhasePutsIt() throws {
        func details(mode: String, x: Double = 0) -> Value {
            .record([
                "nameH": .double(16), "columnW": .double(446), "body": .null, "preview": .null, "hasMore": .bool(false), "moreTitle": .string(""), "moreY": .double(0), "moreClip": .double(0),
                "statusW": .double(16), "galleryY": .double(34), "galleryH": .double(0), "galleryW": .double(0), "tiles": .list([]), "selection": .string("#00000010"),
                "avatarMode": .string(mode), "avatarX": .double(x),
            ])
        }
        let flow = try Flow()
        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(mode: "own"))])
        XCTAssertNotNil(flow.element("news_post_avatar_7"))
        var avatar = try XCTUnwrap(flow.element("news_post_avatar_slot_7"))
        XCTAssertEqual(avatar.style.margin?.top, 9)
        XCTAssertEqual(avatar.style.offsetY, 0)

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(mode: "end", x: -30))])
        avatar = try XCTUnwrap(flow.element("news_post_avatar_slot_7"))
        XCTAssertEqual(avatar.style.offsetY, 580)
        XCTAssertEqual(avatar.style.offsetX, -30)

        flow.publish([Flow.post(key: 7, mode: "expanded", x: details(mode: "hidden"))])
        XCTAssertNil(flow.element("news_post_avatar_7"))
        XCTAssertNil(flow.element("news_post_avatar_slot_7"))
    }

    func testPinnedRunAvatarIsDrawnOverTheFeedAndOpensTheRunsChannel() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("news_sticky_avatar_7"))
        flow.publishAvatars([.record(["key": .int(7), "match": .int(8), "avatar": .string("peer:42"), "name": .string("Channel"), "x": .double(-30), "y": .double(62), "morph": .record(["duration": .double(0)])])])
        let avatar = try XCTUnwrap(flow.element("news_sticky_avatar_7"))
        XCTAssertEqual(avatar.style.image, "peer:42")
        XCTAssertEqual(avatar.style.matchedGeometry, "news_avatar_8")
        let slot = try XCTUnwrap(avatar.parent)
        XCTAssertEqual(slot.style.margin?.leading, 14)
        XCTAssertEqual(slot.style.margin?.top, 62)
        XCTAssertEqual(slot.style.offsetX, -30)
        XCTAssertEqual(avatar.style.accessibilityLabel, "Channel")
        try flow.tap("news_sticky_avatar_7")
        XCTAssertEqual(flow.postActions.last, [.string("openPeer"), .int(7)])
        flow.publishAvatars([])
        XCTAssertNil(flow.element("news_sticky_avatar_7"))
    }

    private func runtimePerform(_ flow: Flow, _ action: Int32, _ element: Element, _ arguments: [Value] = []) {
        flow.runtime.perform(action: action, on: element, arguments: arguments)
        _ = flow.runtime.flush()
    }

    func testPillIsPresentOnlyWhenThereAreNewPostsAndNoPullOverlayCoversIt() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("news_pill0"))
        flow.update(unreadAbove: 0)
        XCTAssertNotNil(flow.element("news_pill0"))
        flow.update(unreadAbove: 4)
        XCTAssertNotNil(flow.element("news_pill0"))
        flow.update(unreadAbove: 4, refreshing: true)
        XCTAssertNil(flow.element("news_pill0"))
        flow.update(unreadAbove: 4)
        XCTAssertNotNil(flow.element("news_pill0"))
        flow.update(unreadAbove: nil)
        XCTAssertNil(flow.element("news_pill0"))
        XCTAssertEqual(flow.runtime.value(of: "pill0"), Flow.pill(unreadAbove: nil))
    }

    func testPillFadesOnlyWhenTheRecordIsAnimated() throws {
        let flow = try Flow()
        flow.update(unreadAbove: 0, animated: true)
        XCTAssertEqual(flow.element("news_pill_slot0")?.style.transition, "fade")
        XCTAssertEqual(flow.element("news_pill_slot0")?.style.animation, 0.2)
        flow.update(unreadAbove: 0, animated: false)
        XCTAssertEqual(flow.element("news_pill_slot0")?.style.transition, "none")
        flow.update(unreadAbove: 0, animated: true, refreshing: false)
        XCTAssertEqual(flow.element("news_pill_slot0")?.style.transition, "fade")
    }

    func testPullOverlayHidesThePillAndItsTapDoesNothingUntilTheOverlayLeaves() throws {
        let flow = try Flow()
        flow.update(unreadAbove: 0)
        flow.update(unreadAbove: 0, refreshing: true)
        try flow.activate("new-posts")
        flow.update(unreadAbove: 4, refreshing: true)
        try flow.activate("new-posts")
        XCTAssertEqual(flow.opens, 0)
        flow.update(unreadAbove: 4)
        try flow.activate("new-posts")
        XCTAssertEqual(flow.opens, 1)
    }

    func testPullDropIsDrawnOnlyWhileARefreshPhaseIsPublished() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("news_refresh_drop0"))
        flow.publishRefresh(phase: "pull")
        XCTAssertNotNil(flow.element("news_refresh_drop0"))
        flow.publishRefresh(phase: "loading")
        XCTAssertNotNil(flow.element("news_refresh_drop0"))
        flow.publishRefresh(phase: "idle")
        XCTAssertNil(flow.element("news_refresh_drop0"))
    }

    func testPullDropScaleAndOpacityFollowTheGap() throws {
        let flow = try Flow()
        flow.publishRefresh(phase: "pull", gap: 1.35)
        let drop = try XCTUnwrap(flow.element("news_refresh_drop0")?.children.first)
        XCTAssertEqual(drop.style.scale, 0.89794, accuracy: 0.000001)
        XCTAssertEqual(drop.style.opacity, 0.352, accuracy: 0.000001)

        flow.publishRefresh(phase: "pull", gap: 20)
        XCTAssertEqual(drop.style.scale, 1)
        XCTAssertEqual(drop.style.opacity, 1)
    }

    func testEdgeOpacityAndAnimationFollowTheScrollDistances() throws {
        let flow = try Flow()
        flow.publishChrome(Flow.chrome(top: 136))
        let edge = try XCTUnwrap(flow.element("news_edge0"))
        flow.runtime.set("edge0", NewsHomeDocument.edge(distance: 10, previous: 0, canAnimate: true))
        _ = flow.runtime.flush()
        XCTAssertEqual(edge.style.opacity, 0.5)
        XCTAssertEqual(edge.style.animation, 0)

        flow.runtime.set("edge0", NewsHomeDocument.edge(distance: 15, previous: 0, canAnimate: true))
        _ = flow.runtime.flush()
        XCTAssertEqual(edge.style.opacity, 0.75)
        XCTAssertEqual(edge.style.animation, 0.2)

        flow.runtime.set("edge0", NewsHomeDocument.edge(distance: 0, previous: 15, canAnimate: false))
        _ = flow.runtime.flush()
        XCTAssertEqual(edge.style.opacity, 0)
        XCTAssertEqual(edge.style.animation, 0)
    }

    func testJumpSlideDrawsTheSkeletonAndSlidesTheFeed() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("news_jump_skeleton0"))
        flow.publishChrome(Flow.chrome(top: 100, jumpSkeleton: Flow.skeleton(width: 520, height: 300), jumpActive: true, height: 600, cut: 360))
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 520, height: 600))
        let overlay = try XCTUnwrap(flow.element("news_jump_skeleton0"))
        XCTAssertEqual(overlay.frame.size, CGSize(width: 520, height: 300))
        XCTAssertEqual(Flow.bones(overlay).count, 20)
        XCTAssertEqual(try flow.feed().style.offsetY, 240)
        flow.publishChrome(Flow.chrome())
        XCTAssertNil(flow.element("news_jump_skeleton0"))
        XCTAssertEqual(try flow.feed().style.offsetY, 0)
    }

    func testOnlyAVisibleNewPostsPillDispatchesItsTabsAction() throws {
        for tab in [0, 1] {
            let flow = try Flow()
            try flow.activate("new-posts", tab: tab)
            flow.update(unreadAbove: 0, tab: tab)
            try flow.activate("unknown")
            try flow.activate("new-posts", tab: tab)
            flow.update(unreadAbove: nil, tab: tab)
            try flow.activate("new-posts", tab: tab)
            XCTAssertEqual(flow.openedTabs, [tab])
        }
    }

    func testEachTabHasItsOwnStateAndPill() throws {
        let flow = try Flow()
        flow.update(unreadAbove: 0, tab: 0)
        flow.update(unreadAbove: 4, refreshing: true, tab: 1)
        try flow.activate("new-posts", tab: 0)
        try flow.activate("new-posts", tab: 1)
        XCTAssertEqual(flow.opens, 1)
        XCTAssertEqual(flow.openedTabs, [0])
        XCTAssertEqual(flow.runtime.value(of: "pill0"), Flow.pill(unreadAbove: 0))
        XCTAssertEqual(flow.runtime.value(of: "pill1"), Flow.pill(unreadAbove: 4, refreshing: true))
        flow.update(unreadAbove: 4, tab: 1)
        try flow.activate("new-posts", tab: 1)
        XCTAssertEqual(flow.openedTabs, [0, 1])
    }

    func testSourceDisposesWithThePage() throws {
        var cancellations = 0
        var flow: Flow? = try Flow(onCancel: { cancellations += 1 })
        XCTAssertNotNil(flow?.runtime)
        flow = nil
        XCTAssertEqual(cancellations, 1)
    }

    private final class Flow {
        let runtime: LoomRuntime
        private let stub: Stub

        var opens: Int { stub.opens }
        var openedTabs: [Int] { stub.openedTabs }

        init(onOpen: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}) throws {
            let stub = Stub()
            self.stub = stub
            let libraries = LoomTelegramLibraries.registry()
            NewsHomeDocument.registerDefaults(libraries)
            libraries.implementSource("newsList.pill") { args, _, update in
                let tab = args[0].asInt ?? 0
                stub.pills[tab] = update
                update(Self.pill(unreadAbove: nil))
                return tab == 0 ? onCancel : { stub.pills[tab] = nil }
            }
            libraries.implementSource("newsList.chrome") { args, _, update in
                guard args[0].asInt == 0 else {
                    update(Self.chrome())
                    return {}
                }
                stub.chrome = update
                update(Self.chrome())
                return { stub.chrome = nil }
            }
            libraries.implementSource("newsList.refresh") { args, _, update in
                guard args[0].asInt == 0 else {
                    update(Self.refresh(phase: "idle"))
                    return {}
                }
                stub.refresh = update
                update(Self.refresh(phase: "idle"))
                return { stub.refresh = nil }
            }
            libraries.implementSource("newsList.avatars") { args, _, update in
                guard args[0].asInt == 0 else {
                    update(.list([]))
                    return {}
                }
                stub.avatars = update
                update(.list([]))
                return { stub.avatars = nil }
            }
            libraries.implementSource("newsList.rows") { args, _, update in
                guard args[0].asInt == 0 else {
                    update(.list([]))
                    return {}
                }
                stub.rowSubscriptions += 1
                stub.rows = update
                update(.list([]))
                return { stub.rows = nil }
            }
            libraries.implementAction("newsList.rowAction") { args, _ in
                stub.rowActions.append(args)
            }
            libraries.implementAction("newsList.feedback") { args, _ in
                stub.feedbackActions.append(args)
            }
            libraries.implementAction("newsList.interest") { args, _ in
                stub.interestActions.append(args)
            }
            libraries.implementAction("newsList.open") { args, _ in
                stub.postActions.append([.string("open")] + args)
            }
            libraries.implement("newsList.menu") { args in
                stub.postActions.append([.string("menu")] + args)
                let key = args[0]
                return .list([
                    .record(["title": .string("Expand"), "id": .list([.string("displayMode"), key]), "image": .string("icon.newsMenuExpanded")]),
                    .record(["title": .string("Show in chat"), "id": .list([.string("open"), key])]),
                ])
            }
            libraries.implementAction("newsList.menuPick") { args, _ in
                stub.postActions.append([.string("menuPick")] + args)
            }
            libraries.implementAction("ui.menu") { args, call in
                stub.menuEvents.append(args[0].text)
                stub.menu = LoomMenuItem.parse(args[1])
                stub.menuReply = { call.send(args[0].text, [$0]) }
            }
            libraries.implementAction("newsList.openPeer") { args, _ in
                stub.postActions.append([.string("openPeer")] + args)
            }
            libraries.implementAction("newsList.openTile") { args, _ in
                stub.postActions.append([.string("openTile")] + args)
            }
            libraries.implementAction("newsList.swipe") { args, _ in
                stub.postActions.append([.string("swipe")] + args)
            }
            libraries.implementAction("newsList.openNewPosts") { args, _ in
                XCTAssertEqual(args.count, 1)
                stub.opens += 1
                stub.openedTabs.append(args[0].asInt ?? -1)
                onOpen()
            }
            runtime = try NewsHomeDocument.runtime(libraries: libraries)
            runtime.set("width", .int(520))
            runtime.set("height", .int(600))
            _ = runtime.flush()
        }

        static func pill(unreadAbove: Int?, animated: Bool = false, refreshing: Bool = false) -> Value {
            NewsHomeDocument.pill(unreadAbove: unreadAbove, animated: animated, refreshing: refreshing)
        }

        static func chrome(top: Double = 0, bottom: Double = 0, jumpSkeleton: Value = .null, jumpActive: Bool = false, height: Double = 0, cut: Double = 0) -> Value {
            NewsHomeDocument.chrome(top: top, bottom: bottom, jumpSkeleton: jumpSkeleton, jumpActive: jumpActive, height: height, cut: cut)
        }

        static func refresh(phase: String, gap: Double = 0) -> Value {
            NewsHomeDocument.refresh(phase: phase, gap: gap)
        }

        func publishRefresh(phase: String, gap: Double = 0) {
            stub.refresh?(Self.refresh(phase: phase, gap: gap))
            _ = runtime.flush()
        }

        func update(unreadAbove: Int?, animated: Bool = false, refreshing: Bool = false, tab: Int = 0) {
            stub.pills[tab]?(Self.pill(unreadAbove: unreadAbove, animated: animated, refreshing: refreshing))
            _ = runtime.flush()
        }

        var rowSources: [String] {
            var sources: [String] = []
            func collect(_ element: Element) {
                if element.style.id.hasPrefix("news_post_"), let key = Int(element.style.id.dropFirst("news_post_".count)) { sources.append("news-row:\(key)") }
                element.children.forEach(collect)
            }
            for list in runtime.lazyForEaches {
                for index in 0..<list.rowCount {
                    if let row = runtime.realize(list, row: index) { collect(row) }
                }
            }
            return sources
        }
        var rowSubscriptions: Int { stub.rowSubscriptions }
        var rowActions: [[Value]] { stub.rowActions }
        var feedbackActions: [[Value]] { stub.feedbackActions }
        var interestActions: [[Value]] { stub.interestActions }
        var postActions: [[Value]] { stub.postActions }
        var menuEvents: [String] { stub.menuEvents }
        var menu: [LoomMenuItem] { stub.menu }

        func pickMenu(_ index: Int) {
            stub.menuReply?(stub.menu[index].reply)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = runtime.flush()
        }

        static func option(_ id: String) -> Value {
            .record(["id": .string(id), "title": .string(id), "icon": .string("icon.\(id)"), "color": .string("#3478f6ff"), "iconColor": .string("#ffffffff"), "textColor": .string("#808080ff"), "destructive": .bool(false), "fill": .bool(false)])
        }

        static func post(key: Int, text: [Value]? = nil, status: String = "", thumb: String = "", active: Bool = false, hides: Bool = false, fading: Bool = false, fadeAt: Double = 0, appearAt: Double = 0, mode: String = "compact", x: Value = .null) -> Value {
            func list(_ values: [Double]) -> Value { .list(values.map(Value.double)) }
            return .record([
                "key": .int(key), "kind": .string("post"), "avatar": .string("peer:42"), "name": .string("Channel"), "time": .string("11m"),
                "text": .list(text ?? [.record(["text": .string("Weekly ")]), .record(["text": .string("news"), "strike": .bool(true)])]),
                "fontSize": .double(13), "header": .double(18), "active": .bool(active), "hides": .bool(hides),
                "status": .string(status), "statusIcon": .string(""), "statusW": .double(16), "statusH": .double(16), "thumb": .string(thumb),
                "thumbDuration": .string(""), "thumbProtected": .bool(false), "thumbLabel": .string(""), "thumbMatch": .string("news_thumb_\(key)"),
                "mode": .string(mode), "height": .double(mode == "compact" ? 96 : 640), "width": .double(520), "selected": .bool(active), "x": x, "fresh": .null,
                "morph": .record(["duration": .double(0)]),
                "leading": .list([option("displayMode")]), "trailing": .list([option("interesting"), option("notInterested")]),
                "fading": .bool(fading), "fadeAt": .double(fadeAt), "appearAt": .double(appearAt), "appearDelay": .double(0.08),
                "label": .string("Channel"), "value": .string("Weekly news"),
                "motion": .record([
                    "appear": .record(["times": list([0, 0.5, 1]), "duration": .double(0.7), "opacity": list([0, 0.8, 1]), "y": list([12, 2, 0])]),
                    "appearDelay": .double(0.08), "fade": .double(0.16),
                    "fresh": .record([
                        "lens": .record(["times": list([0, 1]), "duration": .double(0.6), "scale": list([1.3, 1])]),
                        "lensOpacity": .record(["times": list([0, 1]), "duration": .double(0.4), "opacity": list([0, 1])]),
                        "times": list([0, 0.1, 0.7, 1]), "duration": .double(5.6), "opacity": list([0, 1, 1, 0]),
                    ]),
                ]),
            ])
        }

        static func frame(_ element: Element, in ancestor: Element) -> CGRect {
            var rect = element.frame
            var parent = element.parent
            while let current = parent, current !== ancestor {
                rect.origin.x += current.frame.minX
                rect.origin.y += current.frame.minY
                parent = current.parent
            }
            return rect
        }

        static func shadowOpacity(_ element: Element?) -> Value? {
            guard case let .record(record)? = element?.style.shadowStyle else { return nil }
            return record["opacity"]
        }

        static func interests(key: Int, title: String = "Pick your interests", chips: [Value]) -> Value {
            func list(_ values: [Double]) -> Value { .list(values.map(Value.double)) }
            return .record([
                "key": .int(key), "kind": .string("interests"), "icon": .string("📰"), "title": .string(title), "header": .double(18),
                "chips": .list(chips), "cascade": .null,
                "motion": .record([
                    "popOn": .record(["scale": list([1, 1.08, 1]), "duration": .double(0.8)]),
                    "popOff": .record(["scale": list([1, 0.94, 1]), "duration": .double(0.8)]),
                    "emojiOn": .record(["scale": list([1, 1.28, 1]), "rotation": list([0, -12, 0]), "duration": .double(0.8)]),
                    "emojiOff": .record(["scale": list([1, 0.85, 1]), "rotation": .list([]), "duration": .double(0.8)]),
                    "inkOn": .double(0.42), "inkOff": .double(0.32), "burst": .double(0.66),
                    "rippleHeight": list([28, 38, 42]), "rippleOpacity": list([0, 0.3, 0]),
                ]),
            ])
        }

        static func chip(id: Int, title: String, emoji: String? = nil, image: String? = nil, selected: Bool = false, width: Double = 100, at: Double = 0, on: Bool? = nil, sparks: Int = 0) -> Value {
            func list(_ values: [Double]) -> Value { .list(values.map(Value.double)) }
            let toggledOn = at > 0 && (on ?? selected)
            var record: [String: Value] = [
                "id": .int(id), "title": .string(title), "emoji": emoji.map(Value.string) ?? .null, "image": image.map(Value.string) ?? .null,
                "spark": emoji.map(Value.string) ?? .null, "selected": .bool(selected), "w": .double(width), "at": .double(at), "on": .bool(on ?? selected),
                "ink": .record(["d": .double(110), "x": .double(-5), "y": .double(-41)]),
                "sparks": .list((0..<sparks).map { i in .record(["i": .int(i), "size": .double(12), "x": list([0, 10]), "y": list([0, -20]), "rotation": list([0, 30]), "scale": list([0.35, 0.55]), "opacity": list([0, 0])]) }),
            ]
            if toggledOn {
                record["shine"] = .record(["start": list([-0.25, 0]), "end": list([0.39, 0.1]), "x": list([-width, 2 * width])])
                record["ripple"] = list([width, width + 10, width + 14])
            }
            return .record(record)
        }

        static func feedback(key: Int, phase: String = "asking", confirmation: String = "", fading: Bool = false, appearAt: Double = 0, doneAt: Double = 0, fadeAt: Double = 0) -> Value {
            func track(_ values: [String: [Double]]) -> Value {
                var record: [String: Value] = ["times": .list([0, 0.5, 1].map(Value.double)), "duration": .double(0.5)]
                for (name, list) in values { record[name] = .list(list.map(Value.double)) }
                return .record(record)
            }
            return .record([
                "key": .int(key), "kind": .string("feedback"), "phase": .string(phase), "title": .string("Post hidden"), "undo": .string("Undo"), "cascade": .null,
                "choices": .list([
                    .record(["id": .string("hideChannel"), "title": .string("Hide all posts from Channel"), "avatar": .string("peer:42"), "icon": .null]),
                    .record(["id": .string("fewerLikeThis"), "title": .string("Show fewer posts like this"), "avatar": .null, "icon": .string("icon.newsFeedbackDislike")]),
                ]),
                "confirmation": .string(confirmation), "fading": .bool(fading),
                "appearAt": .double(appearAt), "doneAt": .double(doneAt), "fadeAt": .double(fadeAt),
                "motion": .record([
                    "appear": track(["opacity": [0, 0.8, 1], "scale": [0.94, 0.99, 1]]),
                    "out": track(["opacity": [1, 0.3, 0]]),
                    "in": track(["opacity": [0, 0.7, 1], "scale": [0.92, 0.98, 1]]),
                    "pop": track(["scale": [0.7, 1.05, 1]]),
                    "appearDelay": .double(0.08),
                    "fade": .double(0.16),
                ]),
            ])
        }

        static func fader(_ row: Element) -> Element? {
            var found: Element?
            func visit(_ element: Element) {
                if found == nil, element.style.keyframes?.values["opacity"] == [1, 0] || (element.style.opacity == 0 && element.children.contains { $0.style.id.hasPrefix("news_feedback_card_") }) { found = element }
                element.children.forEach(visit)
            }
            visit(row)
            return found
        }

        static func empty(key: Int, text: String, action: String?) -> Value {
            .record(["key": .int(key), "kind": .string("empty"), "text": .string(text), "action": action.map(Value.string) ?? .null])
        }

        static func skeleton(width: Double, height: Double) -> Value {
            .record([
                "width": .double(width), "height": .double(height), "inset": .double(14), "top": .double(12), "avatar": .double(18),
                "header": .double(18), "line": .double(19), "name": .double(120), "step": .double(99),
            ])
        }

        static func shimmer(key: Int, width: Double, height: Double) -> Value {
            .record(["key": .int(key), "kind": .string("shimmer"), "skeleton": skeleton(width: width, height: height)])
        }

        static func body(_ row: Element) -> Element? {
            var found: Element?
            row.forEachDescendant { if $0.style.id == "news_skeleton_body" { found = $0 } }
            return found
        }

        static func bones(_ row: Element) -> [CGRect] {
            guard let body = body(row) else { return [] }
            var bones: [CGRect] = []
            func collect(_ element: Element) {
                if element.children.isEmpty, element.frame.width > 0, element.frame.height > 0 {
                    bones.append(CGRect(x: element.frame.minX + element.style.offsetX, y: element.frame.minY + element.style.offsetY, width: element.frame.width, height: element.frame.height))
                }
                element.children.forEach(collect)
            }
            body.children.forEach(collect)
            return bones
        }

        func publishRows(_ keys: [Int]) {
            publish(keys.map { Flow.post(key: $0) })
        }

        func publishAvatars(_ avatars: [Value]) {
            stub.avatars?(.list(avatars))
            _ = runtime.flush()
        }

        func publishChrome(_ value: Value) {
            stub.chrome?(value)
            _ = runtime.flush()
        }

        func publish(_ rows: [Value]) {
            stub.rows?(.list(rows))
            _ = runtime.flush()
        }

        func realizeRows() {
            for list in runtime.lazyForEaches {
                for index in 0..<list.rowCount { runtime.realize(list, row: index) }
            }
        }

        func element(_ id: String) -> Element? {
            realizeRows()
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
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func feed() throws -> Element {
            var found: Element? = runtime.root.style.id == "feed0" ? runtime.root : nil
            runtime.root.forEachDescendant { element in
                if element.style.id == "feed0" { found = element }
            }
            return try XCTUnwrap(found)
        }

        func activate(_ event: String, tab: Int = 0) throws {
            if event == "new-posts" {
                if let pill = element("news_pill\(tab)"), let action = pill.style.onTap {
                    runtime.perform(action: action, on: pill)
                }
            } else {
                XCTAssertFalse(runtime.handle(event, []))
            }
            _ = runtime.flush()
        }

        private final class Stub {
            var pills: [Int: (Value) -> Void] = [:]
            var chrome: ((Value) -> Void)?
            var refresh: ((Value) -> Void)?
            var opens = 0
            var openedTabs: [Int] = []
            var rows: ((Value) -> Void)?
            var avatars: ((Value) -> Void)?
            var rowSubscriptions = 0
            var rowActions: [[Value]] = []
            var feedbackActions: [[Value]] = []
            var interestActions: [[Value]] = []
            var postActions: [[Value]] = []
            var menuEvents: [String] = []
            var menu: [LoomMenuItem] = []
            var menuReply: ((Value) -> Void)?
        }
    }
}

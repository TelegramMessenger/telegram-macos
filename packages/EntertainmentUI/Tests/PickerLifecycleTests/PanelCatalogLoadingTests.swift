import LoomCore
import PickerLifecycle
import XCTest

final class PanelCatalogLoadingTests: XCTestCase {
    private func loading() throws -> PanelCatalogLoading { PanelCatalogLoading(run: try PickerDocument.runner("picker.loading")) }

    func testEachPickerReadsItsOwnCatalog() throws {
        let loading = try loading()
        let emoji = loading.mode("emoji")
        XCTAssertEqual([emoji.builtin, emoji.groupPack, emoji.reactionsFirst, emoji.templateOnly], [true, true, false, false])
        XCTAssertEqual([emoji.categoryFeed, emoji.sendPayload, emoji.topReactions, emoji.recentReactions], ["emoji", "pack", "topReactions", "recentReactions"])
        XCTAssertEqual(emoji.orderedLists, [])
        XCTAssertNil(emoji.extraSource)
        XCTAssertNil(emoji.analytics)
        let status = loading.mode("status")
        XCTAssertEqual([status.categoryFeed, status.sendPayload, status.extraSource], ["status", "gift", "iconStatus"])
        XCTAssertEqual(status.orderedLists, ["featuredStatus", "recentStatus", "uniqueStarGifts"])
        let tags = loading.mode("defaultTags")
        XCTAssertEqual([tags.builtin, tags.groupPack, tags.reactionsFirst], [false, false, true])
        XCTAssertEqual([tags.topReactions, tags.recentReactions, tags.categoryFeed], ["defaultTagReactions", "defaultTagReactions", ""])
        let icon = loading.mode("backgroundIcon")
        XCTAssertTrue(icon.templateOnly)
        XCTAssertEqual(icon.analytics, "app.emoji_picker")
    }

    func testASmallCatalogComesBeforeTheFullOne() throws {
        let loading = try loading()
        let emoji = loading.load(mode: "emoji", defersFullSet: true, hasLists: false)
        XCTAssertEqual([emoji.initialLimit, emoji.fullLimit], [2000, 40000])
        XCTAssertTrue(emoji.waitForReveal)
        XCTAssertEqual([emoji.upgradeDelay, emoji.featuredDelay], [1, 1])
        XCTAssertFalse(loading.load(mode: "emoji", defersFullSet: true, hasLists: true).waitForReveal)
        XCTAssertEqual(loading.load(mode: "quickReaction", defersFullSet: false, hasLists: true).initialLimit, 500)
        let reactions = loading.load(mode: "reactions", defersFullSet: false, hasLists: true)
        XCTAssertNil(reactions.initialLimit)
        XCTAssertEqual([reactions.reactionPreviewLimit, reactions.reactionPreviewBudget], [500, 40000])
    }

    func testFeaturedSetsWaitOnTheFirstShowUnlessALinkNeedsThem() throws {
        let plan = try loading().load(mode: "emoji", defersFullSet: false, hasLists: false)
        func stage(_ active: Bool, _ warm: Bool, linked: Bool = false) -> String {
            let next = plan.featuredStage(active: active, warm: warm, linked: linked)
            return next.action.rawValue + (next.warm ? " warm" : "")
        }
        XCTAssertEqual([stage(false, false), stage(true, false), stage(false, true), stage(true, true)], ["idle", "placeholder warm", "idle warm", "fetch warm"])
        XCTAssertEqual([stage(false, false, linked: true), stage(true, false, linked: true)], ["idle", "fetch warm"])
    }

    func testTheStatusPickerSkipsThePreviewLimit() throws {
        let loading = try loading()
        XCTAssertNil(loading.premium(status: true).previewLimit)
        XCTAssertEqual(loading.premium(status: false).previewLimit, 500)
        XCTAssertEqual(loading.premium(status: false).fullLimit, 40000)
    }

    func testWithoutItsDocumentNothingIsLoaded() {
        let loading = PanelCatalogLoading(run: { _, _ in LoomRecord() }), plan = loading.load(mode: "emoji", defersFullSet: true, hasLists: false)
        XCTAssertEqual(plan.fullLimit, 0)
        XCTAssertNil(plan.initialLimit)
        let next = plan.featuredStage(active: true, warm: true, linked: false)
        XCTAssertEqual(next.action, .idle)
        XCTAssertTrue(next.warm)
        XCTAssertFalse(loading.mode("emoji").builtin)
    }
}

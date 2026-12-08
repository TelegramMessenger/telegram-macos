import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PremiumBoardingFeaturesFlowTests: XCTestCase {
    private final class Calls {
        var events: [String] = []
    }

    private func screen(_ calls: Calls, initial: String, accept: Int = 40, width: Int = 380, enabled: Bool = true, shimmer: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("PremiumUI/Sources/PremiumUI/Loom")
        let source = try String(contentsOf: folder.appendingPathComponent("premium.features.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("premiumFeatures.back") { _, _ in calls.events.append("back") }
        libraries.implementAction("premiumFeatures.accept") { _, _ in calls.events.append("accept") }
        libraries.implementAction("ui.pass") { _, _ in calls.events.append("pass") }
        libraries.implement("premiumFeatures.limitInfoSpans") { args in
            guard args.first == .string("Reserve up to 20 t.me/username links") else { return .null }
            return .list([
                .record(["text": .string("Reserve up to 20 ")]),
                .record(["text": .string("t.me/username"), "color": .string("#2481cc")]),
                .record(["text": .string(" links")]),
            ])
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomScreenBuild.moduleFiles(root: folder))
        XCTAssertEqual(document.meta["analytics"], .string("premium.feature"))
        XCTAssertEqual(document.meta["background"], .string("clear"))
        let strings = [
            "Premium.Boarding.Download.Title": "Faster Download Speed",
            "Premium.Boarding.Download.Info": "No more limits on the speed.",
            "Premium.Boarding.Stories.Title": "Upgraded Stories",
            "Premium.Boarding.Stories.Info": "Priority order, stealth mode and more.",
            "PremiumBoarding.Business.TelegramBusiness": "Telegram Business",
            "PremiumBoarding.Business.TelegramBusiness.Info": "Upgrade your account with business features.",
            "Premium.Boarding.Double.GroupsAndChannels": "Groups and Channels",
            "Premium.Boarding.Double.GroupsAndChannels.Info": "Join up to %@ channels",
            "Premium.Boarding.Double.PinnedChats": "Pinned Chats",
            "Premium.Boarding.Double.PinnedChats.Info": "Pin up to %@ chats",
            "Premium.Boarding.Double.PublicLinks": "Public Links",
            "Premium.Boarding.Double.PublicLinks.Info": "Reserve up to %@ t.me/username links",
            "PremiumBoarding.Stories.PriorityOrder.Title": "Priority Order",
            "PremiumBoarding.Stories.PriorityOrder.Info": "Get more views as your stories are always displayed first.",
            "PremiumBoarding.Stories.StealthMode.Title": "Stealth Mode",
            "PremiumBoarding.Stories.StealthMode.Info": "Hide the fact that you viewed other people's stories.",
            "PremiumBoarding.Business.Location": "Location",
            "PremiumBoarding.Business.Location.Info": "Display the location of your business on your account.",
        ]
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
        runtime.set("data", .record([
            "width": .int(width),
            "height": .int(530),
            "initial": .string(initial),
            "accept": .record([
                "height": .int(accept),
                "title": .string("Subscribe for $4.99 per month"),
                "enabled": .bool(enabled),
                "kind": .string(shimmer ? "subscribe" : "ok"),
            ]),
            "phone": .record(["x": .double(72), "width": .double(236), "height": .double(486)]),
            "text": .string("#000000ff"),
            "background": .string("#ffffffff"),
            "dots": .string("#999999cc"),
            "limits": .record([
                "channels": .int(1000), "pins": .int(10), "publicLinks": .int(20), "savedGifs": .int(200),
                "favoriteStickers": .int(200), "bio": .int(140), "captions": .int(2048),
                "folders": .int(20), "chatsInFolder": .int(200), "uploadBytes": .int(2097152000),
            ]),
            "free": .record([
                "channels": .int(500), "pins": .int(5), "publicLinks": .int(10), "savedGifs": .int(25),
                "favoriteStickers": .int(5), "bio": .int(70), "captions": .int(1024),
                "folders": .int(10), "chatsInFolder": .int(100), "accounts": .int(3),
            ]),
            "limitColors": .record(["channels": .string("#5ba0ff"), "pinnedChats": .string("#798aff"), "publicLinks": .string("#ad83fa")]),
            "surface": .string("#f4f4f4ff"),
            "gray": .string("#999999ff"),
            "border": .string("#eeeeeeff"),
        ]))
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ root: Element) -> [Element] {
        [root] + root.children.flatMap(elements)
    }

    private func ids(_ runtime: LoomRuntime) -> Set<String> {
        _ = runtime.flush()
        return Set(elements(runtime.root).map { $0.style.id }.filter { !$0.isEmpty })
    }

    private func media(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        return elements(runtime.root).filter { $0.kind == .media }.map { $0.style.image }
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        return elements(runtime.root).map { $0.style.text }
    }

    func testOpensOnTheRequestedFeatureWithItsDemoTitleAndSubscribeButton() throws {
        let runtime = try screen(Calls(), initial: "faster_download")
        XCTAssertTrue(ids(runtime).contains("faster_download"))
        XCTAssertEqual(media(runtime), ["premiumFeatures:slide:faster_download:video:fasterStars:top"])
        _ = try accept(runtime)
        XCTAssertTrue(texts(runtime).contains("Faster Download Speed"))
        XCTAssertTrue(texts(runtime).contains("No more limits on the speed."))
    }

    func testDoubledLimitsSlideIsTheLoomListWithFreeAndPremiumValues() throws {
        let runtime = try screen(Calls(), initial: "double_limits")
        XCTAssertTrue(ids(runtime).contains("limits"))
        XCTAssertEqual(media(runtime), [])
        let all = texts(runtime)
        for text in ["Groups and Channels", "Join up to 1000 channels", "500", "1000", "Pinned Chats", "Pin up to 10 chats", "5", "10"] {
            XCTAssertTrue(all.contains(text), text)
        }
    }

    func testDoubledLimitsKeepsLegacyDecorativeLinkColor() throws {
        let runtime = try screen(Calls(), initial: "double_limits")
        let all = elements(runtime.root)
        let spans = all.flatMap { $0.style.spans.asList ?? [] }
        let urlSpan = try XCTUnwrap(spans.compactMap { span -> LoomRecord? in
            guard case let .record(record) = span, record["text"]?.asString == "t.me/username" else { return nil }
            return record
        }.first)
        XCTAssertEqual(urlSpan["color"]?.asString, "#2481cc")
        XCTAssertNil(urlSpan["link"])
        let row = try XCTUnwrap(all.first { $0.style.accessibilityLabel == "Public Links" })
        XCTAssertTrue(row.style.accessibilityValue.text.hasPrefix("Reserve up to 20 t.me/username links"))
    }

    func testDoubledLimitsTextHasTheLegacyMeasuredWidth() throws {
        final class TextWidthMeasurer: TextMeasurer {
            var proposals: [String: Set<CGFloat>] = [:]

            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
                let text = (element.style.spans.asList ?? []).compactMap { span -> String? in
                    guard case let .record(record) = span else { return nil }
                    return record["text"]?.asString
                }.joined()
                let label = text.isEmpty ? element.style.text : text
                proposals[label, default: []].insert(maxWidth)
                return CGSize(width: min(maxWidth, 100), height: 16)
            }

            func imageSize(_ element: Element) -> CGSize { .zero }
        }

        for width in [320, 380, 440] {
            let runtime = try screen(Calls(), initial: "double_limits", width: width)
            let measurer = TextWidthMeasurer()
            LayoutEngine(measurer: measurer).layout(runtime.root, in: CGSize(width: width, height: 530))
            for label in ["Groups and Channels", "Join up to 1000 channels", "Reserve up to 20 t.me/username links"] {
                XCTAssertEqual(measurer.proposals[label]?.max(), CGFloat(width - 50), label)
            }
        }
    }

    private func images(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        return elements(runtime.root).filter { $0.kind == .image }.map { $0.style.image }
    }

    func testStoriesAndBusinessSlidesAreLoomListsWithIconTitleAndInfo() throws {
        let runtime = try screen(Calls(), initial: "stories")
        XCTAssertTrue(ids(runtime).contains("extra"))
        XCTAssertEqual(media(runtime), [])
        XCTAssertEqual(images(runtime).filter { $0.hasPrefix("premium-features:extra:") }, [
            "premium-features:extra:priority", "premium-features:extra:stealth", "premium-features:extra:highQuality",
            "premium-features:extra:permanentViews", "premium-features:extra:expiratationDuration", "premium-features:extra:saveToGallery",
            "premium-features:extra:longerCaption", "premium-features:extra:linksAndFormating",
        ])
        let stories = texts(runtime)
        for text in ["Upgraded Stories", "Priority Order", "Get more views as your stories are always displayed first.", "Stealth Mode", "Hide the fact that you viewed other people's stories."] {
            XCTAssertTrue(stories.contains(text), text)
        }
        let row = try XCTUnwrap(elements(runtime.root).first { $0.style.accessibilityLabel == "Priority Order" })
        XCTAssertEqual(row.style.accessibilityValue, .string("Get more views as your stories are always displayed first."))
        XCTAssertTrue(runtime.handle("next", [.string("slides"), .int(0)]))
        XCTAssertEqual(images(runtime).filter { $0.hasPrefix("premium-features:extra:") }, [
            "premium-features:extra:business_location", "premium-features:extra:business_hours", "premium-features:extra:business_quick_replies",
            "premium-features:extra:business_greeting_messages", "premium-features:extra:business_away_messages",
            "premium-features:extra:business_intro", "premium-features:extra:business_links",
        ])
        XCTAssertTrue(texts(runtime).contains("Telegram Business"))
        XCTAssertFalse(texts(runtime).contains("Priority Order"))
    }

    func testWithoutASubscribeButtonThereIsNoAcceptButton() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers", accept: 0)
        XCTAssertEqual(media(runtime), ["premiumFeatures:carousel", "premiumFeatures:carouselEffects"])
        XCTAssertFalse(ids(runtime).contains("accept"))
    }

    private func carousel(_ runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        return try XCTUnwrap(elements(runtime.root).first { $0.kind == .media && $0.style.image == "premiumFeatures:carousel" })
    }

    private func scroll(_ runtime: LoomRuntime, dx: Double = 0, dy: Double = 0, phase: String = "", momentum: Bool = false, precise: Bool = true) {
        XCTAssertTrue(runtime.handle("carouselScroll", [.double(dx), .double(dy), .string(phase), .bool(momentum), .bool(precise)]))
        _ = runtime.flush()
    }

    private func position(_ runtime: LoomRuntime) -> Double {
        _ = runtime.flush()
        return runtime.value(of: "position")?.asDouble ?? .nan
    }

    func testStickersCarouselDocumentOwnsThePositionAndBothMediaFollowIt() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers")
        XCTAssertEqual(position(runtime), 0, accuracy: 1e-9)
        scroll(runtime, dy: -100, phase: "began")
        XCTAssertEqual(position(runtime), 0.05, accuracy: 1e-9)
        let layer = try carousel(runtime)
        XCTAssertEqual(layer.style.value, 0.05, accuracy: 1e-9)
        XCTAssertEqual(layer.style.accessibilityRole, "image")
        XCTAssertEqual(layer.style.accessibilityLabel, "VoiceOver.Common.Sticker")
        let effects = try XCTUnwrap(elements(runtime.root).first { $0.kind == .media && $0.style.image == "premiumFeatures:carouselEffects" })
        XCTAssertEqual(effects.style.value, 0.05, accuracy: 1e-9)
        XCTAssertEqual(effects.style.accessibilityRole, "none")
        XCTAssertNotNil(elements(runtime.root).first { $0.style.onScroll != nil })
    }

    func testStickersCarouselWheelMathMatchesTheLegacyScrollView() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers")
        scroll(runtime, dy: 40, phase: "began")
        scroll(runtime, dy: 40, phase: "changed")
        XCTAssertEqual(position(runtime), 0.96, accuracy: 1e-9)
        scroll(runtime, dy: -60, phase: "changed")
        scroll(runtime, dy: -60, phase: "ended")
        XCTAssertEqual(position(runtime), 0.02, accuracy: 1e-9)
        scroll(runtime, dy: -10, momentum: true)
        XCTAssertEqual(position(runtime), 0.025, accuracy: 1e-9)
    }

    func testStickersCarouselMouseWheelCountsTenPointsPerLine() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers")
        scroll(runtime, dy: -3, precise: false)
        XCTAssertEqual(position(runtime), 0.015, accuracy: 1e-9)
        scroll(runtime, dy: 3, precise: false)
        scroll(runtime, dy: 3, precise: false)
        XCTAssertEqual(position(runtime), 0.985, accuracy: 1e-9)
    }

    func testStickersCarouselPositionStaysAfterLeavingAndReturning() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers")
        scroll(runtime, dy: -200, phase: "began")
        let moved = position(runtime)
        XCTAssertTrue(runtime.handle("next", [.string("slides"), .int(9)]))
        XCTAssertTrue(runtime.handle("prev", [.string("slides"), .int(10)]))
        XCTAssertEqual(position(runtime), moved, accuracy: 1e-9)
        XCTAssertEqual(try carousel(runtime).style.value, moved, accuracy: 1e-9)
    }

    func testStickersCarouselHorizontalSwipeFlipsThePageLikeTheSlider() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers")
        scroll(runtime, dx: -5, dy: 1, phase: "began")
        scroll(runtime, dx: -30, dy: 1, phase: "changed")
        scroll(runtime, dx: -30, dy: 1, phase: "changed")
        scroll(runtime, phase: "ended")
        _ = runtime.flush()
        XCTAssertEqual(position(runtime), 0, accuracy: 1e-9)
        XCTAssertEqual(runtime.value(of: "page"), .int(10))
        XCTAssertEqual(runtime.value(of: "dir"), .string("pushFromRight"))
    }

    func testStickersCarouselShortHorizontalSwipeAndMomentumDoNothing() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers")
        scroll(runtime, dx: 10, phase: "began")
        scroll(runtime, dx: 30, phase: "changed")
        scroll(runtime, phase: "ended")
        scroll(runtime, dx: 60, dy: 4, momentum: true)
        XCTAssertEqual(position(runtime), 0, accuracy: 1e-9)
        XCTAssertEqual(runtime.value(of: "page"), .int(-1))
    }

    func testStickersCarouselHorizontalSwipeToTheRightGoesToThePreviousPage() throws {
        let runtime = try screen(Calls(), initial: "premium_stickers")
        scroll(runtime, dx: 5, phase: "began")
        scroll(runtime, dx: 60, phase: "changed")
        scroll(runtime, phase: "ended")
        XCTAssertEqual(runtime.value(of: "page"), .int(8))
        XCTAssertEqual(runtime.value(of: "dir"), .string("pushFromLeft"))
    }

    private func accept(_ runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        return try XCTUnwrap(elements(runtime.root).first { $0.style.id == "accept" })
    }

    func testAcceptButtonIsDrawnWithItsTitleAndRunsTheLibraryAction() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: "faster_download")
        let button = try accept(runtime)
        XCTAssertEqual(button.style.accessibilityLabel, "Subscribe for $4.99 per month")
        XCTAssertFalse(button.style.disabled)
        XCTAssertTrue(texts(runtime).contains("Subscribe for $4.99 per month"))
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(calls.events, ["accept"])
    }

    func testDisabledAcceptButtonIsDimmedAndInert() throws {
        let runtime = try screen(Calls(), initial: "faster_download", enabled: false)
        let button = try accept(runtime)
        XCTAssertTrue(button.style.disabled)
        XCTAssertEqual(button.style.opacity, 0.7, accuracy: 0.001)
    }

    func testOnlyTheSubscribeButtonShimmers() throws {
        let subscribe = try accept(try screen(Calls(), initial: "stories"))
        let ok = try accept(try screen(Calls(), initial: "stories", shimmer: false))
        XCTAssertEqual(elements(subscribe).filter { $0.style.keyframes != nil }.count, 1)
        XCTAssertTrue(elements(ok).filter { $0.style.keyframes != nil }.isEmpty)
    }

    func testVideoSlidesDrawThePhoneFrameAboveTheNativeDemo() throws {
        let runtime = try screen(Calls(), initial: "faster_download")
        let frame = try XCTUnwrap(elements(runtime.root).first { $0.kind == .image && $0.style.image == "premium-features:phone" })
        XCTAssertTrue(frame.style.aboveNatives)
        XCTAssertEqual(frame.style.accessibilityRole, "none")
        XCTAssertEqual(frame.style.offsetX, 72)
        XCTAssertEqual(frame.style.offsetY, 20)
        let bottom = try screen(Calls(), initial: "more_upload")
        let bottomFrame = try XCTUnwrap(elements(bottom.root).first { $0.kind == .image && $0.style.image == "premium-features:phone" })
        XCTAssertTrue(bottomFrame.style.aboveNatives)
        XCTAssertEqual(bottomFrame.style.offsetX, 72)
        XCTAssertEqual(bottomFrame.style.offsetY, -150)
        let stickers = try screen(Calls(), initial: "premium_stickers")
        XCTAssertFalse(elements(stickers.root).contains { $0.style.image == "premium-features:phone" })
    }

    func testPagingWrapsLikeTheLegacySlider() throws {
        let runtime = try screen(Calls(), initial: "stories")
        XCTAssertTrue(runtime.handle("prev", [.string("slides"), .int(0)]))
        _ = runtime.flush()
        XCTAssertTrue(ids(runtime).contains("stories"))
        XCTAssertTrue(runtime.handle("next", [.string("slides"), .int(0)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "page"), .int(1))
        XCTAssertEqual(runtime.value(of: "dir"), .string("pushFromRight"))
        XCTAssertTrue(ids(runtime).contains("business"))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        XCTAssertTrue(runtime.handle("key", [.string("left")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "page"), .int(32))
        XCTAssertEqual(runtime.value(of: "dir"), .string("pushFromRight"))
        XCTAssertTrue(ids(runtime).contains("rich_formatting"))
        XCTAssertTrue(runtime.handle("key", [.string("right")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "page"), .int(0))
        XCTAssertEqual(runtime.value(of: "dir"), .string("pushFromLeft"))
        XCTAssertTrue(runtime.handle("next", [.string("slides"), .int(32)]))
        XCTAssertEqual(runtime.value(of: "page"), .int(0))
        XCTAssertTrue(runtime.handle("page", [.string("slides"), .int(5)]))
        XCTAssertEqual(runtime.value(of: "page"), .int(5))
        XCTAssertEqual(runtime.value(of: "dir"), .string("pushFromRight"))
    }

    func testOtherKeysPassAndBackCallsTheLibrary() throws {
        let calls = Calls()
        let runtime = try screen(calls, initial: "stories")
        _ = runtime.handle("key", [.string("up")])
        XCTAssertEqual(calls.events, ["pass"])
        let back = try XCTUnwrap(elements(runtime.root).first { $0.style.accessibilityLabel == "VoiceOver.Common.Back" && $0.style.onTap != nil })
        runtime.perform(action: try XCTUnwrap(back.style.onTap), on: back)
        XCTAssertEqual(calls.events, ["pass", "back"])
    }
}

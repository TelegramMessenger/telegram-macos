import XCTest
import AppKit
import ColorPalette
import TGUIKit
import LoomUI
import MetalEngine
import InlineStickerLayer
import InputDataUI
import TelegramTheme
import TelegramUtils
import TelegramCore
import Postbox
@testable import PeerInfoUI
@testable import PeerMediaUI

final class TextAndLabelRowTests: XCTestCase {
    private static let longText = Array(repeating: "Plan like an adult, believe like a child, and keep every promise.", count: 6).joined(separator: " ")

    private let width: CGFloat = 420

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        LinkHooks.install(LinkHooks(callbackLink: { link, _ in link }, globalLinkExecutor: { TextViewInteractions() }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { link, _ in link }, linkPayload: { $0 as? String }, detectLinks: { _, _ in }))
    }

    private func container(_ row: NSView) -> NSView {
        return row.subviews.first(where: { $0 is PeerInfoRowContainerView })!
    }

    func testProfileCardUsesCompactRowGeometry() {
        let size = NSSize(width: width, height: 50)
        let item = TextAndLabelItem(size, stableId: 0, label: "username", copyMenuText: "Copy", text: "@preview", context: nil, viewType: .singleItem, profileStyle: true)
        let standard = TextAndLabelItem(size, stableId: 1, label: "username", copyMenuText: "Copy", text: "@preview", context: nil, viewType: .singleItem)
        _ = item.makeSize(width, oldWidth: 0)
        _ = standard.makeSize(width, oldWidth: 0)
        XCTAssertEqual(item.height, standard.height)
        XCTAssertEqual(item.labelY, standard.labelY)
        XCTAssertEqual(item.textY, standard.textY)
        XCTAssertEqual(item.viewType.innerInset.left, standard.viewType.innerInset.left)
        XCTAssertEqual(item.viewType.innerInset.right, standard.viewType.innerInset.right)
        XCTAssertEqual((item.displayedValueText.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, FontSize.title)
        XCTAssertEqual(item.blockWidth, PeerInfoCardAppearance.cardWidth(for: width))
    }

    func testMouseHeldGiftGrowsInPlaceAndFollowsThePointer() throws {
        let orbit = ProfileOrbit(ids: ["gift"], keepsHeldGiftCentered: true)
        orbit.bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        orbit.center = CGPoint(x: 500, y: 400)
        orbit.cruise = 0
        let interval = 1.0 / 60.0
        var time = 0.0
        func tick(_ count: Int) throws -> ProfileOrbitMoment {
            var moments: [ProfileOrbitMoment] = []
            for _ in 0 ..< count {
                time += interval
                moments = orbit.step(dt: interval, now: time, pulse: .silence)
            }
            return try XCTUnwrap(moments.first)
        }
        let initial = try tick(1)
        orbit.bounds.origin.x = initial.position.x - 5
        XCTAssertEqual(orbit.drag(translation: .zero, from: initial.position, now: time), .grabbed("gift"))
        let held = try tick(38)
        XCTAssertTrue(held.held)
        XCTAssertGreaterThan(held.radius, initial.radius * 2)
        XCTAssertEqual(held.position.x, initial.position.x, accuracy: 0.01)
        XCTAssertEqual(held.position.y, initial.position.y, accuracy: 0.01)

        let offset = CGSize(width: 72, height: -30)
        _ = orbit.drag(translation: offset, from: initial.position, now: time)
        let dragged = try tick(50)
        XCTAssertEqual(dragged.position.x, initial.position.x + offset.width, accuracy: 0.2)
        XCTAssertEqual(dragged.position.y, initial.position.y + offset.height, accuracy: 0.2)
        XCTAssertEqual(orbit.release(translation: offset, velocity: CGSize(width: 450, height: -160), now: time), .released("gift"))
        let flying = try tick(2)
        XCTAssertFalse(flying.held)
        XCTAssertGreaterThan(hypot(flying.position.x - dragged.position.x, flying.position.y - dragged.position.y), 1)

        XCTAssertEqual(orbit.drag(translation: .zero, from: flying.position, now: time), .grabbed("gift"))
        let grabbedAgain = try tick(2)
        XCTAssertEqual(grabbedAgain.position.x, flying.position.x, accuracy: 0.01)
        XCTAssertEqual(grabbedAgain.position.y, flying.position.y, accuracy: 0.01)
        XCTAssertEqual(orbit.release(translation: .zero, velocity: .zero, now: time), .tapped("gift"))
    }

    func testMouseHeldGiftLandsBeforeResumingItsOrbit() throws {
        for reduceMotion in [false, true] {
            let orbit = ProfileOrbit(ids: ["gift"], keepsHeldGiftCentered: true)
            orbit.center = CGPoint(x: 400, y: 300)
            orbit.bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
            orbit.reduceMotion = reduceMotion
            orbit.setAngles(["gift": 3.7])
            let satellite = try XCTUnwrap(orbit.satellites.first)
            let frame = 1.0 / 60.0
            var time = 0.0
            let pulse = ProfileOrbitPulse(on: 1, energy: 1)
            func tick() throws -> ProfileOrbitMoment {
                time += frame
                return try XCTUnwrap(orbit.step(dt: frame, now: time, pulse: pulse).first)
            }

            let initial = try tick()
            XCTAssertLessThan(initial.z, 0)
            XCTAssertEqual(orbit.drag(translation: .zero, from: initial.position, now: time), .grabbed("gift"))
            var held = initial
            for _ in 0 ..< 42 {
                held = try tick()
            }
            let releaseAngle = satellite.angle
            XCTAssertGreaterThan(held.radius, initial.radius * 2)
            XCTAssertEqual(orbit.release(translation: .zero, velocity: CGSize(width: 25, height: 25), now: time), .released("gift"))
            XCTAssertTrue(satellite.landing)
            var landing = held
            var lowestY = held.position.y
            for _ in 0 ..< 75 {
                guard satellite.landing else { break }
                landing = try tick()
                lowestY = max(lowestY, landing.position.y)
                XCTAssertEqual(satellite.angle, releaseAngle, accuracy: 0.0001)
                XCTAssertEqual(landing.position.x, held.position.x, accuracy: 0.01)
            }
            XCTAssertFalse(satellite.landing)
            XCTAssertFalse(landing.held)
            XCTAssertLessThan(landing.radius, held.radius * 0.6)
            XCTAssertEqual(landing.position.y, held.position.y, accuracy: 3)
            if reduceMotion {
                XCTAssertEqual(lowestY, held.position.y, accuracy: 0.01)
            } else {
                XCTAssertGreaterThan(lowestY - held.position.y, 8)
                XCTAssertLessThan(lowestY - held.position.y, 18)
                XCTAssertGreaterThan(lowestY - landing.position.y, 5)
            }
            for _ in 0 ..< 60 {
                _ = try tick()
            }
            XCTAssertGreaterThan(satellite.angle - releaseAngle, 0.05)
        }
    }

    func testSharedGiftOrbitSpinsGrabsThrowsAndSeparatesTaps() throws {
        let orbit = ProfileOrbit(ids: ["gift"])
        orbit.center = CGPoint(x: 210, y: 140)
        orbit.bounds = CGRect(x: 0, y: 0, width: 420, height: 260)
        let pulse = ProfileOrbitPulse()
        var time = 0.0
        func tick(_ frames: Int) -> ProfileOrbitMoment? {
            var moment: ProfileOrbitMoment?
            for _ in 0 ..< frames {
                time += 1.0 / 60.0
                moment = orbit.step(dt: 1.0 / 60.0, now: time, pulse: pulse).first
            }
            return moment
        }
        let initial = try XCTUnwrap(tick(1))
        let spinning = try XCTUnwrap(tick(30))
        XCTAssertGreaterThan(hypot(spinning.position.x - initial.position.x, spinning.position.y - initial.position.y), 10)
        XCTAssertEqual(orbit.hitTest(spinning.position), "gift")
        XCTAssertEqual(orbit.drag(translation: .zero, from: spinning.position, now: time), .grabbed("gift"))
        XCTAssertEqual(orbit.release(translation: .zero, velocity: .zero, now: time), .tapped("gift"))

        let home = try XCTUnwrap(tick(30))
        XCTAssertEqual(orbit.drag(translation: .zero, from: home.position, now: time), .grabbed("gift"))
        let movement = CGSize(width: 135, height: 100)
        _ = orbit.drag(translation: movement, from: home.position, now: time)
        let held = try XCTUnwrap(tick(20))
        XCTAssertTrue(held.held)
        XCTAssertGreaterThan(held.radius, home.radius)
        XCTAssertGreaterThan(held.z, 0)
        XCTAssertGreaterThan(hypot(held.position.x - home.position.x, held.position.y - home.position.y), 20)
        XCTAssertEqual(orbit.release(translation: movement, velocity: CGSize(width: 440, height: 100), now: time), .released("gift"))
        let released = try XCTUnwrap(tick(16))
        XCTAssertFalse(released.held)
        XCTAssertGreaterThan(hypot(held.position.x - released.position.x, held.position.y - released.position.y), 10)

        let blank = CGPoint(x: 10, y: 12)
        XCTAssertEqual(orbit.drag(translation: .zero, from: blank, now: time), .spinStarted)
        let angle = try XCTUnwrap(orbit.satellites.first).angle
        _ = orbit.drag(translation: CGSize(width: 75, height: 0), from: blank, now: time)
        XCTAssertGreaterThan(abs(try XCTUnwrap(orbit.satellites.first).angle - angle), 0.4)
        orbit.cancelTouch()
        XCTAssertFalse(orbit.hasTouch)
    }

    func testProfileBubbleHasTransparentCenterAndTintedRim() {
        let canvas = View(frame: CGRect(x: 0, y: 0, width: 84, height: 84))
        let base = NSColor(srgbRed: 0.64, green: 0.36, blue: 0.55, alpha: 1)
        canvas.backgroundColor = base
        let blank = ViewSnapshot.render(canvas)
        let bubble = ProfileGiftBubbleLayer(tint: NSColor(srgbRed: 0.52, green: 0.91, blue: 0.66, alpha: 1))
        bubble.position = CGPoint(x: 42, y: 42)
        canvas.layer?.addSublayer(bubble)
        let painted = ViewSnapshot.render(canvas)
        func pixel(_ image: PixelBuffer, x: Int, y: Int) -> [UInt8] {
            let offset = ((y * 2) * image.width + x * 2) * 4
            return Array(image.bytes[offset ..< offset + 4])
        }
        let centerDifference = zip(pixel(painted, x: 42, y: 42), pixel(blank, x: 42, y: 42)).map { pair in abs(Int(pair.0) - Int(pair.1)) }
        XCTAssertLessThanOrEqual(centerDifference.max() ?? 255, 6)
        XCTAssertEqual(pixel(painted, x: 5, y: 5), pixel(blank, x: 5, y: 5))
        let rimDifference = zip(pixel(painted, x: 68, y: 42), pixel(blank, x: 68, y: 42)).map { pair in abs(Int(pair.0) - Int(pair.1)) }
        XCTAssertGreaterThan(rimDifference.max() ?? 0, 15)
        XCTAssertGreaterThan(painted.differingPixels(from: blank), 1_000)
        if let proof = ProcessInfo.processInfo.environment["PEER_INFO_PROFILE_PROOF"] {
            painted.write(to: URL(fileURLWithPath: proof).appendingPathComponent("native-profile-bubble.png").path)
        }
    }

    func testColoredProfileCardAppearanceUpdatesModelTextColors() {
        let item = TextAndLabelItem(NSSize(width: width, height: 64), stableId: 0, label: "Username", copyMenuText: "Copy", text: "@preview", context: nil, viewType: .singleItem, profileStyle: true, profileShowsCopyButton: false, _copyToClipboard: {}, qrCode: { _ in })
        _ = item.makeSize(width, oldWidth: 0)
        let edge = NSColor(srgbRed: 173.0 / 255, green: 99.0 / 255, blue: 150.0 / 255, alpha: 1)
        let colors = PeerInfoCardAppearance(edge: edge)
        XCTAssertEqual((colors.fill.redComponent * 255).rounded(), 153, accuracy: 2)
        XCTAssertEqual((colors.fill.greenComponent * 255).rounded(), 82, accuracy: 2)
        XCTAssertEqual((colors.fill.blueComponent * 255).rounded(), 127, accuracy: 2)
        item.updateProfileText(colors)
        XCTAssertEqual(item.accessibilityFieldName, "username")
        XCTAssertEqual(item.displayedValueText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .white)
        item.updateProfileText(nil)
        XCTAssertEqual(item.displayedValueText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, theme.colors.text)
    }

    func testColoredProfileCardAppearanceUpdatesVerificationFooterTextColors() {
        let verification = NSMutableAttributedString(string: "This channel was verified by Telegram.", attributes: [.font: NSFont.normal(11.5), .foregroundColor: theme.colors.listGrayText])
        let item = PeerInfoSectionTextItem.make(NSSize(width: width, height: 32), stableId: 0, text: .attributed(verification), viewType: .textBottomItem)
        _ = item.makeSize(width, oldWidth: 0)
        XCTAssertEqual(item.source.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, theme.colors.listGrayText)
        let edge = NSColor(srgbRed: 105.0 / 255, green: 122.0 / 255, blue: 136.0 / 255, alpha: 1)
        let colors = PeerInfoCardAppearance(edge: edge)
        item.updateProfileText(colors)
        XCTAssertEqual(item.source.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, colors.label)
        XCTAssertNotEqual(item.source.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, theme.colors.listGrayText)
        item.updateProfileText(nil)
        XCTAssertEqual(item.source.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, theme.colors.listGrayText)
    }

    func testProfileBackdropCanOpenBeforeColorsArrive() {
        let backdrop = PeerInfoBackgroundView(frame: NSRect(x: 0, y: 0, width: 390, height: 640))
        backdrop.usesProfileGradient = true
        XCTAssertEqual(backdrop.profileGradientColor(at: 0).alphaComponent, 0)
        XCTAssertEqual(backdrop.profileGradientColor(at: 437).alphaComponent, 0)

        backdrop.gradient = [.clear, .clear]
        XCTAssertEqual(backdrop.profileGradientColor(at: 306).alphaComponent, 0)

        let edge = NSColor(srgbRed: 173.0 / 255, green: 99.0 / 255, blue: 150.0 / 255, alpha: 1)
        backdrop.gradient = [NSColor(white: 0.75, alpha: 1), edge]
        backdrop.layout()
        let bottom = backdrop.profileGradientColor(at: 437).usingColorSpace(.sRGB)
        XCTAssertEqual(bottom?.alphaComponent, 1)
        XCTAssertEqual(bottom?.redComponent ?? 0, edge.redComponent, accuracy: 0.005)

        backdrop.gradient = []
        XCTAssertEqual(backdrop.profileGradientColor(at: 306).alphaComponent, 0)
    }

    func testSharedMediaTabSelectionTintRefreshesWithoutAnotherLayout() throws {
        let previousGlass = System.liquidGlass
        defer { System.liquidGlass = previousGlass }
        System.liquidGlass = false

        let frame = CGRect(x: 0, y: 0, width: 500, height: GlassTabsView.height)
        let tabs = GlassTabsView(frame: frame)
        tabs.apply(frame: frame, transition: .immediate)
        let clip = try XCTUnwrap(tabs.subviews.first { !($0 is LiquidGlassView) })
        let content = try XCTUnwrap(clip.subviews.first)
        let selection = try XCTUnwrap(content.subviews.first as? View)
        let standardTint = theme.colors.text.withAlphaComponent(theme.colors.isDark ? 0.1 : 0.075)
        XCTAssertEqual(selection.backgroundColor, standardTint)

        tabs.tintColor = NSColor(srgbRed: 0.23, green: 0.31, blue: 0.48, alpha: 1)
        XCTAssertEqual(selection.backgroundColor, NSColor.white.withAlphaComponent(0.15))

        tabs.tintColor = nil
        XCTAssertEqual(selection.backgroundColor, standardTint)
    }

    func testProfileMediaUsesDetailsWidthAndClearsTheBackground() {
        let frame = NSRect(x: 0, y: 0, width: 885, height: 660)
        let controller = ViewController()
        let bar = PeerMediaLoomTabsBar(controller: controller, tabs: .hidden, inContent: true, isProfileIntended: true, menuItems: { _ in [] })
        let container = SectionControllerView(frame: .zero)
        bar.attach(container: container)
        XCTAssertEqual(bar.contentFrame(frame).width, PeerInfoCardAppearance.cardWidth(for: frame.width))
        XCTAssertEqual(bar.backgroundColor, .clear)
        XCTAssertEqual(container._backgroundColor, .clear)
        let appearance = PeerInfoCardAppearance(edge: NSColor(srgbRed: 0.23, green: 0.31, blue: 0.48, alpha: 1))
        bar.profileAppearance = appearance
        XCTAssertEqual(bar.profileAppearance, appearance)
        bar.profileAppearance = nil
        XCTAssertNil(bar.profileAppearance)
    }

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    private func waitUntil(timeout: TimeInterval = 5.0, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }

    func testProfileNavigationContainerStaysBehindTheLivePlayerHeader() {
        let size = CGSize(width: 620, height: 700)
        let rect = CGRect(origin: .zero, size: size)
        let window = Window(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let profile = ProfileHeaderTestController()
        let navigation = NavigationViewController(profile, window)
        navigation.loadViewIfNeeded(rect)
        window.contentView = navigation.view
        let header = NavigationHeader(52) { header, _, _ in
            let view = NavigationHeaderView(header)
            view.ready.set(.single(true))
            return (view, 52)
        }
        navigation.set(header: header)
        window.orderBack(nil)
        drainMainQueue()
        let original = navigation.view.convert(profile.view.bounds, from: profile.view)
        XCTAssertEqual(original.size, size)

        header.show(false, contextObject: ())
        waitUntil { abs(profile.navigationHeaderOverflow - 52) <= 0.5 }
        XCTAssertEqual(profile.navigationHeaderOverflow, 52, accuracy: 0.5)
        XCTAssertEqual(navigation.view.convert(profile.view.bounds, from: profile.view), original)

        header.hide(false)
        XCTAssertEqual(profile.navigationHeaderOverflow, 0, accuracy: 0.5)
        XCTAssertEqual(navigation.view.convert(profile.view.bounds, from: profile.view), original)
    }

    func testMissingProfilePaletteUsesStableColor() {
        let colors = PeerNameColors.defaultValue
        let fallback = PeerNameColors.Colors(main: NSColor(rgb: 0xcc5049))
        for dark in [false, true] {
            XCTAssertEqual(colors.getProfile(.blue, dark: dark), fallback)
            XCTAssertEqual(colors.getProfile(.blue, dark: dark, subject: .palette), fallback)
            XCTAssertEqual(colors.getProfile(.blue, dark: dark, subject: .stories), fallback)
        }
        let serverColor = PeerNameColor.other(42)
        XCTAssertEqual(colors.getProfile(serverColor, fallbackToRawColor: false), fallback)
        XCTAssertEqual(colors.getProfile(serverColor, subject: .palette, fallbackToRawColor: false), fallback)
        let customColor: UInt32 = 0x4b89be
        XCTAssertEqual(colors.getProfile(.other(Int32(customColor))), .init(main: NSColor(customColor)))
    }

    func testProfileTitleMovesWithContentThenStaysPinnedInBothDirections() {
        let navigation = NSRect(x: 20, y: 12, width: 520, height: 64)
        let titleHeight: CGFloat = 17
        let statusHeight: CGFloat = 16
        let pinnedTop: CGFloat = 26.5
        let inlineTops = [pinnedTop + 72, pinnedTop + 36, pinnedTop + 18, pinnedTop, pinnedTop - 1, pinnedTop - 40]
        func placement(_ inlineTop: CGFloat) -> (top: CGFloat, progress: CGFloat, pinned: Bool) {
            PeerInfoHeaderStack.titlePlacement(inlineTop: inlineTop, navigation: navigation, titleHeight: titleHeight,
                                               statusHeight: statusHeight, backingScale: 2)
        }
        let placements = inlineTops.map(placement)
        XCTAssertEqual(placements.map(\.top), [pinnedTop + 72, pinnedTop + 36, pinnedTop + 18, pinnedTop, pinnedTop, pinnedTop])
        XCTAssertEqual(placements.map(\.progress), [0, 0, 0.5, 1, 1, 1])
        XCTAssertEqual(placements.map(\.pinned), [false, false, false, true, true, true])
        let reverse = inlineTops.reversed().map(placement)
        XCTAssertEqual(reverse.map(\.top), Array(placements.map(\.top).reversed()))
        XCTAssertEqual(reverse.map(\.progress), Array(placements.map(\.progress).reversed()))
        XCTAssertEqual(PeerInfoHeaderStack.navigationTitleSpacing, 2)
        let inline = PeerInfoHeaderStack.titlePlacement(inlineTop: -30, navigation: nil, titleHeight: titleHeight,
                                                        statusHeight: statusHeight, backingScale: 2)
        XCTAssertEqual(inline.top, -30)
        XCTAssertEqual(inline.progress, 0)
    }

    func testNavigationBlurAndGiftsFollowTheCollapseContinuously() {
        let navigation = NSRect(x: 20, y: 12, width: 520, height: 64)
        let titleHeight: CGFloat = 17
        let statusHeight: CGFloat = 16
        let pinnedTop: CGFloat = 26.5
        let fade = PeerInfoHeaderStack.navigationBackdropFadeDistance
        func blur(_ inlineTop: CGFloat) -> CGFloat {
            PeerInfoHeaderStack.navigationBackdropAlpha(inlineTop: inlineTop, navigation: navigation, titleHeight: titleHeight,
                                                         statusHeight: statusHeight, backingScale: 2)
        }
        XCTAssertEqual(blur(pinnedTop + fade + 40), 0)
        XCTAssertEqual(blur(pinnedTop + fade), 0)
        XCTAssertEqual(blur(pinnedTop + fade / 2), 0.5)
        XCTAssertEqual(blur(pinnedTop), 1)
        XCTAssertEqual(blur(pinnedTop - 50), 1)
        XCTAssertEqual(PeerInfoHeaderStack.navigationBackdropAlpha(inlineTop: 0, navigation: nil, titleHeight: titleHeight,
                                                                    statusHeight: statusHeight, backingScale: 2), 0)
        let tops = stride(from: pinnedTop + fade + 20, through: pinnedTop - 20, by: -2).map { $0 }
        let down = tops.map(blur)
        for (previous, next) in zip(down, down.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next, previous)
            XCTAssertLessThanOrEqual(next - previous, 2 / fade + 0.0001)
        }
        XCTAssertEqual(tops.reversed().map(blur), down.reversed())

        let nameCenterY: CGFloat = 230
        let navigationHeight: CGFloat = 52
        func gifts(_ scroll: CGFloat) -> CGFloat {
            PeerInfoHeaderStack.giftCollapseFraction(scroll: scroll, nameCenterY: nameCenterY, navigationHeight: navigationHeight)
        }
        XCTAssertEqual(gifts(-30), 0)
        XCTAssertEqual(gifts(0), 0)
        XCTAssertEqual(gifts(nameCenterY - navigationHeight / 2), 1)
        XCTAssertEqual(gifts(1000), 1)
        let offsets = stride(from: CGFloat(0), through: 260, by: 4).map { $0 }
        let fractions = offsets.map(gifts)
        for (previous, next) in zip(fractions, fractions.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next, previous)
            XCTAssertLessThanOrEqual(next - previous, 4 / (nameCenterY - navigationHeight / 2) + 0.0001)
        }
    }

    func testTranslateActionIsHiddenInTheAccountsOwnProfile() {
        let me = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
        let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(3))
        func shown(_ peerId: PeerId, threadId: Int64? = nil, hidden: Bool = true, enabled: Bool = true) -> Bool {
            PeerInfoHeaderTranslateAction.isShown(peerId: peerId, accountPeerId: me, threadId: threadId, translationHidden: hidden, translateChats: enabled)
        }
        XCTAssertTrue(shown(other))
        XCTAssertFalse(shown(me))
        XCTAssertFalse(shown(me, hidden: true, enabled: true))
        XCTAssertFalse(shown(secret))
        XCTAssertFalse(shown(other, threadId: 5))
        XCTAssertFalse(shown(other, hidden: false))
        XCTAssertFalse(shown(other, enabled: false))
    }

    func testAvatarScaleKeepsTheAvatarCentreFixedForEitherAnchor() {
        for anchor in [CGPoint.zero, CGPoint(x: 0.5, y: 0.5)] {
            let root = CALayer()
            root.bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
            let avatar = CALayer()
            avatar.anchorPoint = anchor
            avatar.bounds = CGRect(x: 0, y: 0, width: 120, height: 120)
            avatar.position = CGPoint(x: 100 + anchor.x * 120, y: 50 + anchor.y * 120)
            root.addSublayer(avatar)
            let photo = CALayer()
            photo.anchorPoint = .zero
            photo.frame = avatar.bounds
            avatar.addSublayer(photo)
            let centre = CGPoint(x: 160, y: 110)
            for scale: CGFloat in [1, 1.05, 0.8, 0.4] {
                let transform = PeerInfoAvatarScale.transform(scale, size: avatar.bounds.size, anchorPoint: avatar.anchorPoint)
                avatar.transform = transform
                XCTAssertEqual(avatar.convert(CGPoint(x: 60, y: 60), to: root), centre)
                XCTAssertEqual(avatar.convert(CGPoint(x: 0, y: 0), to: root).x, centre.x - 60 * scale, accuracy: 0.0001)
                avatar.transform = CATransform3DIdentity
                avatar.sublayerTransform = transform
                XCTAssertEqual(photo.convert(CGPoint(x: 60, y: 60), to: root), centre)
                XCTAssertEqual(photo.convert(CGPoint(x: 0, y: 0), to: root).y, centre.y - 60 * scale, accuracy: 0.0001)
                avatar.sublayerTransform = CATransform3DIdentity
            }
        }
    }

    func testProfileMusicLightingCoversPaddedSurfaceBehindPlayer() throws {
        let size = CGSize(width: 620, height: 343)
        let window = Window(contentRect: CGRect(origin: CGPoint(x: 120, y: 120), size: size),
                            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        defer { window.close() }

        let color = NSColor(srgbRed: 0.25, green: 0.32, blue: 0.52, alpha: 1)
        let profile = ProfileHeaderTestController()
        let navigation = NavigationViewController(profile, window)
        navigation.loadViewIfNeeded(size.bounds)
        window.contentView = navigation.view
        let backdrop = PeerInfoBackgroundView(frame: size.bounds)
        backdrop.usesProfileGradient = true
        backdrop.gradient = [color, color]
        profile.view.addSubview(backdrop)
        let club = ProfileGiftDropLayer(pass: .club)
        backdrop.layer?.addSublayer(club)

        let header = NavigationHeader(52) { header, _, _ in
            let view = NavigationHeaderView(header)
            let glass = LiquidGlassView(frame: CGRect(x: 270, y: 12, width: 320, height: 40), cornerRadius: 20)
            view.addSubview(glass)
            glass.updateLayout(size: glass.frame.size, transition: .immediate)
            view.ready.set(.single(true))
            return (view, 52)
        }
        navigation.set(header: header)
        window.orderFrontRegardless()
        header.show(false, contextObject: ())
        defer { header.hide(false) }
        XCTAssertEqual(profile.navigationHeaderOverflow, 52)
        XCTAssertEqual(profile.view.bounds.size, size)

        let capture = try ProfileLightingWindowCapture(window: window, proofVariable: "PEER_INFO_PLAYER_SEAM_PROOF", prefix: "player-seam")
        func sample(_ image: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> NSColor {
            let scale = CGFloat(image.pixelsWide) / size.width
            return try XCTUnwrap(image.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
        }

        let idle = try capture.frame("idle")
        club.updateClub(frame: backdrop.bounds, avatar: CGRect(x: 180, y: 110, width: 90, height: 90),
                        night: 0.8, pulse: .silence, fallback: color, lights: [125, 26, 12, 1, 0, 0, 1])
        let baselineBlue = try sample(idle, x: 15, y: 69).blueComponent
        let playing = try capture.frame("playing") { try sample($0, x: 15, y: 69).blueComponent < baselineBlue * 0.82 }
        for x: CGFloat in [15, 605] {
            let ratios = try [16, 40, 43, 69].map { y in
                try sample(playing, x: x, y: CGFloat(y)).blueComponent / sample(idle, x: x, y: CGFloat(y)).blueComponent
            }
            XCTAssertLessThan(try XCTUnwrap(ratios.max()), 0.82, "The player and profile share the music dimming")
            XCTAssertLessThan(try XCTUnwrap(ratios.max()) - XCTUnwrap(ratios.min()), 0.05, "No edge at the IOSurface padding")
        }
        let giftLight = try sample(playing, x: 125, y: 26)
        let outside = try sample(playing, x: 125, y: 115)
        XCTAssertGreaterThan(giftLight.redComponent, outside.redComponent + 0.18)

        header.updateRealHeight(66, animated: false)
        XCTAssertEqual(profile.navigationHeaderOverflow, 66)
        let expanded = try capture.frame("expanded")
        XCTAssertEqual(try sample(expanded, x: 15, y: 16).blueComponent,
                       try sample(playing, x: 15, y: 16).blueComponent, accuracy: 0.02)

        club.clear()
        let restored = try capture.frame("restored") { try abs(sample($0, x: 15, y: 69).blueComponent - baselineBlue) < 0.02 }
        XCTAssertEqual(try sample(restored, x: 15, y: 16).blueComponent,
                       try sample(idle, x: 15, y: 16).blueComponent, accuracy: 0.02)
    }

    func testProfileMusicLightingContinuesBehindDialogs() throws {
        let size = CGSize(width: 940, height: 343)
        let window = Window(contentRect: CGRect(origin: CGPoint(x: 120, y: 120), size: size),
                            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        defer { window.close() }

        let color = NSColor(srgbRed: 0.25, green: 0.32, blue: 0.52, alpha: 1)
        let chatList = ProfileHeaderTestController(color: .white)
        chatList.insets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let profile = ProfileHeaderTestController(color: .white, backdropColors: [color, color])
        let navigation = NavigationViewController(profile, window)
        let split = LoomSplitView(frame: size.bounds)
        split.canChangeState = false
        window.contentView = split
        split.insertController(controller: chatList, proportion: SplitProportion(min: 300, max: 300), at: 0)
        split.insertController(controller: navigation, proportion: SplitProportion(min: 380, max: .greatestFiniteMagnitude), at: 1)
        window.orderFrontRegardless()
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(split.convert(profile.view.bounds, from: profile.view).minX, 300)

        let shared = try XCTUnwrap(profile.navigationBackdrop)
        let local = PeerInfoBackgroundView(frame: profile.view.bounds)
        local.usesProfileGradient = true
        local.gradient = [color, color]
        local.layer?.masksToBounds = true
        profile.view.addSubview(local)
        let localClub = ProfileGiftDropLayer(pass: .club)
        let sharedClub = SimpleLayer()
        localClub.cloneLayers = [sharedClub]
        local.layer?.addSublayer(localClub)
        shared.layer?.addSublayer(sharedClub)

        let capture = try ProfileLightingWindowCapture(window: window, proofVariable: "PEER_INFO_SIDEBAR_LIGHTING_PROOF", prefix: "sidebar-lighting")
        func sample(_ image: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> NSColor {
            let scaleX = CGFloat(image.pixelsWide) / size.width
            let scaleY = CGFloat(image.pixelsHigh) / size.height
            return try XCTUnwrap(image.colorAt(x: Int(x * scaleX), y: Int(y * scaleY))?.usingColorSpace(.sRGB))
        }
        let idle = try capture.frame("idle")
        let avatar = CGRect(x: 80, y: 38, width: 90, height: 90)
        let lights: [Float] = [8, 80, 18, 1, 0, 0, 1]
        func update(_ pulse: ProfileOrbitPulse) {
            localClub.updateClub(in: local, extendingTo: shared, mirror: sharedClub, avatar: avatar, night: 0.8, pulse: pulse, fallback: color, lights: lights)
        }
        update(.silence)
        XCTAssertEqual(localClub.frame, CGRect(x: -300, y: 0, width: size.width, height: size.height))
        XCTAssertEqual(sharedClub.frame, size.bounds)
        let baselineBlue = try sample(idle, x: 4, y: 180).blueComponent
        let playing = try capture.frame("playing") { try sample($0, x: 4, y: 180).blueComponent < baselineBlue * 0.82 }
        let dim = try sample(playing, x: 4, y: 180).blueComponent
        XCTAssertLessThan(dim, baselineBlue * 0.82)
        XCTAssertEqual(dim, try sample(playing, x: 500, y: 180).blueComponent, accuracy: 0.02)
        let scaleX = CGFloat(playing.pixelsWide) / size.width
        let dividerRow = Int(180 * CGFloat(playing.pixelsHigh) / size.height)
        for column in Int(296 * scaleX) ... Int(304 * scaleX) {
            let pixel = try XCTUnwrap(playing.colorAt(x: column, y: dividerRow)?.usingColorSpace(.sRGB))
            XCTAssertEqual(pixel.blueComponent, dim, accuracy: 0.025, "No lighting seam at pixel \(column)")
        }
        XCTAssertEqual(sharedClub.contentsRect, localClub.contentsRect)
        XCTAssertGreaterThan(try sample(playing, x: 100, y: 180).blueComponent, 0.98)

        let leftGlow = try sample(playing, x: 296, y: 80).redComponent
        let rightGlow = try sample(playing, x: 304, y: 80).redComponent
        XCTAssertGreaterThan(leftGlow, try sample(playing, x: 296, y: 180).redComponent + 0.2)
        XCTAssertEqual(leftGlow, rightGlow, accuracy: 0.05)

        update(ProfileOrbitPulse(on: 1, bass: 1))
        let bass = try capture.frame("bass") { try sample($0, x: 4, y: 180).blueComponent > dim + 0.035 }
        let bassBlue = try sample(bass, x: 4, y: 180).blueComponent
        XCTAssertGreaterThan(bassBlue, dim + 0.035)
        XCTAssertEqual(bassBlue, try sample(bass, x: 500, y: 180).blueComponent, accuracy: 0.02)

        localClub.hideClub()
        XCTAssertNil(sharedClub.contents)
        let restored = try capture.frame("restored") { try abs(sample($0, x: 4, y: 180).blueComponent - baselineBlue) < 0.02 }
        XCTAssertEqual(try sample(restored, x: 4, y: 180).blueComponent, baselineBlue, accuracy: 0.02)
        XCTAssertEqual(try sample(restored, x: 500, y: 180).blueComponent, baselineBlue, accuracy: 0.02)

        update(.silence)
        shared.removeFromSuperview()
        update(.silence)
        XCTAssertTrue(sharedClub.isHidden)
        XCTAssertEqual(localClub.frame, local.bounds)
    }

    func testProfilePushShowsItsBackdropUnderTheUnchangedChatPane() throws {
        let size = CGSize(width: 940, height: 580)
        let rect = CGRect(origin: .zero, size: size)
        let window = Window(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let chatList = ProfileHeaderTestController(color: .white)
        chatList.insets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let chat = ProfileHeaderTestController(color: .green)
        let top = NSColor(srgbRed: 0.20, green: 0.29, blue: 0.51, alpha: 1)
        let edge = NSColor(srgbRed: 0.17, green: 0.23, blue: 0.42, alpha: 1)
        let profile = ProfileHeaderTestController(backdropColors: [top, edge])
        let navigation = NavigationViewController(chat, window)
        let split = LoomSplitView(frame: rect)
        split.canChangeState = false
        window.contentView = split
        split.insertController(controller: chatList, proportion: SplitProportion(min: 300, max: 300), at: 0)
        split.insertController(controller: navigation, proportion: SplitProportion(min: 380, max: .greatestFiniteMagnitude), at: 1)
        window.orderBack(nil)
        split.layoutSubtreeIfNeeded()
        let before = split.convert(chat.view.bounds, from: chat.view)
        XCTAssertEqual(before, CGRect(x: 300, y: 0, width: 640, height: 580))

        navigation.push(profile, true)
        XCTAssertTrue(chat.view.window === window)
        XCTAssertEqual(chat.view.frame.minX, before.minX)
        waitUntil {
            !navigation.isLocked
                && navigation.controller === profile
                && split.convert(profile.view.bounds, from: profile.view) == before
                && chat.view.window == nil
        }
        XCTAssertTrue(navigation.controller === profile)
        XCTAssertEqual(split.convert(profile.view.bounds, from: profile.view), before)
        let panes = try XCTUnwrap(navigation.view.superview)
        XCTAssertTrue(panes.subviews.last === chatList.view)
        let left = try XCTUnwrap(split.hitTest(NSPoint(x: 90, y: 100)))
        let right = try XCTUnwrap(split.hitTest(NSPoint(x: 400, y: 100)))
        XCTAssertTrue(left === chatList.view || left.isDescendant(of: chatList.view))
        XCTAssertTrue(right === profile.view || right.isDescendant(of: profile.view))
        let backdrop = try XCTUnwrap(profile.navigationBackdrop)
        XCTAssertEqual(split.convert(backdrop.bounds, from: backdrop), rect)

        window.contentView = nil
        let snapshot = ViewSnapshot.render(split)
        func pixel(atX x: Int) -> [UInt8] {
            let offset = (200 * 2 * snapshot.width + x * 2) * 4
            return Array(snapshot.bytes[offset ..< offset + 4])
        }
        XCTAssertEqual(pixel(atX: 100), [255, 255, 255, 255])
        XCTAssertEqual(pixel(atX: 4), pixel(atX: 500))
        XCTAssertEqual(pixel(atX: 296), pixel(atX: 500))
        XCTAssertGreaterThan(pixel(atX: 500)[2], pixel(atX: 500)[0])
        if let proof = ProcessInfo.processInfo.environment["PEER_INFO_PROFILE_PROOF"] {
            snapshot.write(to: URL(fileURLWithPath: proof).appendingPathComponent("native-profile-backdrop-under-chats.png").path)
        }
        window.contentView = split
        window.orderBack(nil)

        navigation.invokeBack(animated: true, forceAnimated: true)
        XCTAssertTrue(navigation.controller === chat)
        XCTAssertTrue(panes.subviews.last === chatList.view)
        XCTAssertTrue(backdrop.window === window)
        waitUntil {
            !navigation.isLocked
                && profile.view.window == nil
                && backdrop.window == nil
                && split.convert(chat.view.bounds, from: chat.view) == before
        }
        XCTAssertEqual(split.convert(chat.view.bounds, from: chat.view), before)
        XCTAssertTrue(panes.subviews.last === chatList.view)
        XCTAssertNil(profile.view.window)
        XCTAssertNil(backdrop.window)
    }

    func testReplacingChatFromProfileUsesTheStandardSplitChatTransition() throws {
        let rect = CGRect(x: 0, y: 0, width: 940, height: 580)
        let window = Window(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let chatList = ProfileHeaderTestController(color: .white)
        let empty = ProfileHeaderTestController()
        let navigation = MajorNavigationController(ProfileNavigationTestChat.self, empty, window)
        let split = LoomSplitView(frame: rect)
        split.canChangeState = false
        window.contentView = split
        split.insertController(controller: chatList, proportion: SplitProportion(min: 300, max: 300), at: 0)
        split.insertController(controller: navigation, proportion: SplitProportion(min: 380, max: .greatestFiniteMagnitude), at: 1)
        window.orderBack(nil)
        split.layoutSubtreeIfNeeded()

        navigation.push(ProfileNavigationTestChat(color: .green))
        let ordinaryChat = ProfileNavigationTestChat(color: .green)
        navigation.push(ordinaryChat)
        XCTAssertEqual(ordinaryChat.incomingStyle, ViewControllerStyle.none)
        let chatFrame = split.convert(ordinaryChat.view.bounds, from: ordinaryChat.view)

        let profile = ProfileHeaderTestController(backdropColors: [.blue, .purple])
        navigation.push(profile)
        XCTAssertEqual(profile.incomingStyle, .push)
        waitUntil {
            !navigation.isLocked
                && navigation.controller === profile
                && profile.navigationBackdrop?.window != nil
                && ordinaryChat.view.window == nil
        }
        let backdrop = try XCTUnwrap(profile.navigationBackdrop)
        XCTAssertNotNil(backdrop.window)
        XCTAssertEqual(navigation.stackCount, 3)

        let nextChat = ProfileNavigationTestChat(color: .green)
        navigation.push(nextChat)
        XCTAssertEqual(nextChat.incomingStyle, ordinaryChat.incomingStyle)
        XCTAssertTrue(navigation.controller === nextChat)
        XCTAssertEqual(navigation.stackCount, 2)
        XCTAssertEqual(split.convert(nextChat.view.bounds, from: nextChat.view), chatFrame)
        XCTAssertTrue(navigation.view.superview?.subviews.last === chatList.view)
        waitUntil { backdrop.window == nil }
        XCTAssertNil(backdrop.window)
    }

    func testProfilePlayerMovesContentAndKeepsTheBackdropFixed() {
        let size = NSSize(width: 760, height: 660)
        let closed = PeerInfoCardAppearance.viewportLayout(size: size, cardInset: 0, headerHeight: 0, navigationHeight: 64)
        let playing = PeerInfoCardAppearance.viewportLayout(size: size, cardInset: 0, headerHeight: 52, navigationHeight: 64)
        XCTAssertEqual(closed.background, playing.background)
        XCTAssertEqual(closed.background, CGRect(origin: .zero, size: size))
        XCTAssertEqual(playing.content.minY - closed.content.minY, 52)
        XCTAssertEqual(playing.navigation.minY - closed.navigation.minY, 52)
        XCTAssertEqual(playing.content.maxY, closed.content.maxY)
        XCTAssertEqual(playing.navigation.maxY - playing.content.minY, 64)
    }

    func testProfilePlayerHoverMovesOnlyNavigationForStandaloneAndStackedHeaders() {
        let size = NSSize(width: 760, height: 660)
        for headerHeight: CGFloat in [52, 52 + 47, 52 + 47 + 47] {
            for cardInset: CGFloat in [0, 20] {
                let compact = PeerInfoCardAppearance.viewportLayout(size: size, cardInset: cardInset, headerHeight: headerHeight, navigationHeight: 64)
                let expanded = PeerInfoCardAppearance.viewportLayout(size: size, cardInset: cardInset, headerHeight: headerHeight, navigationOverflow: 14, navigationHeight: 64)
                XCTAssertEqual(expanded.content, compact.content)
                XCTAssertEqual(expanded.background, compact.background)
                XCTAssertEqual(expanded.navigation, compact.navigation.offsetBy(dx: 0, dy: 14))
            }
        }
    }

    func testProfileMessageTabsUseCoverColorsInBothDirectionsAndRestoreTheAppTheme() {
        let app = Appearance(language: appAppearance.language, presentation: theme.withUpdatedChatMode(false))
        let row = PeerInfoCardAppearance(edge: NSColor(srgbRed: 0.62, green: 0.38, blue: 0.23, alpha: 1)).mediaRowTheme
        let warm = PeerMediaProfileColors(backgroundColor: row.backgroundColor, textColor: row.textColor, accentColor: row.accentColor, borderColor: row.borderColor,
                                          grayForeground: row.grayForeground, grayTextColor: row.grayTextColor, selectedImage: row.selectedImage, unselectedImage: row.unselectedImage)
        let styled = sharedMediaAppearance(app, isEmbeddedInProfile: true, profileTheme: warm).presentation
        let colors = styled.colors
        XCTAssertTrue(styled.chat.pollOptionUnselectedImage(true, true, icons: styled.icons) === styled.icons.chatPollVoteUnselectedBubble_incoming)
        XCTAssertTrue(styled.chat.pollSquareUnselected(false, true, icons: styled.icons) === styled.icons.poll_square_unselected_outgoing)
        XCTAssertEqual(colors.bubbleBackground_incoming, warm.backgroundColor)
        XCTAssertEqual(colors.bubbleBackground_outgoing, [warm.backgroundColor])
        XCTAssertEqual(colors.textBubble_incoming, warm.textColor)
        XCTAssertEqual(colors.textBubble_outgoing, warm.textColor)
        XCTAssertEqual(colors.webPreviewActivityBubble_incoming, warm.accentColor)
        XCTAssertEqual(colors.webPreviewActivityBubble_outgoing, warm.accentColor)
        XCTAssertEqual(colors.greenBubble_incoming, app.presentation.colors.greenBubble_incoming)
        XCTAssertEqual(colors.redBubble_outgoing, app.presentation.colors.redBubble_outgoing)
        let reset = sharedMediaAppearance(app, isEmbeddedInProfile: true, profileTheme: nil).presentation
        XCTAssertTrue(reset.bubbled)
        XCTAssertEqual(reset.colors, app.presentation.colors)
        XCTAssertTrue(sharedMediaAppearance(app, isEmbeddedInProfile: false, profileTheme: warm) === app)
    }

    func testProfileMusicMeasuresItsCompactPillAtThePageWidth() throws {
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 123), partialReference: nil,
                                     resource: LocalFileMediaResource(fileId: 123), previewRepresentations: [],
                                     videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg",
                                     size: nil, attributes: [.Audio(isVoice: false, duration: 120, title: Self.longText, performer: "Artist", waveform: nil)],
                                     alternativeRepresentations: [])
        let music = PeerInfoProfileMusic()
        music.update(file: file, primaryText: .white, secondaryText: .white, backgroundColor: .blue, colorfull: true, compact: true, overPhoto: false)
        let width = PeerInfoCardAppearance.cardWidth(for: 440)
        XCTAssertGreaterThan(music.contentWidth, width)
        let record = music.record(size: CGSize(width: width, height: 24), scale: 2)
        XCTAssertEqual(record.data["w"]?.asDouble, Double(width))
        XCTAssertEqual(record.data["h"]?.asDouble, 24)
        XCTAssertTrue(record.texts.allSatisfy { $0.frame.maxX <= width })
    }

    func testProfileNavigationEdgeUsesWithinWindowBackdropAndPassesHitsThrough() throws {
        let bar = CGRect(x: 16, y: 52, width: 360, height: 64)
        let view = EdgeEffectView()
        view.isEventLess = true
        view.updateProfileNavigation(barFrame: bar, color: .blue, overPhoto: false, blurEnabled: true, transition: .immediate)

        let layers = try XCTUnwrap(view.layer?.sublayers)
        XCTAssertEqual(layers.count, 2)
        XCTAssertEqual(view.frame, CGRect(x: 16, y: 52, width: 360, height: 90))
        let capture = try XCTUnwrap(layers.first)
        XCTAssertEqual(capture.frame, CGRect(x: 0, y: 0, width: 360, height: 80))
        let filter = try XCTUnwrap(capture.filters?.first as? NSObject)
        XCTAssertEqual(filter.value(forKey: "inputRadius") as? CGFloat, 4)
        XCTAssertNil(view.hitTest(CGPoint(x: bar.midX, y: bar.midY)))

        view.updateProfileNavigation(barFrame: bar, color: .blue, overPhoto: false, blurEnabled: false, transition: .immediate)
        XCTAssertNil(capture.superlayer)
        XCTAssertEqual(view.layer?.sublayers?.count, 1)
    }

    func testProfileNavigationTintLetsTheCardShowThroughAndFadesAcrossTheBar() {
        let frame = CGRect(x: 0, y: 0, width: 240, height: 120)
        let background = NSColor(srgbRed: 0.27, green: 0.37, blue: 0.55, alpha: 1)
        let root = View(frame: frame)
        root.backgroundColor = background
        let card = View(frame: CGRect(x: 55, y: 0, width: 130, height: 120))
        card.backgroundColor = NSColor(srgbRed: 0.10, green: 0.18, blue: 0.32, alpha: 1)
        root.addSubview(card)
        let backdrop = EdgeEffectView()
        root.addSubview(backdrop)
        backdrop.updateProfileNavigation(barFrame: CGRect(x: 0, y: 0, width: 240, height: 64), color: background,
                                         overPhoto: false, blurEnabled: true, transition: .immediate)

        let rendered = ViewSnapshot.render(root, scale: 1) { _ in
            backdrop.layer?.sublayers?.first?.isHidden = true
        }
        func contrast(at y: Int) -> Int {
            let line = y * rendered.width * 4
            return Int(rendered.bytes[line + 20 * 4]) - Int(rendered.bytes[line + 120 * 4])
        }
        let cardContrast = contrast(at: 100)
        XCTAssertGreaterThan(contrast(at: 32), cardContrast / 2)
        XCTAssertGreaterThan(contrast(at: 55), contrast(at: 32) + 4)
        XCTAssertGreaterThan(contrast(at: 75), contrast(at: 55) + 4)
        XCTAssertLessThanOrEqual(abs(contrast(at: 86) - cardContrast), 2)
        if let proof = ProcessInfo.processInfo.environment["PEER_INFO_PROFILE_PROOF"] {
            rendered.write(to: URL(fileURLWithPath: proof).appendingPathComponent("native-profile-navbar-translucency.png").path)
        }
    }

    func testExpandedPhotoBlurReusesTheLowerPhotoPixelsUnderThePlayer() throws {
        let width = 64
        let height = 100
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        context.setFillColor(NSColor.blue.cgColor)
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))

        let photo = try XCTUnwrap(context.makeImage())
        let blurred = try XCTUnwrap(expandedPhotoBlur(photo))
        XCTAssertEqual(blurred.width, width * 2)
        XCTAssertEqual(blurred.height, Int(expandedPhotoBlurHeight(for: CGFloat(height))))
        let bitmap = NSBitmapImageRep(cgImage: blurred)
        let top = try XCTUnwrap(bitmap.colorAt(x: width, y: 2)?.usingColorSpace(.sRGB))
        let tail = try XCTUnwrap(bitmap.colorAt(x: width, y: blurred.height - 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(top.blueComponent, 0.9)
        XCTAssertGreaterThan(tail.redComponent, 0.9)
        XCTAssertLessThan(tail.blueComponent, 0.1)
    }

    func testBalancePillMeasuresItsTitleAmountAndChrome() {
        let tint = NSColor(srgbRed: 0.30, green: 0.39, blue: 0.71, alpha: 0.55)
        let balance = PeerInfoProfileBalance()
        balance.update(balance: 2_300_000_000, textColor: .white, iconColor: .white, backgroundColor: tint, colorfull: true, useGlass: true)
        let record = balance.record()
        XCTAssertEqual(balance.size.height, PeerInfoProfileBalance.height)
        XCTAssertGreaterThan(balance.size.width, PeerInfoProfileBalance.height)
        XCTAssertEqual(record.texts.count, 2)
        guard case let .record(glass)? = record.data["glass"] else { return XCTFail("Missing glass") }
        XCTAssertEqual(glass["radius"]?.asDouble, 10)
    }

    func testCoverPatternFadesInAtTheAvatarWhenReturningFromEdit() throws {
        let page = View(frame: CGRect(x: 0, y: 0, width: 1_032, height: 412))
        let host = SimpleLayer(frame: page.bounds)
        let row = View(frame: CGRect(x: 32, y: 24, width: 968, height: 340))
        let avatar = View(frame: CGRect(x: 424, y: 22, width: 120, height: 120))
        let pattern = PeerInfoSpawnEmojiView(frame: CGRect(x: 394, y: 0, width: 180, height: 180))
        page.addSubview(row)
        row.addSubview(avatar)
        row.addSubview(pattern)
        host.isHidden = true
        let transition = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeOut)
        transition.updateFrame(view: pattern, frame: pattern.frame.offsetBy(dx: 0, dy: 20))
        XCTAssertNotNil(pattern.layer?.animation(forKey: "position"))

        pattern.placeProfilePattern(in: host, transition: transition)
        pattern.updateProfilePattern(center: page.convert(CGPoint(x: avatar.bounds.midX, y: avatar.bounds.midY), from: avatar), scrollOffset: 0, headerHeight: row.bounds.height)
        host.isHidden = false
        pattern.placeProfilePattern(in: host, transition: transition)

        let glyphs = pattern.patternLayer
        XCTAssertNil(pattern.superview)
        XCTAssertTrue(glyphs.superlayer === host)
        XCTAssertEqual(host.sublayers?.count, 1)
        XCTAssertEqual(pattern.frame, host.bounds)
        XCTAssertEqual(glyphs.frame.origin, CGPoint(x: 516, y: 106))
        XCTAssertEqual(glyphs.sublayers?.count, 32)
        XCTAssertNil(glyphs.animation(forKey: "position"))
        XCTAssertNil(glyphs.animation(forKey: "bounds"))
        let fade = try XCTUnwrap(glyphs.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual(fade.fromValue as? NSNumber, 0)
        XCTAssertEqual(fade.toValue as? NSNumber, 1)

        pattern.removeProfilePattern(animated: false)
        XCTAssertNil(glyphs.superlayer)
        XCTAssertEqual(host.sublayers?.count ?? 0, 0)
        row.addSubview(pattern)
        pattern.restoreOwnPattern()
        XCTAssertTrue(glyphs.superlayer === pattern.layer)
    }

    func testCoverPatternGlyphsJoinTheLoomPageLayerTreeOnlyWhileThePatternIsOn() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 480, height: 800))
        let cover = SimpleLayer()
        page.installCover(pattern: cover, navigation: View(frame: .zero))
        page.attach(environment: environment, account: NSObject())
        let view = try XCTUnwrap(page.screen?.loomView)
        func descends(_ layer: CALayer) -> Bool {
            var current: CALayer? = layer
            while let next = current {
                if next === view.layer { return true }
                current = next.superlayer
            }
            return false
        }
        let colors = [NSColor(srgbRed: 0.3, green: 0.4, blue: 0.8, alpha: 1), NSColor(srgbRed: 0.2, green: 0.3, blue: 0.7, alpha: 1)]

        page.setProfileCover(gradient: colors, outerSize: page.bounds.size, pattern: true, nativeLighting: false)
        view.updateNow()
        XCTAssertTrue(descends(cover))
        XCTAssertEqual(cover.bounds.size, page.bounds.size)
        XCTAssertFalse(cover.isGeometryFlipped)

        let pattern = PeerInfoSpawnEmojiView(frame: CGRect(x: 150, y: 0, width: 180, height: 180))
        pattern.placeProfilePattern(in: cover, transition: .immediate)
        pattern.updateProfilePattern(center: CGPoint(x: 240, y: 120), scrollOffset: 0, headerHeight: 320)
        let glyphs = try XCTUnwrap(pattern.patternLayer.sublayers)
        XCTAssertEqual(glyphs.count, 32)
        XCTAssertTrue(glyphs.allSatisfy(descends))
        XCTAssertEqual(pattern.patternLayer.frame.origin, CGPoint(x: 240, y: 120))
        XCTAssertGreaterThan(glyphs.filter { $0.opacity > 0 }.count, 0)

        page.setProfileCover(gradient: colors, outerSize: page.bounds.size, pattern: false, nativeLighting: false)
        view.updateNow()
        XCTAssertFalse(descends(cover))
        XCTAssertFalse(glyphs.contains(where: descends))

        page.setProfileCover(gradient: colors, outerSize: page.bounds.size, pattern: true, nativeLighting: true)
        view.updateNow()
        XCTAssertTrue(descends(cover))
        XCTAssertTrue(glyphs.allSatisfy(descends))
    }

    func testCoverPatternGathersAroundTheMovingAvatarFromTheStartOfScroll() throws {
        let page = View(frame: CGRect(x: 0, y: 0, width: 800, height: 420))
        let pattern = PeerInfoSpawnEmojiView(frame: page.bounds)
        let scrollView = NSScrollView(frame: CGRect(x: 28, y: 56, width: 720, height: 364))
        let document = View(frame: CGRect(x: 0, y: 0, width: 720, height: 800))
        let avatar = View(frame: CGRect(x: 300, y: 22, width: 120, height: 120))
        page.addSubview(pattern)
        page.addSubview(scrollView)
        scrollView.documentView = document
        document.addSubview(avatar)
        let viewportFrame = pattern.frame
        func scroll(to offset: CGFloat) {
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: offset))
            pattern.updateProfilePattern(center: pattern.convert(CGPoint(x: avatar.bounds.midX, y: avatar.bounds.midY), from: avatar),
                                         scrollOffset: scrollView.contentView.bounds.minY, headerHeight: 320)
        }

        scroll(to: 0)
        let patternLayer = try XCTUnwrap(pattern.layer?.sublayers?.first)
        let glyph = try XCTUnwrap(patternLayer.sublayers?.first)
        let center = patternLayer.frame.origin
        let glyphFrame = glyph.frame
        XCTAssertEqual(glyphFrame.midY, -80)
        XCTAssertEqual(center, CGPoint(x: 388, y: 138))

        scroll(to: 1)
        XCTAssertEqual(pattern.frame, viewportFrame)
        XCTAssertEqual(patternLayer.frame.origin, CGPoint(x: center.x, y: center.y - 1))
        XCTAssertGreaterThan(glyph.frame.midY, glyphFrame.midY)
        let firstScrollFrame = glyph.frame

        scroll(to: 64)
        XCTAssertEqual(patternLayer.frame.origin, CGPoint(x: center.x, y: center.y - 64))
        XCTAssertGreaterThan(glyph.frame.midY, firstScrollFrame.midY)

        scroll(to: 240)
        XCTAssertEqual(patternLayer.frame.origin, CGPoint(x: center.x, y: center.y - 240))
        XCTAssertEqual(glyph.opacity, 0)

        scroll(to: 1)
        XCTAssertEqual(patternLayer.frame.origin, CGPoint(x: center.x, y: center.y - 1))
        XCTAssertEqual(glyph.frame, firstScrollFrame)

        scroll(to: 0)
        XCTAssertEqual(patternLayer.frame.origin, center)
        XCTAssertEqual(glyph.frame, glyphFrame)
        XCTAssertGreaterThan(glyph.opacity, 0)
    }

    func testExpandedPhotoFadesIntoTheBackgroundAndKeepsTheHeaderOrder() {
        let collapsed = PeerInfoHeaderStack(collapsedStatusCenterY: 197, expandedPhotoHeight: nil, extraNameHeight: 0, hasMusic: true, hasBalance: true)
        let expanded = PeerInfoHeaderStack(collapsedStatusCenterY: 197, expandedPhotoHeight: 450, extraNameHeight: 0, hasMusic: true, hasBalance: true)
        for stack in [collapsed, expanded] {
            XCTAssertEqual(stack.statusCenterY - stack.nameCenterY, 24)
            XCTAssertEqual(stack.musicY - stack.statusCenterY, 27)
            XCTAssertEqual(stack.balanceY - (stack.musicY + 24), 8)
            XCTAssertEqual(stack.actionsY - (stack.balanceY + 20), 20)
        }
        XCTAssertEqual(expanded.musicY + 12, 450)
        XCTAssertGreaterThan(expandedPhotoBlurHeight(for: 450), expanded.musicY + PeerInfoProfileMusic.height(colorful: true))
        let noPills = PeerInfoHeaderStack(collapsedStatusCenterY: 197, expandedPhotoHeight: 450, extraNameHeight: 22, hasMusic: false, hasBalance: false)
        XCTAssertEqual(noPills.actionsY, expanded.actionsY - 72)
        XCTAssertEqual(noPills.nameCenterY, expanded.nameCenterY - 11)

        let rect = CGRect(x: 0, y: 0, width: 180, height: 180)
        let view = View(frame: rect)
        view.backgroundColor = .blue
        let photo = View(frame: rect)
        photo.backgroundColor = .orange
        view.addSubview(photo)
        let mask = expandedPhotoFade(sharp: false)
        mask.frame = rect
        photo.layer?.mask = mask

        let snapshot = ViewSnapshot.render(view, scale: 1)
        func pixel(y: Int) -> [UInt8] {
            let offset = (y * snapshot.width + 90) * 4
            return Array(snapshot.bytes[offset ..< offset + 3])
        }
        XCTAssertGreaterThan(pixel(y: 20)[0], pixel(y: 20)[2])
        XCTAssertGreaterThan(pixel(y: 178)[2], pixel(y: 178)[0])
        XCTAssertGreaterThan(pixel(y: 168)[0], pixel(y: 178)[0])
        if let proof = ProcessInfo.processInfo.environment["PEER_INFO_PROFILE_PROOF"] {
            snapshot.write(to: URL(fileURLWithPath: proof).appendingPathComponent("native-expanded-profile-photo-fade.png").path)
        }
    }

    func testProfileTabsSwitchLookAtTheNavigationBar() {
        XCTAssertFalse(PeerInfoCardAppearance.tabsArePinned(paneTop: 580, scroll: 515.5, navigationBottom: 64))
        XCTAssertTrue(PeerInfoCardAppearance.tabsArePinned(paneTop: 580, scroll: 516, navigationBottom: 64))
        XCTAssertTrue(PeerInfoCardAppearance.tabsArePinned(paneTop: 580, scroll: 540, navigationBottom: 64))
        XCTAssertEqual(PeerInfoCardAppearance.cardWidth(for: 390), 350)
        XCTAssertEqual(PeerInfoCardAppearance.cardWidth(for: 800), 674)
    }

    func testProfileBioExpandsWithoutClippingText() {
        let item = TextAndLabelItem(NSSize(width: width, height: 64), stableId: 0, label: "bio", copyMenuText: "Copy", text: Self.longText, context: nil, viewType: .singleItem, profileStyle: true)
        _ = item.makeSize(width, oldWidth: 0)
        let collapsedHeight = item.height
        XCTAssertEqual(item.hasMore, true)
        XCTAssertEqual(item.valueLayout?.lines.count, 3)
        XCTAssertEqual(item.valueLayout?.string as String?, Self.longText)
        item.hasMore = nil
        XCTAssertGreaterThan(item.height, collapsedHeight)
        XCTAssertGreaterThan(item.valueLayout?.lines.count ?? 0, 3)
        XCTAssertGreaterThanOrEqual(item.height - item.textY, item.measuredValueSize.height + 10)
    }

}

private struct ProfileLightingWindowCapture {
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private let captureWindow: Capture
    let window: NSWindow
    let proofVariable: String
    let prefix: String

    init(window: NSWindow, proofVariable: String, prefix: String) throws {
        self.window = window
        self.proofVariable = proofVariable
        self.prefix = prefix
        let address = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        captureWindow = unsafeBitCast(address, to: Capture.self)
    }

    func frame(_ name: String, until presented: (NSBitmapImageRep) throws -> Bool = { _ in true }) throws -> NSBitmapImageRep {
        let deadline = Date(timeIntervalSinceNow: 2)
        let options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
        var bitmap: NSBitmapImageRep
        repeat {
            MetalEngine.shared.rootLayer.displayIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            guard let image = captureWindow(.null, CGWindowListOption.optionIncludingWindow.rawValue,
                                            UInt32(window.windowNumber), options.rawValue)?.takeRetainedValue() else {
                throw XCTSkip("WindowServer did not provide an image of the test window")
            }
            bitmap = NSBitmapImageRep(cgImage: image)
        } while try Date() < deadline && !presented(bitmap)
        if let path = ProcessInfo.processInfo.environment[proofVariable] {
            let output = URL(fileURLWithPath: path).appendingPathComponent("\(prefix)-\(name).png")
            try bitmap.representation(using: .png, properties: [:])?.write(to: output)
        }
        return bitmap
    }
}

private class ProfileHeaderTestController: ViewController {
    override var extendsBehindNavigationHeaders: Bool { true }
    override var barHeight: CGFloat { 0 }
    override var containerCornerRadius: CGFloat { 0 }
    override var navigationBackdrop: NSView? { backdrop }
    override var prefersImmediateStackReplacement: Bool {
        return backdrop != nil && (navigationController?.slotLeadingInset ?? 0) > 0
    }

    private(set) var incomingStyle: ViewControllerStyle?

    override func setToPreviousController(_ controller: ViewController, style: ViewControllerStyle) {
        incomingStyle = style
    }

    private let color: NSColor
    private let backdrop: PeerInfoBackgroundView?

    init(color: NSColor = .clear, backdropColors: [NSColor]? = nil) {
        self.color = color
        self.backdrop = backdropColors.map { colors in
            let view = PeerInfoBackgroundView(frame: .zero)
            view.usesProfileGradient = true
            view.gradient = colors
            view.isEventLess = true
            return view
        }
        super.init()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.background = color
        readyOnce()
    }
}

private final class ProfileNavigationTestChat: ProfileHeaderTestController {}

import AppKit
import GeneralRows
import Localization
import PeerMediaUI
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import PeerInfoUI

final class ProfileBusinessRowTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        LinkHooks.install(LinkHooks(callbackLink: { link, _ in link }, globalLinkExecutor: { TextViewInteractions() }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { link, _ in link }, linkPayload: { $0 as? String }, openAnyLink: { _ in }, detectLinks: { _, _ in }))
    }

    private let palette = PeerInfoCardAppearance(edge: NSColor(srgbRed: 0.33, green: 0.43, blue: 0.74, alpha: 1))

    private func row(for item: GeneralRowItem, width: CGFloat) throws -> (TableRowView, PeerInfoColoredRow, GeneralRowContainerView) {
        _ = item.makeSize(width, oldWidth: 0)
        let type = try XCTUnwrap(item.viewClass() as? TableRowView.Type)
        let row = type.init(frame: CGRect(x: 0, y: 0, width: width, height: item.height))
        row.set(item: item, animated: false)
        row.updateColors()
        row.layout()
        let colored = try XCTUnwrap(row as? PeerInfoColoredRow)
        return (row, colored, try XCTUnwrap(colored.profileCardContainer))
    }

    private func foreground(_ layout: TextViewLayout) -> NSColor? {
        layout.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }

    func testSharedMediaEmptyViewUsesTheProfilePaletteAndRestoresDefaults() {
        let size = CGSize(width: 390, height: 420)
        let row = PeerMediaEmptyRowView(frame: size.bounds)
        let standard = PeerMediaEmptyRowItem(size, tags: .photoOrVideo)
        let colored = PeerMediaEmptyRowItem(size, tags: .photoOrVideo, customTheme: palette.groupRowTheme)

        row.set(item: standard, animated: false)
        XCTAssertEqual(row.layer?.backgroundColor, theme.colors.listBackground.cgColor)
        XCTAssertEqual(foreground(standard.textLayout), theme.colors.grayText)

        row.set(item: colored, animated: false)
        XCTAssertEqual(row.layer?.backgroundColor, NSColor.clear.cgColor)
        XCTAssertEqual(foreground(colored.textLayout), palette.label)
        XCTAssertEqual(colored.accessibilityLabel, standard.accessibilityLabel)

        row.set(item: standard, animated: false)
        XCTAssertEqual(row.layer?.backgroundColor, theme.colors.listBackground.cgColor)
    }

    func testAllDayHoursUseTheSharedCardAndRestoreTheStandardPalette() throws {
        let size = CGSize(width: 800, height: 50)
        let hours = TelegramBusinessHours(timezoneId: "Asia/Tashkent", weeklyTimeIntervals: [.init(startMinute: 0, endMinute: 7 * 1_440)])
        let item = PeerInfoHoursRowItem(size, stableId: "hours", revealed: false, businessHours: hours, displayLocalTimezone: true,
                                        deviceZone: TimeZone(secondsFromGMT: 0)!, viewType: .innerItem, open: {}, toggleDisplayZoneTime: {})
        let (hoursRow, colored, card) = try row(for: item, width: size.width)
        XCTAssertTrue(item.isOpen)
        XCTAssertNil(item.displayZoneText)
        XCTAssertEqual(card.frame.width, 674)
        XCTAssertEqual(card.customCornerRadius, 26)
        let standard = ViewSnapshot.render(hoursRow, scale: 1)
        colored.setProfileAppearance(palette)
        palette.updateCard(card, screenY: 0, backdropAt: { _ in NSColor(srgbRed: 0.33, green: 0.43, blue: 0.74, alpha: 1) })
        XCTAssertEqual(foreground(item.titleLayout), palette.label)
        XCTAssertEqual(foreground(item.todayHoursLayout), palette.label)
        XCTAssertEqual(foreground(item.statusLayout), .white)
        let tinted = ViewSnapshot.render(hoursRow, scale: 1)
        XCTAssertGreaterThan(tinted.differingPixels(from: standard), 1_000)
        colored.setProfileAppearance(nil)
        XCTAssertEqual(foreground(item.statusLayout), theme.colors.greenUI)
        XCTAssertEqual(ViewSnapshot.render(hoursRow, scale: 1).differingPixels(from: standard), 0)

        if let path = ProcessInfo.processInfo.environment["PEER_INFO_BUSINESS_HOURS_PROOF"] {
            tinted.write(to: path)
        }
    }

    func testExpandedHoursFitNarrowWidthAndTheNextOpeningWrapsToMonday() throws {
        let size = CGSize(width: 390, height: 50)
        let utc = TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 23, minute: 45)))
        XCTAssertEqual(calendar.component(.weekday, from: date), 1)
        let hours = TelegramBusinessHours(timezoneId: "UTC", weeklyTimeIntervals: [.init(startMinute: 10, endMinute: 90), .init(startMinute: 120, endMinute: 240)])
        let item = PeerInfoHoursRowItem(size, stableId: "hours", revealed: true, businessHours: hours, displayLocalTimezone: true,
                                        date: date, deviceZone: TimeZone(secondsFromGMT: -7_200)!, viewType: .lastItem, open: {}, toggleDisplayZoneTime: {})
        let (hoursRow, colored, card) = try row(for: item, width: size.width)
        XCTAssertFalse(item.isOpen)
        XCTAssertEqual(item.todayHoursLayout.attributedString.string, strings().peerInfoBusinessHoursCurrentOpenInMinutesOther(25))
        XCTAssertNotNil(item.displayZoneText)
        XCTAssertEqual(item.days.count, 6)
        XCTAssertEqual(item.days.first?.hours.count, 2)
        let start = stringForShortTimestamp(hours: 22, minutes: 10)
        let end = stringForShortTimestamp(hours: 23, minutes: 30)
        XCTAssertEqual(item.days.first?.hours.first?.attributedString.string, "\(start) - \(end)")
        XCTAssertEqual(card.frame.width, 350)
        colored.setProfileAppearance(palette)
        hoursRow.layout()
        XCTAssertEqual(foreground(item.statusLayout), palette.label)
        let dayContainer = try XCTUnwrap(card.subviews.first { $0.subviews.count == 6 })
        XCTAssertGreaterThan(dayContainer.frame.width, 0)
        XCTAssertLessThanOrEqual(dayContainer.frame.maxY, card.bounds.height)
        for day in dayContainer.subviews {
            day.layout()
            for field in day.subviews {
                XCTAssertGreaterThanOrEqual(field.frame.minX, 0)
                XCTAssertLessThanOrEqual(field.frame.maxX, day.bounds.width)
                XCTAssertLessThanOrEqual(field.frame.maxY, day.bounds.height + 4)
            }
        }
        _ = item.makeSize(340, oldWidth: size.width)
        hoursRow.setFrameSize(CGSize(width: 340, height: item.height))
        hoursRow.layout()
        XCTAssertEqual(card.frame.width, 300)
        for day in dayContainer.subviews {
            day.layout()
            XCTAssertLessThanOrEqual(day.subviews.map { $0.frame.maxX }.max() ?? 0, day.bounds.width)
        }
        colored.setProfileAppearance(nil)
        XCTAssertEqual(foreground(item.statusLayout), theme.colors.redUI)
    }

    func testBusinessHoursCardStaysJoinedWhileChangingHeight() throws {
        let size = CGSize(width: 520, height: 500)
        let window = NSWindow(contentRect: size.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let table = TableView(frame: size.bounds)
        window.contentView = table
        let schedule = TelegramBusinessHours(timezoneId: "UTC", weeklyTimeIntervals: [.init(startMinute: 0, endMinute: 7 * 1_440)])
        func hours(_ revealed: Bool) -> PeerInfoHoursRowItem {
            let item = PeerInfoHoursRowItem(size, stableId: "hours", revealed: revealed, businessHours: schedule,
                                            displayLocalTimezone: true, viewType: .firstItem, open: {}, toggleDisplayZoneTime: {})
            _ = item.makeSize(size.width)
            return item
        }
        let closed = hours(false)
        let open = hours(true)
        let location = TextAndLabelItem(size, stableId: "location", label: "Location", copyMenuText: "Copy",
                                        text: "Example", context: nil, viewType: .lastItem, profileStyle: true)
        _ = table.addItem(item: closed)
        _ = table.addItem(item: location)
        window.orderFrontRegardless()
        func tick(_ delay: TimeInterval) {
            CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: delay))
        }
        tick(0.05)
        let document = try XCTUnwrap(table.documentView?.layer)
        let hoursRow = try XCTUnwrap(closed.view)
        let hoursCard = try XCTUnwrap((hoursRow as? PeerInfoColoredRow)?.profileCardContainer)
        let locationCard = try XCTUnwrap((location.view as? PeerInfoColoredRow)?.profileCardContainer)

        func presentedFrame(_ view: NSView, clipped: Bool = false) throws -> CGRect {
            let layer = try XCTUnwrap(view.layer)
            let presentation = try XCTUnwrap(layer.presentation())
            let reference = try XCTUnwrap(document.presentation())
            var bounds = presentation.bounds
            if let mask = presentation.mask as? CAShapeLayer, let path = mask.path {
                bounds = bounds.intersection(path.boundingBoxOfPath)
            }
            var result = presentation.convert(bounds, to: reference)
            if clipped, let parent = presentation.superlayer {
                result = result.intersection(parent.convert(parent.bounds, to: reference))
            }
            return result
        }

        func setHours(_ item: PeerInfoHoursRowItem) {
            table.merge(with: TableUpdateTransition(deleted: [], inserted: [], updated: [(0, item)], animated: true,
                                                     state: .none(nil), grouping: true, animateVisibleOnly: false))
        }

        func verifyJoin() throws {
            let first = try presentedFrame(hoursCard, clipped: true)
            let following = try presentedFrame(locationCard)
            XCTAssertEqual(first.maxY, following.minY, accuracy: 2)
        }

        try verifyJoin()
        setHours(open)
        tick(0.04)
        let expanding = try presentedFrame(hoursCard, clipped: true).height
        XCTAssertGreaterThan(expanding, closed.height + 2)
        XCTAssertLessThan(expanding, open.height - 2)
        try verifyJoin()
        tick(0.25)
        try verifyJoin()
        setHours(hours(false))
        tick(0.04)
        let collapsing = try presentedFrame(hoursCard, clipped: true).height
        XCTAssertGreaterThan(collapsing, closed.height + 2)
        XCTAssertLessThan(collapsing, open.height - 2)
        try verifyJoin()
        setHours(hours(true))
        tick(0.04)
        try verifyJoin()
        tick(0.25)
        try verifyJoin()
    }

    func testProfileCardsUseThePaletteIndependentlyOfLiquidGlass() throws {
        let originalTheme = theme
        let originalGlass = System.liquidGlass
        defer {
            System.liquidGlass = originalGlass
            telegramUpdateTheme(originalTheme, window: nil, animated: false)
        }
        let edge = NSColor(srgbRed: 0.33, green: 0.43, blue: 0.74, alpha: 1)
        let size = CGSize(width: 800, height: 50)
        let settings = System.liquidGlassAvailable ? [false, true] : [false]

        for glass in settings {
            System.liquidGlass = glass
            let settingsTheme = generateTheme(palette: originalTheme.colors, cloudTheme: nil, bubbled: false,
                                              fontSize: originalTheme.fontSize, wallpaper: originalTheme.wallpaper, liquidGlass: glass)
            telegramUpdateTheme(settingsTheme, window: nil, animated: false)
            XCTAssertEqual(theme.liquidGlass, glass)

            let groups = palette.groupRowTheme
            XCTAssertEqual(groups.backgroundColor, palette.fill)
            XCTAssertEqual(groups.textColor, .white)
            XCTAssertEqual(groups.borderColor, palette.separator)
            XCTAssertNil(groups.cardLayout)

            for (name, style, position) in [("Add Contact", blueActionButton, GeneralViewType.firstItem),
                                            ("Block User", redActionButton, GeneralViewType.lastItem)] {
                let item = PeerInfoActionRowItem(size, stableId: name, name: name, nameStyle: style,
                                                 viewType: position, customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
                let (actionRow, colored, card) = try row(for: item, width: size.width)
                let standard = ViewSnapshot.render(actionRow, scale: 1)

                colored.setProfileAppearance(palette)
                palette.updateCard(card, screenY: 0, backdropAt: { _ in edge })
                XCTAssertEqual(card.frame.width, 674)
                XCTAssertEqual(foreground(item.nameLayout), .white)
                XCTAssertEqual(actionRow.borderColor, groups.borderColor)
                let tinted = ViewSnapshot.render(actionRow, scale: 1)
                XCTAssertGreaterThan(tinted.differingPixels(from: standard), 1_000)
                let pixel = (tinted.height / 2 * tinted.width + Int(card.frame.maxX) - 32) * 4
                let expected = [groups.backgroundColor.redComponent, groups.backgroundColor.greenComponent, groups.backgroundColor.blueComponent]
                for (channel, component) in expected.enumerated() {
                    XCTAssertEqual(Double(tinted.bytes[pixel + channel]), Double(component * 255), accuracy: 3)
                }

                colored.setProfileAppearance(nil)
                XCTAssertEqual(foreground(item.nameLayout), style.foregroundColor)
                XCTAssertEqual(ViewSnapshot.render(actionRow, scale: 1).differingPixels(from: standard), 0)
            }
        }
    }

    func testBotActionAndFooterAlignWithProfileFieldsWhenResized() throws {
        let size = CGSize(width: 800, height: 50)
        let about = TextAndLabelItem(size, stableId: "about", label: "About", copyMenuText: "Copy", text: "Bot information",
                                     context: nil, viewType: .singleItem, profileStyle: true)
        let action = PeerInfoActionRowItem(size, stableId: "add", name: "Add To Group or Channel", nameStyle: blueActionButton, viewType: .singleItem)
        let footer = GeneralTextRowItem(size, stableId: "footer", text: "This bot is able to manage a group or channel.", viewType: .textBottomItem)
        XCTAssertEqual(action.blockWidth, 600)
        for item in [action as GeneralRowItem, footer] {
            PeerInfoCardAppearance.applyCardLayout(to: item)
            XCTAssertNil(item.customTheme)
            XCTAssertEqual(item.blockWidth, 674)
        }
        let actionRow = PeerInfoActionRowView(frame: .zero)
        let footerRow = GeneralTextRowView(frame: .zero)
        var previousWidth = size.width
        for width: CGFloat in [800, 390, 706, 714, 800] {
            for (row, item) in [(actionRow as TableRowView, action as GeneralRowItem), (footerRow, footer)] {
                _ = item.makeSize(width, oldWidth: previousWidth)
                row.setFrameSize(CGSize(width: width, height: item.height))
                row.set(item: item, animated: false)
                row.layout()
            }
            let (_, _, aboutCard) = try row(for: about, width: width)
            XCTAssertEqual(action.blockWidth, aboutCard.frame.width)
            XCTAssertEqual(actionRow.containerView.frame.minX, aboutCard.frame.minX)
            XCTAssertEqual(actionRow.containerView.frame.maxX, aboutCard.frame.maxX)
            XCTAssertEqual(actionRow.containerView.morphCornerRadius, aboutCard.morphCornerRadius)
            XCTAssertEqual(footer.blockWidth, aboutCard.frame.width)
            XCTAssertEqual(footerRow.textView.frame.minX, aboutCard.frame.minX + 14)
            XCTAssertEqual(action.viewType.innerInset.left, 14)
            XCTAssertEqual(action.viewType.innerInset.top, 12)
            previousWidth = width
        }
    }

    func testContactActionAndButtonOnlyBotRowsKeepTheSharedCard() throws {
        let size = CGSize(width: 800, height: 50)
        let action = PeerInfoActionRowItem(size, stableId: "block", name: "Block", nameStyle: redActionButton,
                                           viewType: .singleItem, customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
        let (actionRow, styledAction, actionCard) = try row(for: action, width: size.width)
        styledAction.setProfileAppearance(palette)
        XCTAssertEqual(foreground(action.nameLayout), .white)
        XCTAssertEqual(actionCard.frame.width, 674)
        XCTAssertEqual(actionRow.borderColor, palette.separator)
        styledAction.setProfileAppearance(nil)
        XCTAssertEqual(foreground(action.nameLayout), redActionButton.foregroundColor)

        var launched = false
        let bot = TextAndLabelItem(size, stableId: "app", label: "", copyMenuText: "", text: "", context: nil,
                                    viewType: .innerItem, profileStyle: true, canCopy: false, launchApp: { launched = true })
        XCTAssertEqual(bot.accessibilityRole, .button)
        XCTAssertTrue(bot.accessibilityPerformPress())
        XCTAssertTrue(launched)
        let (_, styledBot, botCard) = try row(for: bot, width: size.width)
        styledBot.setProfileAppearance(palette)
        let button = try XCTUnwrap(botCard.subviews.compactMap { $0 as? TextButton }.first)
        XCTAssertEqual(botCard.frame.width, 674)
        XCTAssertEqual(bot.height, 60)
        XCTAssertEqual(button.frame.midY, botCard.bounds.midY)
        XCTAssertEqual(button.frame.height, 40)
        XCTAssertEqual(button.frame.minX, 10)

        let aboutText = Array(repeating: "A long description of this bot.", count: 12).joined(separator: "\n")
        let about = TextAndLabelItem(size, stableId: "about", label: "About", copyMenuText: "Copy", text: aboutText, context: nil,
                                     viewType: .singleItem, profileStyle: true, launchApp: {})
        let (_, _, aboutCard) = try row(for: about, width: size.width)
        let aboutButton = try XCTUnwrap(aboutCard.subviews.compactMap { $0 as? TextButton }.first)
        let more = try XCTUnwrap(aboutCard.subviews.compactMap { $0 as? TextView }.first)
        XCTAssertEqual(aboutButton.frame.height, 40)
        XCTAssertEqual(aboutButton.frame.minX, 10)
        XCTAssertEqual(aboutButton.frame.maxY, aboutCard.bounds.maxY - 10)
        XCTAssertLessThan(more.frame.maxY, aboutButton.frame.minY)
    }
}

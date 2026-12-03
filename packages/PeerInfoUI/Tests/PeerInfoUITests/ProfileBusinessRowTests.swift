import AppKit
import Localization
import LoomUI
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
        LinkHooks.install(LinkHooks(callbackLink: { link, _ in link }, globalLinkExecutor: { TextViewInteractions() }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { link, _ in link }, linkPayload: { $0 as? String }, detectLinks: { _, _ in }))
    }

    private let palette = PeerInfoCardAppearance(edge: NSColor(srgbRed: 0.33, green: 0.43, blue: 0.74, alpha: 1))

    func testAddressOnlyCollapsedTextPreservesEveryLineAndTheCompleteCopySource() throws {
        let size = CGSize(width: 360, height: 50)
        let address = "175 Albany Street\nBridgeview Medical Offices\nBoston, MA 02118\nUse the west entrance."
        let item = PeerInfoAddressOnlyRowItem(size, stableId: "address", address: address, viewType: .singleItem)
        _ = item.makeSize(size.width, oldWidth: 0)
        let content = item.renderedText(appearance: nil)
        let layout = try XCTUnwrap(content.address)
        XCTAssertTrue(item.hasMore)
        XCTAssertEqual(layout.lines.count, 4)
        XCTAssertEqual(content.addressCaption.source.string, address)
        XCTAssertEqual(layout.string as String, address)
        XCTAssertEqual(item.geometry.address.height, layout.origins[2].y + 2)
        XCTAssertEqual(item.geometry.more?.width, try XCTUnwrap(content.more).size.width + 10)
        XCTAssertEqual(item.geometry.fade.size, CGSize(width: 120, height: 20))
        XCTAssertEqual(item.geometry.more?.maxY, item.height - item.viewType.innerInset.bottom + 3)
    }

    func testAddressOnlyExpansionRemainsExpandedWhenResizedAndRecolored() throws {
        let size = CGSize(width: 360, height: 50)
        let address = "ساحة البلدية، الدور الخامس\nالحي الشرقي، المدخل الجنوبي\nالطابق الرابع، الباب ١٨\nالبريد ٢٢٥١"
        let item = PeerInfoAddressOnlyRowItem(size, stableId: "address", address: address, viewType: .singleItem)
        _ = item.makeSize(size.width, oldWidth: 0)
        XCTAssertTrue(item.hasMore)
        let collapsedHeight = item.height
        item.expand()
        XCTAssertFalse(item.hasMore)
        XCTAssertNil(item.geometry.more)
        XCTAssertGreaterThan(item.height, collapsedHeight)
        _ = item.makeSize(210, oldWidth: size.width)
        XCTAssertNil(item.geometry.more)
        let neutral = try XCTUnwrap(item.renderedText(appearance: nil).address)
        let tinted = try XCTUnwrap(item.renderedText(appearance: palette).address)
        XCTAssertEqual(neutral.size, tinted.size)
        XCTAssertEqual(neutral.origins, tinted.origins)
        XCTAssertEqual(item.geometry.address.height, tinted.size.height)
        XCTAssertEqual(tinted.string as String, address)
    }

    func testAddressOnlyRetainsIndependentSelectionsWhenTheModelRebinds() throws {
        let size = CGSize(width: 360, height: 50)
        let address = "175 Albany Street\nBridgeview Medical Offices\nBoston, MA 02118\nUse the west entrance."
        func item(_ value: String) -> PeerInfoAddressOnlyRowItem {
            let model = PeerInfoAddressOnlyRowItem(size, stableId: "address", address: value, viewType: .singleItem)
            _ = model.makeSize(size.width, oldWidth: 0)
            return model
        }
        let original = item(address)
        let document = try PeerInfoLoomRowsItem.source.bundledDocument()
        let context = LoomUIContext(theme: .light) { $0 }
        let frame = CGRect(x: 0, y: 0, width: original.blockWidth, height: original.height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = PeerInfoAddressOnlyView(document: document, context: context)
        view.frame = frame
        window.contentView = view
        view.update(original, appearance: nil)

        let hosts = view.subviews.compactMap { $0 as? LoomView }
        let body = try XCTUnwrap(hosts.first { $0.element(id: "addressOnly/value") != nil })
        let more = try XCTUnwrap(hosts.first { $0.element(id: "addressOnly/more") != nil })
        let moreFrame = try XCTUnwrap(original.geometry.more)
        func click(_ type: NSEvent.EventType, point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 2, pressure: 1))
        }
        let bodyPoint = CGPoint(x: original.geometry.address.minX + 8, y: original.geometry.address.minY + 8)
        view.mouseDown(with: try click(.leftMouseDown, point: bodyPoint))
        view.mouseUp(with: try click(.leftMouseUp, point: bodyPoint))
        let morePoint = CGPoint(x: moreFrame.midX + PeerInfoAddressOnlyRowItem.moreLeadingInset, y: moreFrame.midY)
        more.mouseUp(with: try click(.leftMouseUp, point: morePoint))
        XCTAssertEqual(body.selectedText, address)
        let moreSelection = try XCTUnwrap(more.selectedText)
        XCTAssertFalse(moreSelection.isEmpty)
        XCTAssertTrue(try XCTUnwrap(more.nativeParagraphAttributedText?.string).contains(moreSelection))

        let same = item(address)
        view.update(same, appearance: palette)
        XCTAssertEqual(body.selectedText, address)
        XCTAssertEqual(more.selectedText, moreSelection)

        let changed = item(address + " Reception hours posted outside.")
        view.update(changed, appearance: palette)
        XCTAssertNil(body.selectedText)
        XCTAssertEqual(more.selectedText, moreSelection)

        changed.expand()
        view.update(changed, appearance: palette)
        XCTAssertNil(body.selectedText)
        XCTAssertNil(more.selectedText)
    }

    func testAllDayHoursModelUsesSharedCardLayout() {
        let size = CGSize(width: 800, height: 50)
        let hours = TelegramBusinessHours(timezoneId: "Asia/Tashkent", weeklyTimeIntervals: [.init(startMinute: 0, endMinute: 7 * 1_440)])
        let item = PeerInfoHoursRowItem(size, stableId: "hours", revealed: false, businessHours: hours, displayLocalTimezone: true,
                                        deviceZone: TimeZone(secondsFromGMT: 0)!, viewType: .innerItem, open: {}, toggleDisplayZoneTime: {})
        _ = item.makeSize(size.width, oldWidth: 0)
        XCTAssertTrue(item.isOpen)
        XCTAssertNil(item.displayZoneText)
        XCTAssertEqual(item.blockWidth, 674)
        XCTAssertEqual(item.cardLayout?.cornerRadius, 26)
        XCTAssertEqual(item.days.count, 6)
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
        _ = item.makeSize(size.width, oldWidth: 0)
        XCTAssertFalse(item.isOpen)
        XCTAssertEqual(item.todayHoursLayout.text, L.peerInfo.businessHoursCurrentOpenInMinutes(25))
        XCTAssertNotNil(item.displayZoneText)
        XCTAssertEqual(item.days.count, 6)
        XCTAssertEqual(item.days.first?.hours.count, 2)
        let start = stringForShortTimestamp(hours: 22, minutes: 10)
        let end = stringForShortTimestamp(hours: 23, minutes: 30)
        XCTAssertEqual(item.days.first?.hours.first?.text, "\(start) - \(end)")
        XCTAssertEqual(item.blockWidth, 350)
        let collapsed = PeerInfoHoursRowItem(size, stableId: "hours", revealed: false, businessHours: hours, displayLocalTimezone: true,
                                             date: date, deviceZone: TimeZone(secondsFromGMT: -7_200)!, viewType: .lastItem, open: {}, toggleDisplayZoneTime: {})
        _ = collapsed.makeSize(size.width, oldWidth: 0)
        XCTAssertGreaterThan(item.height, collapsed.height)
        XCTAssertEqual(item.resizeAnchor(previous: collapsed), .top)
        _ = item.makeSize(340, oldWidth: size.width)
        XCTAssertEqual(item.blockWidth, 300)
    }

    func testProfileCardsUseThePaletteIndependentlyOfLiquidGlass() {
        let originalTheme = theme
        let originalGlass = System.liquidGlass
        defer {
            System.liquidGlass = originalGlass
            telegramUpdateTheme(originalTheme, window: nil, animated: false)
        }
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
        }
    }

    func testBotActionAndFooterAlignWithProfileFieldsWhenResized() {
        let size = CGSize(width: 800, height: 50)
        let about = TextAndLabelItem(size, stableId: "about", label: "About", copyMenuText: "Copy", text: "Bot information",
                                     context: nil, viewType: .singleItem, profileStyle: true)
        let action = PeerInfoActionRowItem(size, stableId: "add", name: "Add To Group or Channel", nameStyle: blueActionButton, viewType: .singleItem)
        let footer = PeerInfoSectionTextItem.make(size, stableId: "footer", text: "This bot is able to manage a group or channel.", viewType: .textBottomItem)
        XCTAssertEqual(action.blockWidth, 600)
        for item in [action as PeerInfoRowItem, footer] {
            PeerInfoCardAppearance.applyCardLayout(to: item)
            XCTAssertNil(item.customTheme)
            XCTAssertEqual(item.blockWidth, 674)
        }
        var previousWidth = size.width
        for width: CGFloat in [800, 390, 706, 714, 800] {
            _ = about.makeSize(width, oldWidth: previousWidth)
            _ = action.makeSize(width, oldWidth: previousWidth)
            _ = footer.makeSize(width, oldWidth: previousWidth)
            XCTAssertEqual(action.blockWidth, about.blockWidth)
            XCTAssertEqual(footer.blockWidth, about.blockWidth)
            XCTAssertEqual(action.viewType.innerInset.left, 14)
            XCTAssertEqual(action.viewType.innerInset.top, 12)
            previousWidth = width
        }
    }

    func testContactActionAndButtonOnlyBotRowsKeepTheSharedCard() {
        let size = CGSize(width: 800, height: 50)
        let action = PeerInfoActionRowItem(size, stableId: "block", name: "Block", nameStyle: redActionButton,
                                           viewType: .singleItem, customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
        _ = action.makeSize(size.width, oldWidth: 0)
        XCTAssertEqual(action.blockWidth, 674)

        var launched = false
        let bot = TextAndLabelItem(size, stableId: "app", label: "", copyMenuText: "", text: "", context: nil,
                                    viewType: .innerItem, profileStyle: true, canCopy: false, launchApp: { launched = true })
        _ = bot.makeSize(size.width, oldWidth: 0)
        XCTAssertEqual(bot.accessibilityRole, .button)
        XCTAssertTrue(bot.accessibilityPerformPress())
        XCTAssertTrue(launched)
        XCTAssertEqual(bot.blockWidth, 674)
        XCTAssertEqual(bot.height, 60)

        let aboutText = Array(repeating: "A long description of this bot.", count: 12).joined(separator: "\n")
        let about = TextAndLabelItem(size, stableId: "about", label: "About", copyMenuText: "Copy", text: aboutText, context: nil,
                                     viewType: .singleItem, profileStyle: true, launchApp: {})
        _ = about.makeSize(size.width, oldWidth: 0)
        XCTAssertEqual(about.hasMore, true)
        XCTAssertGreaterThan(about.height, 60)
    }
}

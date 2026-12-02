import XCTest
import AppKit
import ColorPalette
@testable import TGUIKit
@testable import LoomNative

final class ThemeFontsTests: XCTestCase {
    func testEveryFamilyResolvesItsTextFaces() {
        for family in ThemeFontFamily.allCases {
            let fonts = ThemeFonts(family: family)
            let normal = fonts.normal(13)
            XCTAssertEqual(normal.pointSize, 13, "\(family)")
            XCTAssertTrue(fonts.italic(13).fontDescriptor.symbolicTraits.contains(.italic), "\(family)")
            XCTAssertNotEqual(fonts.medium(13).fontName, normal.fontName, "\(family)")
        }
        XCTAssertEqual(ThemeFonts(family: .avenirNext).normal(13).familyName, "Avenir Next")
        XCTAssertEqual(ThemeFonts(family: .helveticaNeue).normal(13).familyName, "Helvetica Neue")
        XCTAssertTrue(ThemeFonts(family: .monospaced).normal(13).isFixedPitch)
        XCTAssertFalse(ThemeFonts(family: .system).normal(13).isFixedPitch)
        XCTAssertNotEqual(ThemeFonts(family: .serif).normal(13).fontName, ThemeFonts(family: .system).normal(13).fontName)
        XCTAssertNotEqual(ThemeFonts(family: .rounded).normal(13).fontName, ThemeFonts(family: .system).normal(13).fontName)
    }

    func testCodeAndAvatarFacesDoNotFollowTheFamily() {
        let serif = ThemeFonts(family: .serif)
        let system = ThemeFonts(family: .system)
        XCTAssertEqual(serif.font(.code, 12).fontName, system.font(.code, 12).fontName)
        XCTAssertEqual(serif.font(.avatar, 15).fontName, system.font(.avatar, 15).fontName)
        XCTAssertTrue(serif.font(.code, 12).isFixedPitch)
    }

    func testFontsAreCachedPerTheme() {
        let fonts = ThemeFonts(family: .avenirNext)
        XCTAssertTrue(fonts.normal(13) === fonts.normal(13))
        XCTAssertTrue(fonts.font(.bold, 21.5) === fonts.font(.bold, 21.5))
        let concurrent = DispatchQueue(label: "fonts", attributes: .concurrent)
        let group = DispatchGroup()
        for index in 0 ..< 200 {
            group.enter()
            concurrent.async {
                _ = fonts.font(ThemeFonts.Style(rawValue: index % 8)!, CGFloat(10 + index % 9))
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
    }

    func testCacheStaysBoundedForContinuousSizes() {
        let fonts = ThemeFonts(family: .system)
        for step in 0 ..< 2000 {
            _ = fonts.font(.semibold, 10 + CGFloat(step) / 100)
            _ = fonts.text(10 + CGFloat(step) / 100, weight: .medium)
        }
        XCTAssertLessThanOrEqual(fonts.cachedCount, 512)
        let last = fonts.font(.semibold, 29.99)
        XCTAssertTrue(last === fonts.font(.semibold, 29.99))
    }

    func testSystemItalicsMatchTheFontManager() {
        let fonts = ThemeFonts(family: .system)
        XCTAssertEqual(fonts.italic(13).fontName, NSFontManager.shared.convert(.systemFont(ofSize: 13), toHaveTrait: .italicFontMask).fontName)
        XCTAssertEqual(fonts.font(.boldItalic, 13).fontName, NSFontManager.shared.convert(.systemFont(ofSize: 13, weight: .medium), toHaveTrait: .italicFontMask).fontName)
        if #available(macOS 10.15, *) {
            XCTAssertEqual(fonts.font(.italicMonospace, 13).fontName, NSFontManager.shared.convert(.monospacedSystemFont(ofSize: 13, weight: .regular), toHaveTrait: .italicFontMask).fontName)
        }
    }

    func testDigitsAreTabularInEveryFamily() {
        let system = ThemeFonts(family: .system)
        XCTAssertEqual(system.digits(13, weight: .semibold), NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold))
        for family in ThemeFontFamily.allCases {
            let font = ThemeFonts(family: family).digits(14, weight: .medium)
            let widths = "0123456789".map { digit -> CGFloat in
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(digit), attributes: [.font: font]))
                return CTLineGetTypographicBounds(line, nil, nil, nil)
            }
            XCTAssertLessThan((widths.max() ?? 0) - (widths.min() ?? 0), 0.01, "\(family)")
        }
        XCTAssertEqual(ThemeFonts(family: .avenirNext).digits(13).familyName, "Avenir Next")
    }

    func testNamedFamiliesKeepTheWeightInItalics() {
        let avenir = ThemeFonts(family: .avenirNext)
        XCTAssertEqual(avenir.semibold(13).fontName, "AvenirNext-DemiBold")
        XCTAssertEqual(avenir.text(13, weight: .semibold, italic: true).fontName, "AvenirNext-DemiBoldItalic")
        XCTAssertEqual(avenir.font(.boldItalic, 13).fontName, "AvenirNext-MediumItalic")
        let helvetica = ThemeFonts(family: .helveticaNeue)
        XCTAssertEqual(helvetica.medium(13).fontName, "HelveticaNeue-Medium")
        XCTAssertEqual(helvetica.semibold(13).fontName, "HelveticaNeue-Bold")
        XCTAssertEqual(helvetica.italic(13).fontName, "HelveticaNeue-Italic")
    }

    func testHelpersAndFilterReadTheCurrentTheme() {
        let original = presentation
        defer { updateTheme(original) }
        let themed = PresentationTheme(colors: original.colors, search: original.search, inputTheme: original.inputTheme, contentFilter: .monochrome, fonts: ThemeFonts(family: .avenirNext))
        updateTheme(themed)
        XCTAssertEqual(NSFont.normal(.text).familyName, "Avenir Next")
        XCTAssertEqual(NSFont.medium(.title).pointSize, 14)
        XCTAssertEqual(presentation.contentFilter, .monochrome)
        updateTheme(original)
        XCTAssertNotEqual(NSFont.normal(.text).familyName, "Avenir Next")
        XCTAssertEqual(presentation.contentFilter, original.contentFilter)
    }

    func testContentImagesFollowTheThemeFilterAndOthersDoNot() {
        let original = presentation
        defer { updateTheme(original) }
        updateTheme(PresentationTheme(colors: original.colors, search: original.search, inputTheme: original.inputTheme, contentFilter: .monochrome))
        let draw: (CGSize, CGContext) -> Void = { size, context in
            context.setFillColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
        }
        let content = generateDisplayImage(CGSize(width: 4, height: 4), contextGenerator: draw, scale: 1, content: true)!
        let interface = generateDisplayImage(CGSize(width: 4, height: 4), contextGenerator: draw, scale: 1)!
        let contentPixels = content.dataProvider!.data! as Data
        let interfacePixels = interface.dataProvider!.data! as Data
        XCTAssertEqual(contentPixels[0], contentPixels[2])
        XCTAssertNotEqual(interfacePixels[0], interfacePixels[2])
    }
}

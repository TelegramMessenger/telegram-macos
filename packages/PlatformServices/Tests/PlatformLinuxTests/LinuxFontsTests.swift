#if !os(Windows)
import FontFixtures
import Foundation
import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class LinuxFontsTests: XCTestCase {
    private lazy var root = temporaryFolder("linux-fonts-").path

    private func fonts(_ files: [String: [UInt8]], dataDirectories: String? = nil) throws -> LinuxFonts {
        for (name, bytes) in files {
            let file = URL(fileURLWithPath: root + "/" + name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(bytes).write(to: file)
        }
        return LinuxFonts(environment: ["XDG_DATA_HOME": root + "/own", "XDG_DATA_DIRS": dataDirectories ?? root + "/system"], home: root + "/home")
    }

    private func text(_ family: String = "DejaVu Sans", style: String = "Book", advance: Int = 500) -> [UInt8] {
        TestFont(family: family, style: style, characters: "ab1 ❤", advance: advance).bytes()
    }

    func testTextUsesItsOwnFontAndBorrowsEmoji() throws {
        let emoji = TestFont(family: "Noto Color Emoji", characters: "😀👍🏽❤1\u{20E3}", advance: 1250).bytes()
        let fonts: any PlatformFonts = try fonts(["system/fonts/emoji.ttf": emoji, "system/fonts/truetype/text.ttf": text()])
        for name in [nil, "Helvetica", "DejaVu Sans", "DejaVuSans-Book"] {
            let typeface = fonts.typeface(named: name, size: 10)
            XCTAssertEqual(typeface.runs(in: "ab😀❤❤️1️⃣1漢").map(\.font), ["DejaVu Sans", "AppleColorEmoji", "DejaVu Sans", "AppleColorEmoji", "DejaVu Sans", "LastResort"].map { name == "DejaVuSans-Book" && $0 == "DejaVu Sans" ? "DejaVuSans-Book" : $0 })
            XCTAssertEqual(typeface.width(of: "ab"), 10)
            XCTAssertEqual(typeface.width(of: "a😀"), 17.5)
            XCTAssertTrue(typeface.renders("a 👍🏽"))
            XCTAssertFalse(typeface.renders("漢"))
        }
        let typeface = fonts.typeface(named: "AppleColorEmoji", size: 20)
        XCTAssertEqual((0..<typeface.glyphCount).map { typeface.glyphName(UInt16($0)) }, [nil, "u1F600", "u1F44D", "u1F3FD", "u2764", "u0031", nil])
        XCTAssertNil(typeface.glyphName(.max))
        XCTAssertEqual(typeface.runs(in: "👍🏽😀").map(\.glyphs), [[2, 3, 1]])
        XCTAssertEqual(typeface.glyphCount(in: "🍕🏽"), 2)
        XCTAssertEqual(typeface.glyphCount(in: "\u{FE0F}"), 0)
    }

    func testTheRegularStyleAndTheFirstFolderWin() throws {
        let fonts = try fonts(["own/fonts/z.ttf": text(advance: 300), "home/.fonts/y.otf": text("Mira", advance: 700), "system/fonts/a.ttf": text(style: "Bold", advance: 900),
                               "system/fonts/b.ttf": text(advance: 500), "system/fonts/c.txt": text("Notes"), "system/fonts/d.ttf": text("Mira", style: "Bold Oblique", advance: 100)])
        XCTAssertEqual(fonts.typeface(named: nil, size: 10).width(of: "a"), 3)
        XCTAssertEqual(fonts.typeface(named: "Mira", size: 10).width(of: "a"), 7)
        XCTAssertEqual(fonts.typeface(named: "DejaVuSans-Bold", size: 10).width(of: "a"), 9)
        XCTAssertEqual(fonts.typeface(named: "Notes", size: 10).width(of: "a"), 3)
    }

    func testWithoutFontsTheHeadlessAnswerStays() throws {
        let headless = Platform.headless()
        let fonts = try fonts(["system/fonts/text.ttf": text()], dataDirectories: "relative")
        for name in [nil, "Helvetica", "AppleColorEmoji"] {
            XCTAssertEqual(fonts.typeface(named: name, size: 10).width(of: "a👩🏽‍🚀"), headless.fonts.typeface(named: name, size: 10).width(of: "a👩🏽‍🚀"))
        }
        let installed = Platform.headless(fonts: try self.fonts([:])).fonts
        XCTAssertEqual(installed.typeface(named: "AppleColorEmoji", size: 10).glyphCount, 0)
        XCTAssertEqual(installed.typeface(named: "Helvetica", size: 10).width(of: "a"), 5)
    }
}
#endif

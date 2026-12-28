import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsTextReaderTests: XCTestCase {
    private final class FakeHost: WindowsTextHost {
        var languages = ["en-US"], maximumSide = 10_000
        var pages: [String: WindowsTextPage] = [:], asked: [String] = [], pictures: [WindowsTextPicture] = []
        var whileReading: () -> Void = {}

        func read(_ picture: WindowsTextPicture, language: String) -> WindowsTextPage? {
            asked.append(language)
            pictures.append(picture)
            whileReading()
            return pages[language]
        }
    }

    private let host = FakeHost()
    private lazy var reader = WindowsTextReader(host: host)

    private func image(_ width: Int, _ height: Int, _ pixel: [UInt8] = [255, 255, 255, 255]) throws -> PlatformImage {
        let bytes = Data((0 ..< width * height).flatMap { _ in pixel })
        return try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: bytes)))
    }

    private func page(_ lines: String...) -> WindowsTextPage {
        WindowsTextPage(lines: lines.enumerated().map { row, line in
            line.split(separator: " ").enumerated().map { WindowsTextWord(text: String($1), frame: CGRect(x: $0 * 20, y: row * 20, width: 10, height: 10)) }
        })
    }

    private func words(_ languages: [String: WindowsTextPage], order: [String]) throws -> [String] {
        (host.languages, host.pages, host.asked) = (order, languages, [])
        return try reader.read(image(20, 20)).map(\.text)
    }

    private func check(_ point: CGPoint, _ x: Double, _ y: Double, line: UInt = #line) {
        XCTAssertEqual(Double(point.x), x, accuracy: 0.001, line: line)
        XCTAssertEqual(Double(point.y), y, accuracy: 0.001, line: line)
    }

    func testALineIsPlacedFromTheBottomOfThePicture() throws {
        host.pages["en-US"] = WindowsTextPage(lines: [[WindowsTextWord(text: "two", frame: CGRect(x: 20, y: 10, width: 60, height: 20)),
                                                       WindowsTextWord(text: "words", frame: CGRect(x: 100, y: 12, width: 60, height: 28))]])
        let line = try XCTUnwrap(reader.read(image(100, 50)).first)
        XCTAssertEqual(line.text, "two words")
        check(line.topLeft, 0.1, 0.9)
        check(line.topRight, 0.8, 0.9)
        check(line.bottomLeft, 0.1, 0.6)
        check(line.bottomRight, 0.8, 0.6)
        check(line.boundingBox.origin, 0.1, 0.6)
        check(CGPoint(x: line.boundingBox.size.width, y: line.boundingBox.size.height), 0.7, 0.3)
    }

    func testTurnedTextIsTurnedBackAroundTheMiddle() throws {
        let words = [WindowsTextWord(text: "up", frame: CGRect(x: 80, y: 90, width: 40, height: 20))]
        host.pages["en-US"] = WindowsTextPage(lines: [words], angle: 90)
        var line = try XCTUnwrap(reader.read(image(100, 100)).first)
        check(line.topLeft, 0.55, 0.6)
        check(line.topRight, 0.55, 0.4)
        check(line.bottomLeft, 0.45, 0.6)
        check(line.boundingBox.origin, 0.45, 0.4)
        host.pages["en-US"] = WindowsTextPage(lines: [[WindowsTextWord(text: "edge", frame: CGRect(x: -40, y: 0, width: 300, height: 40))]], angle: 15)
        line = try XCTUnwrap(reader.read(image(100, 100)).first)
        for point in [line.topLeft, line.topRight, line.bottomLeft, line.bottomRight] {
            XCTAssertTrue((0 ... 1).contains(point.x) && (0 ... 1).contains(point.y))
        }
    }

    func testALanguageWithItsOwnLettersReadsBothScripts() throws {
        let english = page("OTKPblTb Settings"), russian = page("Открыть Settings")
        XCTAssertEqual(try words(["en-US": english, "ru": russian], order: ["en-US", "ru"]), ["Открыть Settings"])
        XCTAssertEqual(host.asked, ["ru"])
        XCTAssertEqual(try words(["en-US": page("lazy dogs"), "ru": page("Iazy dogs")], order: ["ru", "en-US"]), ["lazy dogs"])
        XCTAssertEqual(host.asked, ["ru", "en-US"])
        XCTAssertEqual(try words(["en-US": page("sixteen letters here"), "ru": page("sixteen letters hеre")], order: ["ru", "en-US"]), ["sixteen letters here"])
        XCTAssertEqual(try words(["en-US": page("sixteen letters here"), "el": page("sixteen letters hεre")], order: ["el", "en-US"]), ["sixteen letters here"])
        XCTAssertEqual(try words(["ru": page("only Latin")], order: ["ru"]), ["only Latin"])
        XCTAssertEqual(try words(["ru": page("only Latin"), "en-US": page()], order: ["ru", "en-US"]), ["only Latin"])
        XCTAssertEqual(try words(["ru": page("Т 2026"), "zh-Hans-CN": page("电 报 2026")], order: ["ru", "zh-Hans-CN"]), ["电报 2026"])
        XCTAssertEqual(try words(["sr-Latn-RS": page("Čačak"), "sr-Cyrl-RS": page("Чачак")], order: ["sr-Latn-RS", "sr-Cyrl-RS"]), ["Чачак"])
        XCTAssertEqual(host.asked, ["sr-Cyrl-RS"])
    }

    func testLettersOfBothScriptsAreReadInTheLikelierLanguage() throws {
        for (other, latin, isLatin) in [("Уои сап see where", "You can see where", true), ("Mark опе option", "Mark one option", true), ("ТОМУ", "TOMY", false),
                                        ("Группа Linkin Park", "rpynna Linkin Park", false), ("Все про iPhone", "Bce npo iPhone", false), ("СТОП", "cTon", false), ("ЈАЈА", "JAJA", false)] {
            for (first, second) in [("ru", "en-US"), ("ru", "de-DE"), ("sr-Cyrl-RS", "en-US")] {
                XCTAssertEqual(try words([first: page(other), second: page(latin)], order: [second, first]), [isLatin ? latin : other])
                XCTAssertEqual(host.asked, [first, second])
            }
        }
    }

    func testOnlyAFewLanguagesAreTried() throws {
        XCTAssertThrowsError(try words([:], order: ["ru", "el", "ar", "he", "ja", "ko", "de", "fr"]))
        XCTAssertEqual(host.asked, ["ru", "el", "ar", "he", "de"])
    }

    func testNoLanguageGivesAnEmptyAnswer() throws {
        XCTAssertEqual(try words([:], order: []), [])
        XCTAssertTrue(host.pictures.isEmpty)
        XCTAssertEqual(try words(["en-US": page()], order: ["en-US"]), [])
    }

    func testAFailureOfWindowsIsAnError() throws {
        XCTAssertThrowsError(try words([:], order: ["ru", "en-US"])) { XCTAssertEqual($0 as? WindowsTextReader.Failure, .unavailable) }
        XCTAssertEqual(try words(["en-US": page("fine")], order: ["ru", "en-US"]), ["fine"])
    }

    func testBrokenWordsAreLeftOut() throws {
        let frame = CGRect(x: 0, y: 0, width: 4, height: 4)
        host.pages["en-US"] = WindowsTextPage(lines: [[], [WindowsTextWord(text: "", frame: frame)],
                                                      [WindowsTextWord(text: "nan", frame: CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)), WindowsTextWord(text: "kept", frame: frame)],
                                                      [WindowsTextWord(text: "far", frame: CGRect(x: CGFloat.infinity, y: 0, width: 1, height: 1))]], angle: .nan)
        XCTAssertEqual(try reader.read(image(10, 10)).map(\.text), ["kept"])
        host.pages["en-US"] = WindowsTextPage(lines: Array(repeating: [WindowsTextWord(text: "x", frame: frame)], count: 5000))
        XCTAssertEqual(try reader.read(image(10, 10)).count, 4096)
    }

    func testCancellingStopsTheReadingItBelongsTo() throws {
        host.pages["en-US"] = page("text")
        let early = WindowsTextReader(host: host), late = WindowsTextReader(host: host)
        early.cancel()
        XCTAssertThrowsError(try early.read(image(10, 10))) { XCTAssertEqual($0 as? WindowsTextReader.Failure, .cancelled) }
        XCTAssertTrue(host.asked.isEmpty)
        host.whileReading = late.cancel
        XCTAssertThrowsError(try late.read(image(10, 10))) { XCTAssertEqual($0 as? WindowsTextReader.Failure, .cancelled) }
        host.whileReading = {}
        XCTAssertEqual(try reader.read(image(10, 10)).map(\.text), ["text"])
    }

    func testThePictureFitsTheLimitsOfWindows() throws {
        host.pages["en-US"] = page()
        host.maximumSide = 100
        for (size, expected) in [((40, 30), (80, 60)), ((50, 50), (100, 100)), ((51, 50), (51, 50)), ((100, 7), (100, 7)), ((101, 40), (50, 20)), ((1000, 35), (100, 3))] {
            _ = try reader.read(image(size.0, size.1, [40, 40, 40, 255]))
            let picture = try XCTUnwrap(host.pictures.last)
            XCTAssertEqual([picture.width, picture.height, picture.gray.count], [expected.0, expected.1, expected.0 * expected.1])
            XCTAssertEqual(Set(picture.gray), [40])
        }
        XCTAssertThrowsError(try reader.read(image(1001, 2))) { XCTAssertEqual($0 as? WindowsTextReader.Failure, .picture) }
        let pixels = PlatformPixels(premultipliedRGBA: Data(count: 16)), storage = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: pixels)).storage
        for (width, height) in [(0, 2), (2, -1), (3, 2), (.max, .max), (1 << 26, 2)] {
            XCTAssertThrowsError(try reader.read(PlatformImage(width: width, height: height, storage: storage)))
        }
    }

    func testClearPicturesGetABackgroundTheirTextStandsOutOn() throws {
        host.pages["en-US"] = page()
        for (ink, expected) in [([UInt8](arrayLiteral: 0, 0, 0, 255), Set<UInt8>([0, 255])), ([255, 255, 255, 255], [0, 255])] {
            let bytes = Data((0 ..< 64).flatMap { $0 % 8 < 4 ? ink : [0, 0, 0, 0] })
            host.maximumSide = 8
            _ = try reader.read(try XCTUnwrap(PlatformImage(width: 8, height: 8, pixels: PlatformPixels(premultipliedRGBA: bytes))))
            let picture = try XCTUnwrap(host.pictures.last)
            XCTAssertEqual(Set(picture.gray), expected)
            XCTAssertEqual(picture.gray[0], ink[0])
        }
    }
}

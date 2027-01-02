import XCTest
@testable import TelegramTheme

final class PlatformImageDefaultTests: ThemeInkTestCase {
    func testTheDefaultConversionKeepsTheIconPixels() throws {
        let icon = try XCTUnwrap(TelegramVectorIcons.image(named: "Icon_SearchField"))
        let image = TelegramThemeHooks.platformImage(icon)
        let pixels = try XCTUnwrap(image.pixels).premultipliedRGBA
        XCTAssertGreaterThan(image.width, 1)
        XCTAssertEqual(pixels.count, image.width * image.height * 4)
        XCTAssertTrue(pixels.contains { $0 != 0 })
    }

    func testEveryNameOfAThemePictureHasItsDrawing() throws {
        let names = try Set(TelegramThemeImage.allCases.map(\.rawValue)).union(documentNames(#""theme:(\w+_\w+)(?::[^"]*)?"(?! \+)"#)).union(documentNames(#""(?:theme:)?((?:Icon|msg_emoji)_\w*[A-Za-z0-9])(?::|"(?! \+))"#))
        XCTAssertGreaterThan(names.count, TelegramThemeImage.allCases.count)
        XCTAssertEqual(names.filter { TelegramVectorIcons.table?.contains($0) != true && !FileManager.default.fileExists(atPath: repository.appendingPathComponent("skins/tdesktop/icons/\($0).svg").path) }.sorted(), [])
    }

    func testEveryNameOfAMenuRowHasAPicture() throws {
        let animations = try String(contentsOf: repository.appendingPathComponent("packages/LocalAnimations/Sources/LocalAnimations/Resources/remote_animations.json"), encoding: .utf8)
        let names = try documentNames(#""(menu_(?!animations")\w*[a-z0-9])""#)
        XCTAssertGreaterThan(names.count, 50)
        XCTAssertEqual(names.filter { TelegramVectorIcons.table?.contains($0) != true && !animations.contains("\"name\": \"\($0)\"") }.sorted(), [])
        XCTAssertEqual(try documentNames(#""icon": "(menu_\w*[a-z0-9])""#).filter { !animations.contains("\"name\": \"\($0)\"") }.sorted(), [])
        XCTAssertEqual(try documentNames(#"(?:glyph(?:Entry|Danger)|check|listItem)\([^\n]*?"(\w+_\w*[A-Za-z0-9])""#).filter { TelegramThemeImage(rawValue: $0) == nil }.sorted(), [])
    }

    private var repository: URL { (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() } }

    private func documentNames(_ pattern: String) throws -> Set<String> {
        let expression = try NSRegularExpression(pattern: pattern)
        var names = Set<String>()
        for package in try FileManager.default.contentsOfDirectory(at: repository.appendingPathComponent("packages"), includingPropertiesForKeys: nil) where package.lastPathComponent != "Loom" {
            let files = FileManager.default.enumerator(at: package.appendingPathComponent("Sources"), includingPropertiesForKeys: nil)?.allObjects ?? []
            for case let file as URL in files where file.pathExtension == "loom" && !file.lastPathComponent.hasSuffix(".test.loom") || file.lastPathComponent == "TelegramLoomImages.swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                names.formUnion(expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } })
            }
        }
        return names
    }
}

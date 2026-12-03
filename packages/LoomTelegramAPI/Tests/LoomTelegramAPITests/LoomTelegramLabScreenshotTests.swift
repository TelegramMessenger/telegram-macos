import AppKit
import LoomTelegramAPI
import LoomTelegramLab
import XCTest

final class LoomTelegramLabScreenshotTests: XCTestCase {
    private func makeScratchDirectory(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loom-telegram-shots-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func bitmap(at path: String) throws -> NSBitmapImageRep {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try XCTUnwrap(NSBitmapImageRep(data: data), "Invalid PNG at \(path)")
    }

    private func pixelVariance(_ rep: NSBitmapImageRep) -> Int {
        let w = rep.pixelsWide
        let h = rep.pixelsHigh
        guard w > 0, h > 0 else { return 0 }
        var distinct = Set<UInt32>()
        let stepX = max(1, w / 48)
        let stepY = max(1, h / 64)
        var y = 0
        while y < h {
            var x = 0
            while x < w {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    let r = UInt32(max(0, min(255, Int(c.redComponent * 255))))
                    let g = UInt32(max(0, min(255, Int(c.greenComponent * 255))))
                    let b = UInt32(max(0, min(255, Int(c.blueComponent * 255))))
                    distinct.insert((r << 16) | (g << 8) | b)
                }
                x += stepX
            }
            y += stepY
        }
        return distinct.count
    }

    func testAllShowcasePagesRenderValidMockedScreenshotsInLightTheme() throws {
        let dir = try makeScratchDirectory("all-light")
        defer { try? FileManager.default.removeItem(at: dir) }

        let entries = try TelegramShowcaseLab.capture(
            target: "all",
            to: dir,
            options: TelegramShowcaseLab.Options(mode: .populated, dark: false, width: 540, height: 860, fit: false)
        )
        XCTAssertEqual(entries.count, TelegramReadLibrary.galleryPages.count)
        XCTAssertEqual(entries.count, 26)

        let reportURL = dir.appendingPathComponent("report.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: reportURL.path))
        let decoded = try JSONDecoder().decode([TelegramShowcaseLab.Entry].self, from: Data(contentsOf: reportURL))
        XCTAssertEqual(decoded, entries)

        var hashes = Set<String>()
        for entry in entries {
            XCTAssertEqual(entry.warnings, 0, "\(entry.id) emitted compiler warnings")
            XCTAssertEqual(entry.width, 1080, "\(entry.id) unexpected pixel width")
            XCTAssertEqual(entry.height, 1720, "\(entry.id) unexpected pixel height")
            XCTAssertGreaterThan(entry.elements, 8, "\(entry.id) rendered too few elements")
            XCTAssertGreaterThan(entry.bytes, 4_000, "\(entry.id) PNG unexpectedly small")
            let rep = try bitmap(at: entry.path)
            XCTAssertEqual(rep.pixelsWide, entry.width)
            XCTAssertEqual(rep.pixelsHigh, entry.height)
            XCTAssertGreaterThan(pixelVariance(rep), 4, "\(entry.id) PNG appears blank or single-color")
            hashes.insert(entry.sha256)
        }
        XCTAssertEqual(hashes.count, entries.count, "Every demo page should render a visually distinct screenshot")
    }

    func testDarkThemeStateFixturesAndInteractiveTapsDifferVisuallyAndAreDeterministic() throws {
        let dir = try makeScratchDirectory("variants")
        defer { try? FileManager.default.removeItem(at: dir) }

        let chartPages = ["telegram-data", "telegram-date-range-stats", "telegram-admin-stats", "telegram-media-gallery", "telegram-gifts-stars"]
        for pageId in chartPages {
            let lightFile = dir.appendingPathComponent("\(pageId)-light.png")
            let darkFile = dir.appendingPathComponent("\(pageId)-dark.png")
            let lightEntry = try XCTUnwrap(TelegramShowcaseLab.capture(
                target: pageId,
                to: lightFile,
                options: TelegramShowcaseLab.Options(mode: .populated, dark: false, width: 540, height: 860)
            ).first)
            let darkEntry = try XCTUnwrap(TelegramShowcaseLab.capture(
                target: pageId,
                to: darkFile,
                options: TelegramShowcaseLab.Options(mode: .populated, dark: true, width: 540, height: 860)
            ).first)
            XCTAssertNotEqual(lightEntry.sha256, darkEntry.sha256, "\(pageId) light and dark renders must differ")
            XCTAssertGreaterThan(pixelVariance(try bitmap(at: darkEntry.path)), 4, "\(pageId) dark render appears blank")
        }

        var modeHashes: [TelegramReadMockBackend.Mode: String] = [:]
        for mode in TelegramReadMockBackend.Mode.allCases {
            let out = dir.appendingPathComponent("live-chat-\(mode.rawValue).png")
            let entry = try XCTUnwrap(TelegramShowcaseLab.capture(
                target: "telegram-data",
                to: out,
                options: TelegramShowcaseLab.Options(mode: mode, dark: false, width: 540, height: 860)
            ).first)
            XCTAssertGreaterThan(pixelVariance(try bitmap(at: entry.path)), 3)
            modeHashes[mode] = entry.sha256
        }
        XCTAssertEqual(Set(modeHashes.values).count, 4, "populated, empty, loading, and error modes must each render distinctly")

        let baseSearch = try XCTUnwrap(TelegramShowcaseLab.capture(
            target: "telegram-search",
            to: dir.appendingPathComponent("search-base.png"),
            options: TelegramShowcaseLab.Options(mode: .populated, dark: false, width: 540, height: 860)
        ).first)
        let pagedSearch = try XCTUnwrap(TelegramShowcaseLab.capture(
            target: "telegram-search",
            to: dir.appendingPathComponent("search-paged.png"),
            options: TelegramShowcaseLab.Options(mode: .populated, dark: false, width: 540, height: 860, taps: ["search-load-more"])
        ).first)
        XCTAssertNotEqual(baseSearch.sha256, pagedSearch.sha256, "Tapping Load more must update rendered pixels")

        let repeatA = try XCTUnwrap(TelegramShowcaseLab.capture(
            target: "telegram-date-range-stats",
            to: dir.appendingPathComponent("det-a.png"),
            options: TelegramShowcaseLab.Options(mode: .populated, dark: false, width: 540, height: 860)
        ).first)
        let repeatB = try XCTUnwrap(TelegramShowcaseLab.capture(
            target: "telegram-date-range-stats",
            to: dir.appendingPathComponent("det-b.png"),
            options: TelegramShowcaseLab.Options(mode: .populated, dark: false, width: 540, height: 860)
        ).first)
        XCTAssertEqual(repeatA.sha256, repeatB.sha256, "Repeated fixture screenshots must be byte-for-byte deterministic")
    }
}

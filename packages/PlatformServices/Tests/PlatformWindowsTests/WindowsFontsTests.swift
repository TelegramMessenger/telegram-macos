import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFontsTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("windows-fonts-\(UUID().uuidString)")

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func number(_ value: Int, _ size: Int) -> [UInt8] { (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

    private func install(_ family: String, _ path: String) throws {
        let text = family.utf16.flatMap { number(Int($0), 2) }
        let names = [0, 1, 18, 3, 1, 0x409, 1, text.count, 0].flatMap { number($0, 2) } + text
        var font = number(0x10000, 4) + [2, 0, 0, 0].flatMap { number($0, 2) }
        for (tag, offset, length) in [("glyf", 44, 0), ("name", 44, names.count)] {
            font += Array(tag.utf8) + [0, offset, length].flatMap { number($0, 4) }
        }
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(font + names).write(to: url)
    }

    func testFontsAreFoundWhereWindowsKeepsThem() throws {
        try install("Segoe UI", "Fonts/system.ttf")
        try install("Own Family", "local/Microsoft/Windows/Fonts/own.ttf")
        let fonts = WindowsFonts(environment: ["systemroot": root.path, "LocalAppData": root.appendingPathComponent("local").path])
        func name(_ font: PlatformPDFFont) -> String? { fonts.fontFile(for: font).map { ($0.path as NSString).lastPathComponent } }
        XCTAssertEqual(name(PlatformPDFFont(size: 12)), "system.ttf")
        XCTAssertEqual(name(PlatformPDFFont(name: "Own Family", size: 12)), "own.ttf")
        XCTAssertNil(WindowsFonts(environment: [:]).fontFile(for: PlatformPDFFont(size: 12)))
    }
}

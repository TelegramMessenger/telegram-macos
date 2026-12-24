@testable import ClientApp
import ColorPalette
import Colors
import Foundation
import LoomCore
import PlatformServices
import XCTest

final class ClientAppearanceTests: XCTestCase {
    private let appearance = Appearance()

    override func setUp() { Platform.install(Platform.headless(appearance: appearance)) }

    override func tearDown() { Platform.install(Platform.headless()) }

    func testTheColorsMatchTheShippedThemes() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/theme/themes.json").standardized
        let shipped = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        for (name, palette) in [("Day", whitePalette), ("Night", nightAccentPalette)] {
            appearance.effectiveAppearance = palette.isDark ? .dark : .light
            let expected = try XCTUnwrap((shipped[name] as? [String: Any])?["colors"] as? [String: String]), colors = ClientAppearanceColors.colors(palette)
            let adjusted = ["grayTransparent", "grayTextBubble_outgoing"].flatMap { [$0, "palette." + $0] }
            let different = expected.filter { !adjusted.contains($0.key) && !Self.isClose($0.value, colors[$0.key]) }
            XCTAssertEqual(different.keys.sorted().map { "\($0) \(expected[$0] ?? "") \(colors[$0] ?? "-")" }, [], name)
        }
    }

    private static func isClose(_ first: String, _ second: String?) -> Bool {
        guard let second, let left = UInt32(first.dropFirst(), radix: 16), let right = UInt32(second.dropFirst(), radix: 16) else { return false }
        return stride(from: UInt32(0), to: 32, by: 8).allSatisfy { abs(Int(left >> $0 & 0xff) - Int(right >> $0 & 0xff)) <= 1 }
    }
}

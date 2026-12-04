import Foundation
import XCTest

func englishScreenStrings() throws -> [String: String] {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    let catalog = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
    return try XCTUnwrap(PropertyListSerialization.propertyList(from: catalog, format: nil) as? [String: String])
}

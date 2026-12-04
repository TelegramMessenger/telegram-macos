import LoomCore
import XCTest

func englishFlowEnvironment() throws -> DefaultEnvironment {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    let data = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
    return DefaultEnvironment(strings: try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]))
}

extension LoomRuntime {
    func renderedTexts() -> [String] {
        _ = flush()
        realizeFixtureRows()
        var result: [String] = []
        root.forEachDescendant { element in
            if element.kind == .text {
                let text = element.style.text
                result.append(text.isEmpty ? LoomSpans.plainText(element.style.spans) : text)
            }
        }
        return result
    }
}

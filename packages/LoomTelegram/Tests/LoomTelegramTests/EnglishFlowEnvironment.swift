import XCTest
@testable import LoomCore

final class EnglishFlowEnvironment: LoomEnvironment {
    private let strings: [String: String]

    init() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let catalog = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        strings = try XCTUnwrap(PropertyListSerialization.propertyList(from: catalog, format: nil) as? [String: String])
    }

    func localized(_ key: String) -> String {
        strings[key] ?? key
    }

    func formatted(_ key: String, _ args: [Value]) -> String? {
        guard key.hasSuffix("_other"), case let .int(count)? = args.first, count == 0 || count == 1 else { return nil }
        let variant = key.dropLast("_other".count) + (count == 1 ? "_one" : "_ZeroValueHolder")
        guard let format = strings[String(variant)] else { return nil }
        return VM.fill(format, args.map(\.text))
    }
}

func renderedFlowTexts(_ runtime: LoomRuntime) -> [String] {
    _ = runtime.flush()
    var texts: [String] = []
    runtime.root.forEachDescendant { element in
        if element.kind == .text { texts.append(element.style.text) }
    }
    return texts
}

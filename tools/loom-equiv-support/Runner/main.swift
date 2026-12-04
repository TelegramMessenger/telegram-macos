import Foundation
import Localization
import LoomCore
import LoomTools
import LoomUI
import TelegramCore

private final class Catalog: LoomEnvironment {
    let loomLocale: Locale
    let loomTimeZone: TimeZone

    let pluginStrings: [String: String]

    init(code: String, zone: TimeZone, pluginStrings: [String: String]) {
        self.pluginStrings = pluginStrings
        loomLocale = Locale(identifier: code)
        loomTimeZone = zone
    }

    func localized(_ key: String) -> String {
        if key.hasPrefix("Plugins.") { return pluginStrings[key] ?? key }
        return _NSLocalizedString(key)
    }

    func formatted(_ key: String, _ args: [Value]) -> String? {
        let arguments: [CVarArg] = args.map { value in
            switch value {
            case let .int(n): return n
            case let .double(n): return n
            case let .bool(b): return b ? 1 : 0
            default: return value.text
            }
        }
        let text = translate(key: key, arguments)
        return text == "UndefinedKey" ? nil : text
    }
}

private func catalog(_ code: String, at root: URL, override: String = "") throws -> [String: String] {
    let file = override.isEmpty ? root.appendingPathComponent("Telegram-Mac/\(code).lproj/Localizable.strings") : URL(fileURLWithPath: override)
    let data = try Data(contentsOf: file)
    guard let strings = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String], !strings.isEmpty else {
        throw EquivalenceError("Invalid catalog: " + file.path)
    }
    return strings
}

private func run() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count == 6 else { throw EquivalenceError("Expected a repository, screen id, document, fixture path, Russian catalog path and output file") }
    let root = URL(fileURLWithPath: arguments[0])
    let screen = arguments[1]
    let snapshot = try ScreenSnapshot(file: URL(fileURLWithPath: arguments[2]))
    let themeDirectory = root.appendingPathComponent("tools/loom/theme")
    let themes = LoomTheme.importThemes(from: themeDirectory).filter { ["Day", "Night"].contains($0.name) }
    guard themes.count == 2 else { throw EquivalenceError("Missing Day or Night theme") }
    let englishStrings = try catalog("en", at: root)
    let english = LocalizationComponent(code: "en", strings: englishStrings)
    var cases: [String: Any] = [:]
    for code in ["en", "ru"] {
        let bundled = code == "en" ? englishStrings : try catalog(code, at: root)
        let strings = code == "ru" && !arguments[4].isEmpty ? try catalog(code, at: root, override: arguments[4]) : bundled
        let primary = code == "en" ? english : LocalizationComponent(code: code, strings: strings)
        let pluginStrings = englishStrings.filter { $0.key.hasPrefix("Plugins.") }.merging(bundled.filter { $0.key.hasPrefix("Plugins.") }) { _, translated in translated }
        applyUILocalization(LocalizationSettings(primary: primary, secondary: code == "en" ? nil : english))
        let examples = try examples(for: screen, fixture: arguments[3].isEmpty ? nil : URL(fileURLWithPath: arguments[3]))
        guard !examples.isEmpty, Set(examples.map(\.name)).count == examples.count else {
            throw EquivalenceError("Expected at least one example and unique names")
        }
        for zoneName in FixtureDomain.timeZones {
            guard let zone = TimeZone(identifier: zoneName) else { throw EquivalenceError("Invalid time zone: " + zoneName) }
            let environment = Catalog(code: code, zone: zone, pluginStrings: pluginStrings)
            for (name, theme) in themes {
                for width in [320, 480] {
                    for example in examples {
                        let key = "\(example.name) | \(code) | \(zoneName) | \(name) | \(width)"
                        do {
                            cases[key] = try autoreleasepool {
                                try snapshot.render(example, theme: theme, environment: environment, size: CGSize(width: width, height: 640))
                            }
                        } catch { throw EquivalenceError(key + ": " + error.localizedDescription) }
                    }
                }
            }
        }
    }
    let result: [String: Any] = ["schema": 1, "screen": screen, "cases": cases]
    try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]).write(to: URL(fileURLWithPath: arguments[5]), options: .atomic)
    print("\(screen): \(cases.count) snapshots")
}

do { try run() } catch {
    FileHandle.standardError.write(Data(("loom-equiv: " + error.localizedDescription + "\n").utf8))
    exit(2)
}

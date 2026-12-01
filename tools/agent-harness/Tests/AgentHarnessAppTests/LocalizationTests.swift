import Foundation
import CoreGraphics
import AppKit
import XCTest
@testable import AgentHarnessApp
import HarnessCore

final class LocalizationTests: XCTestCase {
    private let languages = ["en", "ru", "uk", "es", "it", "fa"]

    private var package: URL {
        URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func directory(_ module: String, _ language: String) -> URL {
        package.appendingPathComponent("Sources/\(module)/Resources/\(language).lproj")
    }

    private func strings(_ url: URL) throws -> [String: String] {
        let data = try Data(contentsOf: url)
        let source = String(decoding: data, as: UTF8.self) as NSString
        let keyExpression = try NSRegularExpression(pattern: #"(?m)^\s*"((?:\\.|[^"\\])*)"\s*="#)
        let keys = keyExpression.matches(in: source as String, range: NSRange(location: 0, length: source.length)).map { source.substring(with: $0.range(at: 1)) }
        XCTAssertEqual(keys.count, Set(keys).count, "Duplicate keys in \(url.path)")
        return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] ?? [:]
    }

    private func plurals(_ url: URL) throws -> [String: [String: Any]] {
        try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: [String: Any]] ?? [:]
    }

    private func formats(_ value: String) throws -> [String] {
        let regex = try NSRegularExpression(pattern: #"%(?:(\d+)\$)?[-+ #0]*(?:\d+)?(?:\.\d+)?(hh|ll|h|l|z|t|j)?([@diuoxXfFeEgGaAcCsSp%])"#)
        let text = value as NSString
        var implicit = 0
        return regex.matches(in: value, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let type = text.substring(with: match.range(at: 3))
            guard type != "%" else { return nil }
            implicit += 1
            let position = match.range(at: 1).location == NSNotFound ? String(implicit) : text.substring(with: match.range(at: 1))
            let length = match.range(at: 2).location == NSNotFound ? "" : text.substring(with: match.range(at: 2))
            return "\(position):\(length)\(type)"
        }.sorted()
    }

    func testEveryLanguageHasEveryKeyAndMatchingFormats() throws {
        for module in ["AgentHarnessApp", "HarnessCore"] {
            let base = try strings(directory(module, "en").appendingPathComponent("Localizable.strings"))
            XCTAssertFalse(base.isEmpty)
            for language in languages {
                let translated = try strings(directory(module, language).appendingPathComponent("Localizable.strings"))
                XCTAssertEqual(Set(base.keys), Set(translated.keys), "\(module)/\(language)")
                for (key, value) in translated {
                    XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language): \(key)")
                    XCTAssertEqual(try formats(value), try formats(XCTUnwrap(base[key])), "\(language): \(key)")
                }
            }
        }
        let base = try strings(directory("AgentHarnessApp", "en").appendingPathComponent("InfoPlist.strings"))
        XCTAssertEqual(base.count, 4)
        for language in languages {
            let translated = try strings(directory("AgentHarnessApp", language).appendingPathComponent("InfoPlist.strings"))
            XCTAssertEqual(Set(base.keys), Set(translated.keys))
            XCTAssertTrue(translated.values.allSatisfy { !$0.isEmpty })
        }
    }

    func testPluralCategoriesAndFormats() throws {
        for module in ["AgentHarnessApp", "HarnessCore"] {
            let base = try plurals(directory(module, "en").appendingPathComponent("Localizable.stringsdict"))
            for language in languages {
                let translated = try plurals(directory(module, language).appendingPathComponent("Localizable.stringsdict"))
                XCTAssertEqual(Set(base.keys), Set(translated.keys))
                let categories: Set<String> = ["ru", "uk"].contains(language) ? ["one", "few", "many", "other"] : ["es", "it"].contains(language) ? ["one", "many", "other"] : ["one", "other"]
                for (key, entry) in translated {
                    let rule = try XCTUnwrap(entry["count"] as? [String: String], key)
                    XCTAssertEqual(rule["NSStringFormatSpecTypeKey"], "NSStringPluralRuleType")
                    XCTAssertEqual(rule["NSStringFormatValueTypeKey"], "ld")
                    XCTAssertEqual(Set(rule.keys).subtracting(["NSStringFormatSpecTypeKey", "NSStringFormatValueTypeKey"]), categories, "\(language): \(key)")
                    let original = try XCTUnwrap(base[key]?["count"] as? [String: String])
                    for category in categories {
                        let value = try XCTUnwrap(rule[category])
                        XCTAssertFalse(value.isEmpty)
                        XCTAssertEqual(try formats(value), try formats(XCTUnwrap(original["other"])), "\(language): \(key)/\(category)")
                    }
                }
            }
        }
    }

    func testPluralResolution() {
        let key = "harnessController.Memory.memory.review.change"
        XCTAssertEqual(L10n.string(key, language: "ru", arguments: [1]), "Проверка памяти: 1 изменение.")
        XCTAssertEqual(L10n.string(key, language: "ru", arguments: [2]), "Проверка памяти: 2 изменения.")
        XCTAssertEqual(L10n.string(key, language: "ru", arguments: [5]), "Проверка памяти: 5 изменений.")
        XCTAssertEqual(L10n.string(key, language: "uk", arguments: [2]), "Перевірка пам’яті: 2 зміни.")
        XCTAssertFalse(L10n.string(key, language: "fa", arguments: [2]).contains("%"))
        XCTAssertEqual(CoreL10n.string("telegramReply.lastMessages", language: "en", arguments: [2, "Test"]), "**“Test”: the last 2 messages**")
        XCTAssertEqual(CoreL10n.string("telegramReply.inChats", language: "ru", arguments: [2]), "в 2 чатах")
        XCTAssertTrue(CoreL10n.string("common.chat.count", language: "fa", arguments: [2]).contains("۲"))
        XCTAssertEqual(L10n.string("home.plugins.forWork", language: "en", arguments: [1, "Design"]), "1 plugin for Design")
        XCTAssertEqual(L10n.string("home.plugins.forWork", language: "en", arguments: [2, "Design"]), "2 plugins for Design")
    }

    func testDirectionalFramesPreserveContentsAndSize() {
        let rect = CGRect(x: 10, y: 7, width: 25, height: 13)
        XCTAssertEqual(L10n.directional(rect, in: 200, rtl: false), rect)
        let mirrored = L10n.directional(rect, in: 200, rtl: true)
        XCTAssertEqual(mirrored, CGRect(x: 165, y: 7, width: 25, height: 13))
        XCTAssertEqual(L10n.directional(mirrored, in: 200, rtl: true), rect)
    }

    func testDiagnosticMessagesKeepEnglishAndLocalizedTextSeparate() {
        let message = CoreL10n.message("telegramBotAPI.telegram.asked.to.slow.down.for.s", language: "ru", 1234)
        XCTAssertEqual(message.english, "Telegram asked to slow down for 1234 s.")
        XCTAssertTrue(message.localized.contains("попросил подождать"))
        XCTAssertNotEqual(message.english, message.localized)
    }

    func testNestedDiagnosticsAndLocalizedNumbers() {
        let nested = CoreL10n.message("agentUpdate.reason.the.agent.didn.t.stop", language: "ru", CoreL10n.message("agentLink.notConnected", language: "ru"))
        XCTAssertEqual(nested.english, "the agent didn't stop: the VM is not running")
        XCTAssertEqual(nested.localized, "агент не остановился: ВМ не запущена")
        let number = CoreL10n.message("telegramBotAPI.telegram.asked.to.slow.down.for.s", language: "fa", 1234)
        XCTAssertEqual(number.english, "Telegram asked to slow down for 1234 s.")
        XCTAssertTrue(number.localized.contains("۱"))
    }

    func testForcedLanguage() {
        XCTAssertEqual(L10n.string("shortcutRecorder.left", language: "ru"), "Слева")
        XCTAssertEqual(L10n.string("shortcutRecorder.left", language: "uk"), "Ліворуч")
        XCTAssertEqual(L10n.string("shortcutRecorder.left", language: "fa"), "چپ")
        XCTAssertEqual(CoreL10n.string("telegramBotConfirm.this.request.isn.t.waiting.any.more", language: "fa"), "این درخواست دیگر منتظر نیست.")
        XCTAssertEqual(CoreL10n.string("telegramBotFormat.thinking.505", language: "uk"), "Думає")
    }

    func testMissingTranslationFallsBackToEnglish() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("bundle")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        for language in ["en", "ru"] {
            let folder = temporary.appendingPathComponent("\(language).lproj")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let content = language == "en" ? "\"fallback.test\" = \"English fallback\";" : "\"different.key\" = \"Другой ключ\";"
            try content.write(to: folder.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        }
        let bundle = try XCTUnwrap(Bundle(url: temporary))
        XCTAssertEqual(L10n.string("fallback.test", language: "ru", resourceBundle: bundle), "English fallback")
        XCTAssertEqual(CoreL10n.string("fallback.test", language: "ru", resourceBundle: bundle), "English fallback")
    }

    func testPackagedResourceBundles() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Dictator.app")
        defer { try? FileManager.default.removeItem(at: temporary.deletingLastPathComponent()) }
        let contents = temporary.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "org.telegram.agent-harness.localization-test", "CFBundlePackageType": "APPL", "CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": languages]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        for (name, source) in [("AgentHarness_AgentHarnessApp", L10n.bundle), ("AgentHarness_HarnessCore", CoreL10n.bundle)] {
            try FileManager.default.copyItem(at: source.bundleURL, to: resources.appendingPathComponent("\(name).bundle"))
        }
        let app = try XCTUnwrap(Bundle(url: temporary))
        let appStrings = try XCTUnwrap(L10n.resourceBundle(in: app))
        let coreStrings = try XCTUnwrap(CoreL10n.resourceBundle(in: app))
        XCTAssertEqual(L10n.string("shortcutRecorder.left", language: "fa", resourceBundle: appStrings), "چپ")
        XCTAssertEqual(CoreL10n.string("telegramBotConfirm.this.request.isn.t.waiting.any.more", language: "ru", resourceBundle: coreStrings), "Этот запрос больше не ожидает ответа.")
        let appInfo = try PropertyListSerialization.propertyList(from: Data(contentsOf: package.appendingPathComponent("App/Info.plist")), format: nil) as? [String: Any]
        XCTAssertEqual(appInfo?["CFBundleLocalizations"] as? [String], languages)
        XCTAssertEqual(appInfo?["CFBundleDevelopmentRegion"] as? String, "en")
        let script = try String(contentsOf: package.appendingPathComponent("build.sh"))
        XCTAssertTrue(script.contains(#"cp -R "$BIN_DIR/$bundle.bundle" "$STAGED/Contents/Resources/$bundle.bundle""#))
    }

    func testBuiltInMetadataCoverage() throws {
        let base = try strings(directory("HarnessCore", "en").appendingPathComponent("Localizable.strings"))
        let repository = package.deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repository.appendingPathComponent("packages/LocalAgent/Sources/LocalAgent/Resources/telegram-tools.json"))
        let catalogue = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let tools = try XCTUnwrap(catalogue["tools"] as? [[String: Any]])
        for tool in tools {
            let name = try XCTUnwrap(tool["name"] as? String)
            for field in ["title", "subtitle"] {
                XCTAssertEqual(base["telegram.tool.\(name).\(field)"], tool[field] as? String, name)
            }
        }
        for group in try XCTUnwrap(catalogue["groups"] as? [[String: String]]) {
            XCTAssertEqual(base["telegram.group.\(try XCTUnwrap(group["id"]))"], group["title"])
        }
        let plugins = try FileManager.default.contentsOfDirectory(at: package.appendingPathComponent("plugins"), includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }
        let property = try NSRegularExpression(pattern: #"(?m)^(id|summary): (.+)$"#)
        let secret = try NSRegularExpression(pattern: #"(?m)^  ([A-Z_]+): (.+)$"#)
        for file in plugins {
            let source = try String(contentsOf: file)
            guard source.hasPrefix("---") else { continue }
            let front = try XCTUnwrap(source.components(separatedBy: "---").dropFirst().first) as NSString
            var fields: [String: String] = [:]
            for match in property.matches(in: front as String, range: NSRange(location: 0, length: front.length)) {
                fields[front.substring(with: match.range(at: 1))] = front.substring(with: match.range(at: 2))
            }
            let id = try XCTUnwrap(fields["id"])
            XCTAssertEqual(base["service.\(id).summary"], fields["summary"], id)
            for match in secret.matches(in: front as String, range: NSRange(location: 0, length: front.length)) {
                let name = front.substring(with: match.range(at: 1))
                XCTAssertEqual(base["service.secret.\(name)"], front.substring(with: match.range(at: 2)), name)
            }
        }
        for id in ["toolbox", "memory", "whisper", "speech", "office", "devkit", "browser", "search", "desktop", "tinyasr"] {
            for field in ["summary", "detail"] {
                XCTAssertNotNil(base["vm.\(id).\(field)"], id)
            }
        }
    }

    func testEveryLookupKeyExists() throws {
        for (module, helper) in [("AgentHarnessApp", "L10n"), ("HarnessCore", "CoreL10n")] {
            let base = try strings(directory(module, "en").appendingPathComponent("Localizable.strings"))
            let plural = try plurals(directory(module, "en").appendingPathComponent("Localizable.stringsdict"))
            let keys = Set(base.keys).union(plural.keys)
            let expression = try NSRegularExpression(pattern: #"\b"# + helper + #"\.(?:tr|message|string)\("([^"]+)""#)
            let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: package.appendingPathComponent("Sources/\(module)"), includingPropertiesForKeys: nil))
            for case let file as URL in enumerator where file.pathExtension == "swift" {
                let source = try String(contentsOf: file)
                let text = source as NSString
                for match in expression.matches(in: source, range: NSRange(location: 0, length: text.length)) {
                    let key = text.substring(with: match.range(at: 1))
                    XCTAssertTrue(keys.contains(key), "\(file.lastPathComponent): \(key)")
                }
            }
        }
    }

    private func runLocalizationLint(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", package.appendingPathComponent("Tests/LocalizationLint.py").path] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
    }

    func testNoUnlocalizedUIArguments() throws {
        try runLocalizationLint([package.path])
    }

    func testLintDetectsRawMultilineConditionalAndInterpolatedUI() throws {
        try runLocalizationLint(["--self-test"])
    }

    func testPersianParagraphDirectionPreservesTextAndAttributes() throws {
        let sentinel = NSAttributedString.Key("sentinel")
        let value = NSAttributedString(string: "Dictator آماده است", attributes: [sentinel: "keep"])
        let persian = L10n.directionalText(value, rtl: true)
        XCTAssertEqual(persian.string, value.string)
        XCTAssertEqual(persian.attribute(sentinel, at: 0, effectiveRange: nil) as? String, "keep")
        let paragraph = try XCTUnwrap(persian.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.baseWritingDirection, .rightToLeft)
        XCTAssertNil(value.attribute(.paragraphStyle, at: 0, effectiveRange: nil))
        XCTAssertTrue(L10n.directionalText(value, rtl: false) === value)
    }

    func testLegacyDiagnosticsLocalizeWithoutChangingUnknownText() {
        XCTAssertEqual(CoreL10n.diagnostic("only /mcp add can be pasted here", language: "ru"), "Здесь можно вставить только /mcp add")
        XCTAssertEqual(CoreL10n.diagnostic("only mcp add can be pasted here", language: "uk"), "Тут можна вставити лише mcp add")
        XCTAssertEqual(CoreL10n.diagnostic("the server stopped: the sign-in expired", language: "fa").replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: ""), "سرور متوقف شد: مهلت ورود تمام شد")
        XCTAssertEqual(CoreL10n.diagnostic("Files", language: "ru"), "Files")
        XCTAssertEqual(CoreL10n.diagnostic("External error: preserve %1$@ and paths /tmp/a", language: "ru"), "External error: preserve %1$@ and paths /tmp/a")
        XCTAssertEqual(CoreL10n.diagnostic("the server stopped: HTTP 500", language: "en"), "the server stopped: HTTP 500")
    }

    func testDiagnosticCountPluralsAndReorderedArguments() {
        let message = "The agent couldn't check 1 new message(s); the next run looks at them again: no response"
        XCTAssertEqual(CoreL10n.diagnostic(message, language: "ru"), "Агент не смог проверить 1 новое сообщение; он вернётся к нему при следующем запуске: Нет ответа")
        let few = message.replacingOccurrences(of: "check 1 ", with: "check 2 ")
        XCTAssertTrue(CoreL10n.diagnostic(few, language: "uk").contains("2 нові повідомлення"))
        let many = message.replacingOccurrences(of: "check 1 ", with: "check 5 ")
        XCTAssertTrue(CoreL10n.diagnostic(many, language: "ru").contains("5 новых сообщений"))
        XCTAssertTrue(CoreL10n.diagnostic(message, language: "fa").contains("۱"))
        let update = "Dictator couldn't replace itself with 42 after 1 tries. Download it again and move it to Applications."
        let persian = CoreL10n.diagnostic(update, language: "fa").replacingOccurrences(of: "\u{2068}", with: "").replacingOccurrences(of: "\u{2069}", with: "")
        XCTAssertTrue(persian.contains("۱ تلاش"))
        XCTAssertTrue(persian.contains("نسخهٔ ۴۲"))
        XCTAssertTrue(CoreL10n.diagnostic(update, language: "en").contains("after 1 try."))
    }
}

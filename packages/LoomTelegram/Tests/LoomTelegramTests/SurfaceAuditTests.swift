import XCTest
import LoomTelegram
import LoomCore

final class SurfaceAuditTests: XCTestCase {

    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }
    let loom = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func swiftFiles(_ dir: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
    }

    private func source(_ file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
    }

    func testRuntimeReachesNothingOutsideTheEngine() throws {
        let forbidden = [
            #"NSWorkspace\.shared\.(open|launch|activate|selectFile|openApplication|setDesktopImage|recycle)"#,
            #"URLSession"#, #"URLRequest"#, #"NSURLConnection"#, #"\bProcess\("#, #"posix_spawn"#, #"\bdlopen"#, #"\bsystem\("#,
            #"NSAppleScript"#, #"WKWebView"#, #"NSImage\(contentsOf"#, #"NSImage\(byReferencing"#, #"CGImageSourceCreateWithURL"#,
            #"contentsOfFile"#, #"FileManager"#, #"Data\(contentsOf"#, #"String\(contentsOf"#, #"URL\(string"#, #"URL\(fileURLWithPath"#,
            #"NSPasteboard"#, #"NSSharingService"#, #"UserDefaults"#, #"Keychain|SecItem"#,
        ].map { try! NSRegularExpression(pattern: $0) }
        let allowed: [String: [String]] = [
            "LoomUI/ScreenResolver.swift": ["FileManager", "Data(contentsOf"],
            "LoomUI/OverrideWatcher.swift": ["FileManager"],
            "LoomTelegram/Prelude.swift": ["URL(fileURLWithPath", "contentsOfFile", "String(contentsOf", "FileManager"],
            "LoomTelegram/LoomTelegramResources.swift": ["URL(fileURLWithPath", "String(contentsOf"],
            "LoomTelegram/ScreenExamples.swift": ["FileManager", "Data(contentsOf", "String(contentsOf"],
            "LoomTelegram/SkinContracts.swift": ["Data(contentsOf"],
            "LoomTelegram/SkinFolder.swift": ["FileManager", "Data(contentsOf"],
            "LoomTelegram/TelegramLibraries.swift": ["Data(contentsOf"],
            "LoomTelegram/TelegramModules.swift": ["String(contentsOf"],
            "LoomUI/TextSelection.swift": ["NSPasteboard"],
            "LoomUI/Drop.swift": ["NSPasteboard"],
            "LoomUI/CodeField.swift": ["NSPasteboard"],
        ]
        var hits: [String] = []
        for module in ["LoomCore", "LoomUI", "LoomTelegram"] {
            for file in swiftFiles(loom.appendingPathComponent("Sources/\(module)")) {
                let name = "\(module)/\(file.lastPathComponent)"
                let text = try source(file)
                for (n, line) in text.components(separatedBy: "\n").enumerated() {
                    let range = NSRange(line.startIndex..., in: line)
                    for pattern in forbidden {
                        guard let m = pattern.firstMatch(in: line, range: range), let r = Range(m.range, in: line) else { continue }
                        if (allowed[name] ?? []).contains(where: { line[r].hasPrefix($0) || $0.hasPrefix(String(line[r])) }) { continue }
                        hits.append("\(name):\(n + 1): \(line.trimmingCharacters(in: .whitespaces))")
                    }
                }
            }
        }
        XCTAssertEqual(hits, [], "Loom documents reach the outside world only through typed host capabilities (E-021, E-032)")
    }

    func testDebugToolingStaysOutOfRelease() throws {
        let app = loom.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Telegram-Mac")
        guard FileManager.default.fileExists(atPath: app.path) else { throw XCTSkip("no app sources next to the package") }
        let gated = ["LoomDebugPreview", "LoomDebugEditor", "LoomPreviewWindow", "chatFile(", "LoomLiveRegistry", "LoomAgentTools", "LoomDirectoryHost", "\"Telegram Loom Screens\"", "useInProcessCompiler"]
        let signed = ["LocalAgentHooksInstall.swift": ["LoomAgentTools", "LoomDirectoryHost"]]
        var leaks: [String] = []
        var checked = 0
        for file in swiftFiles(app) {
            let text = try source(file)
            guard gated.contains(where: { text.contains($0) }) else { continue }
            let shipped = signed[file.lastPathComponent] ?? []
            if !shipped.isEmpty {
                XCTAssertTrue(text.contains("requireSignatures: telegramLoomUI.resolver.requireSignatures"), "the agent's screen changes are signed like every override")
                XCTAssertTrue(text.contains("grantsAppAccess: telegramLoomUI.resolver.grantsAppAccess"), "the agent's screen changes get no more access than an override")
                XCTAssertTrue(text.contains("if changes.contains(name), let id = screen, LocalAgentActionDispatcher.isLockedScreen(id) {"), "the agent can't change a locked screen")
            }
            var frames: [(debug: Bool, inverse: Bool, other: Bool)] = []
            for (n, raw) in text.components(separatedBy: "\n").enumerated() {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#if ") {
                    let condition = String(line.dropFirst(4))
                    frames.append((debug: condition.contains("DEBUG") && !condition.contains("!DEBUG") && !condition.contains("||"), inverse: false, other: false))
                    continue
                }
                if line.hasPrefix("#elseif") || line == "#else" {
                    if !frames.isEmpty { frames[frames.count - 1].inverse = true }
                    continue
                }
                if line.hasPrefix("#endif") {
                    _ = frames.popLast()
                    continue
                }
                if line.hasPrefix("//") { continue }
                guard let token = gated.first(where: { line.contains($0) && !shipped.contains($0) }) else { continue }
                checked += 1
                if !frames.contains(where: { $0.debug && !$0.inverse }) {
                    leaks.append("\(file.lastPathComponent):\(n + 1): \(token)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 0)
        XCTAssertEqual(leaks, [], "debug overrides, checkout live reload and chat previews must be compiled out of Release, and agent tools stay in their signed installer (E-032)")
    }

    func testReleaseRequiresSignedOverrides() throws {
        let root = loom.deletingLastPathComponent().deletingLastPathComponent()
        let files = ["Telegram-Mac/packages-integration/hooks/LoomUIActionsInstall.swift", "packages/InputDataUI/Sources/InputDataUI/LoomInterfaceActions.swift"]
        let texts = files.compactMap { try? source(root.appendingPathComponent($0)) }
        guard texts.count == files.count else { throw XCTSkip("no app sources next to the package") }
        let text = texts.joined(separator: "\n")
        for name in ["ui.ask", "ui.confirm", "ui.choose", "ui.confirmOption", "ui.confirmDestructive", "ui.menu"] {
            let start = try XCTUnwrap(text.range(of: "libraries.implementAsync(\"\(name)\")"), name)
            let end = text.range(of: "libraries.implement", range: start.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
            XCTAssertTrue(text[start.upperBound..<end].contains("call.waiveTimeout()"), "\(name) drops an answer that comes after a minute")
        }
    }
}

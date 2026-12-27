import Foundation
import XCTest

final class PushedPageTitleTests: XCTestCase {
    private func sources() throws -> [URL] {
        let packages = featureLoomFile("")
        let folders = try FileManager.default.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil).map { $0.appendingPathComponent("Sources") }
        return (folders + [packages.deletingLastPathComponent().appendingPathComponent("Telegram-Mac")]).flatMap { folder in
            FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)?.compactMap { $0 as? URL } ?? []
        }.filter { ["loom", "swift"].contains($0.pathExtension) && !$0.lastPathComponent.hasSuffix(".test.loom") && FileManager.default.fileExists(atPath: $0.path) }
    }

    private func matches(_ pattern: String, _ text: String) throws -> [String] {
        try NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    func testEveryPushedPageHasATitle() throws {
        let files = try sources()
        let documents = Dictionary(files.filter { $0.pathExtension == "loom" }.map { ($0.deletingPathExtension().lastPathComponent, $0) }) { first, _ in first }
        let calls = #"ui\.push\("([^"]+)""#, choices = #"ui\.open\("([^"]+)"[^\n]*"push"[,)]"#, profile = #"pushLoomScreen\("([^"]+)""#, pairs = #""([^"]+)", \.push\)"#
        let screens = #"LoomScreens\.open\("([^"]+)"(?:(?!LoomScreens\.|native: \["title":)[\s\S])*?presentation: \.push"#
        var pushed: Set<String> = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            guard text.contains("push") else { continue }
            for pattern in file.pathExtension == "loom" ? [calls, choices] : [profile, pairs, screens] { try pushed.formUnion(matches(pattern, text)) }
        }
        let pages = pushed.compactMap { id in documents[id].map { (id, $0) } }
        let untitled = try pages.filter { _, file in
            try matches(#"(?m)^(title ".|meta navigationTitleState = "|meta sections = "|meta header = false)"#, String(contentsOf: file, encoding: .utf8)).isEmpty
        }.map(\.0)
        XCTAssertTrue(pushed.isSuperset(of: ["settings.auto_download", "storage.exceptions", "peer.members"]))
        XCTAssertEqual(Set(untitled), ["channel.eventlog", "community.intro", "plugin.mount"])
    }
}

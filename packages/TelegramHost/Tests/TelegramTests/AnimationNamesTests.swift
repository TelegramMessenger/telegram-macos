import Foundation
import LocalAnimations
import XCTest

final class AnimationNamesTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL

    private func matches(_ pattern: String, in text: String) throws -> [String] {
        try NSRegularExpression(pattern: pattern).matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    private func documents() throws -> [URL] {
        let packages = Self.root.appendingPathComponent("packages")
        let folders = try FileManager.default.contentsOfDirectory(atPath: packages.path).filter { $0 != "Loom" }.map { packages.appendingPathComponent($0 + "/Sources") } + [Self.root.appendingPathComponent("skins")]
        return folders.flatMap { FileManager.default.enumerator(at: $0, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [] }
            .filter { $0.pathExtension == "loom" && !$0.lastPathComponent.hasSuffix(".test.loom") }
    }

    func testEveryAnimationNameInTheDocumentsHasAFile() throws {
        let animations = Set(LocalAnimatedSticker.allCases.map(\.rawValue))
        var found: Set<String> = [], missing: Set<String> = []
        for document in try documents() {
            let text = try String(contentsOf: document, encoding: .utf8)
            let literals = try matches(#""(?:lottie:(?!data:)(?:app\.)?|frames:app\.)(\w+)[:"]"#, in: text) + matches(#"\b(?:lottie\w*|hoverLottie)"?: "(\w+)""#, in: text)
            for literal in literals {
                let built = literal.hasSuffix("_") ? animations.filter { $0.hasPrefix(literal) } : [literal]
                if built.isEmpty { missing.insert(document.lastPathComponent + ": " + literal) }
                found.formUnion(built)
                for name in built where LocalAnimatedSticker(rawValue: name)?.data == nil { missing.insert(document.lastPathComponent + ": " + name) }
            }
        }
        XCTAssertEqual(missing.sorted(), [])
        XCTAssertTrue(found.isSuperset(of: ["login_airplane", "menu_smile", "menu_speaker", "dice_roll", "premium_gift_3"]), "\(found.sorted())")
    }

    func testEveryAnimationOfTheCodeHasAFileExceptTwoThatTheAppNoLongerHas() {
        XCTAssertEqual(LocalAnimatedSticker.allCases.filter { $0.data == nil }.map(\.rawValue).sorted(), ["sad", "success"])
        XCTAssertNotNil(Bundle.main.url(forResource: "archiveAvatar", withExtension: "json"))
    }
}

import Foundation
import InAppSettings
import TelegramCore
import XCTest

final class ChatAIEditorSettingsTests: XCTestCase {
    func testModeAndCloudStyleForAllKindsAndReferences() throws {
        let translate = ChatAIEditorSettings(kind: .translate, language: "de", emojify: true, style: .standard("formal"))
        XCTAssertEqual(translate.kind, .translate)
        XCTAssertEqual(translate.style, .standard("formal"))
        XCTAssertNotNil(translate.mode)
        let translateCloud = try XCTUnwrap(translate.cloudStyle)
        XCTAssertEqual(translateCloud.toLanguage, "de")
        XCTAssertTrue(translateCloud.emojify)
        XCTAssertFalse(translateCloud.proofread)
        XCTAssertEqual(translateCloud.tone, .standard("formal"))

        let custom = ChatAIEditorSettings(kind: .style, emojify: false, style: .custom(id: 42, accessHash: 99))
        XCTAssertEqual(custom.style, .custom(id: 42, accessHash: 99))
        XCTAssertEqual(custom.cloudStyle?.tone, .custom(id: 42, accessHash: 99))

        let slug = ChatAIEditorSettings(kind: .style, emojify: true, style: .slug("pirate"))
        XCTAssertEqual(slug.style, .slug("pirate"))
        XCTAssertEqual(slug.cloudStyle?.tone, .slug("pirate"))

        let fix = ChatAIEditorSettings(kind: .fix)
        XCTAssertEqual(fix.cloudStyle?.proofread, true)
        XCTAssertNil(fix.cloudStyle?.tone)

        XCTAssertNil(ChatAIEditorSettings(kind: .translate, language: "").cloudStyle)
        XCTAssertNil(ChatAIEditorSettings(kind: .style, emojify: false, style: nil).cloudStyle)
    }

    func testCodableRoundTrip() throws {
        let samples: [ChatAIEditorSettings] = [
            ChatAIEditorSettings(kind: .translate, language: "fr", emojify: true, style: .standard("casual")),
            ChatAIEditorSettings(kind: .style, emojify: false, style: .custom(id: 7, accessHash: 11)),
            ChatAIEditorSettings(kind: .style, emojify: true, style: .slug("brief")),
            ChatAIEditorSettings(kind: .fix),
        ]
        for sample in samples {
            let data = try JSONEncoder().encode(sample)
            let decoded = try JSONDecoder().decode(ChatAIEditorSettings.self, from: data)
            XCTAssertEqual(decoded, sample)
            XCTAssertEqual(decoded.style, sample.style)
            XCTAssertEqual(decoded.cloudStyle, sample.cloudStyle)
        }
    }
}

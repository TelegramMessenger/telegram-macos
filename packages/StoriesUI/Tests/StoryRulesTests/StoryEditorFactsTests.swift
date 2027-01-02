import Foundation
import LoomApp
import XCTest
@testable import StoryRules

final class StoryEditorFactsTests: XCTestCase {
    private static let facts: [String: WritableKeyPath<StoryEditorFacts, Bool>] = [
        "hasSource": \.hasSource, "busy": \.busy, "closing": \.closing, "confirming": \.confirming, "saving": \.saving, "sharing": \.sharing, "choosing": \.choosing,
        "noteCamera": \.noteCamera, "insetGesture": \.insetGesture, "hasCanvas": \.hasCanvas, "adjustments": \.adjustments, "editingSoundtrack": \.editingSoundtrack,
        "editingCollage": \.editingCollage, "editingCaption": \.editingCaption, "framing": \.framing, "enhancing": \.enhancing, "editor": \.editor, "video": \.video,
        "audio": \.audio, "tile": \.tile, "transition": \.transition,
    ]

    private func facts(_ names: String...) -> StoryEditorFacts {
        var facts = StoryEditorFacts()
        for name in names { facts[keyPath: Self.facts[name]!] = true }
        return facts
    }

    private func whatChanges<Answer: Equatable>(_ facts: StoryEditorFacts, _ answer: (StoryEditorFacts) -> Answer) -> Set<String> {
        Set(Self.facts.filter { _, fact in
            var changed = facts
            changed[keyPath: fact].toggle()
            return answer(changed) != answer(facts)
        }.keys)
    }

    func testTheRecordHasEveryFactUnderItsName() {
        XCTAssertEqual(Set(StoryEditorFacts().record.keys), Set(Self.facts.keys))
        for (name, _) in Self.facts {
            XCTAssertEqual(facts(name).record.filter { $0.value == true }.map(\.key), [name])
        }
    }

    func testWhatStopsAnEdit() {
        let editor = facts("hasSource", "editor", "video")
        XCTAssertTrue(editor.canEdit && editor.showsInsetSelection && editor.canBeginFraming && editor.playsAnimatedPhoto)
        XCTAssertEqual(whatChanges(editor, \.canEdit), ["busy", "noteCamera"])
        XCTAssertEqual(whatChanges(editor, \.showsInsetSelection), ["busy", "noteCamera", "closing", "sharing", "adjustments", "editingSoundtrack", "hasCanvas", "editingCollage"])
        XCTAssertEqual(whatChanges(editor, \.canBeginFraming), ["busy", "noteCamera", "closing", "sharing", "adjustments", "editingSoundtrack", "hasCanvas", "editingCollage",
                                                                 "editor", "insetGesture", "enhancing", "framing"])
        XCTAssertEqual(whatChanges(editor, \.playsAnimatedPhoto), ["busy", "closing", "sharing", "hasCanvas", "adjustments", "enhancing", "framing", "insetGesture"])
    }

    func testMentionsAreOfferedWhileTheCaptionIsEdited() {
        XCTAssertFalse(facts("hasSource", "editor").canMention)
        let caption = facts("hasSource", "editor", "editingCaption")
        XCTAssertTrue(caption.canMention)
        XCTAssertEqual(whatChanges(caption, \.canMention), ["editor", "editingCaption", "adjustments", "sharing", "closing", "confirming", "hasCanvas"])
    }

    func testTheScreenReadsTheStateThatFollowsFromTheFacts() throws {
        let fields = ["editor": "editorActive", "adjustments": "adjustmentsOpen", "busy": "busy", "choosing": "choosing", "closing": "closing", "confirming": "confirmingClose",
                      "saving": "savingDraft", "hasCanvas": "hasCanvas", "hasSource": "hasSource", "video": "sourceIsVideo", "editingCaption": "isEditingCaption",
                      "framing": "hasActiveGesture", "insetGesture": "hasActiveGesture", "noteCamera": "hasNoteCamera", "editingCollage": "isEditingCollageFromEditor",
                      "tile": "editingVideoTile", "audio": "hasSoundtrack", "editingSoundtrack": "editingSoundtrack"]
        for name in Self.facts.keys {
            XCTAssertEqual(facts(name).state.filter { $0.value == true }.map(\.key), fields[name].map { [$0] } ?? [], name)
        }
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let screen = try String(contentsOf: package.appendingPathComponent("Sources/StoriesUI/Loom/stories.creation.loom"), encoding: .utf8)
        for field in StoryEditorFacts().state.keys + StoryPhotoCollage.state(filling: nil, tiles: 0, finished: nil).keys {
            XCTAssertNotNil(screen.range(of: "\\bs\\.\(field)\\b", options: .regularExpression), field)
        }
    }
}

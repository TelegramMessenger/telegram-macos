import Foundation
import LoomCore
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

    func testTheSpaceKeyFollowsTheFacts() throws {
        let stage = try StoryStageDocument()
        func key(_ facts: StoryEditorFacts) -> Value { stage.decide("playbackKey", facts.record) }
        let video = facts("hasSource", "editor", "video"), tile = facts("editingCollage", "tile")
        XCTAssertEqual(key(video), "media")
        XCTAssertEqual(key(facts("hasSource", "editor", "audio")), "media")
        XCTAssertEqual(key(facts("hasSource", "editor")), .null)
        XCTAssertEqual(key(tile), "tile")
        let always: Set = ["closing", "busy", "choosing", "sharing", "confirming", "saving", "hasCanvas", "transition", "framing", "insetGesture"]
        XCTAssertEqual(whatChanges(video, key), always.union(["tile", "editor", "adjustments", "video", "noteCamera"]))
        XCTAssertEqual(whatChanges(tile, key), always.union(["tile"]))
    }

    func testATapOnThePreviewFollowsTheFacts() throws {
        let stage = try StoryStageDocument()
        func tap(_ facts: StoryEditorFacts, inInset: Bool = false, selected: Bool = false) -> Value {
            stage.decide("previewTap", facts.record.merging(["inInset": .bool(inInset), "insetSelected": .bool(selected)]))
        }
        let editor = facts("hasSource", "editor", "video")
        XCTAssertEqual(tap(editor), "edit")
        XCTAssertEqual(tap(editor, inInset: true, selected: true), "selectInset")
        XCTAssertEqual(tap(editor, selected: true), "deselectInset")
        XCTAssertEqual(tap(facts("hasSource", "editor", "editingCaption")), "focusStage")
        XCTAssertEqual(whatChanges(editor) { tap($0) }, ["hasSource", "busy", "closing", "sharing", "adjustments", "editingSoundtrack", "hasCanvas", "noteCamera", "insetGesture",
                                                         "editingCollage", "framing", "enhancing", "editingCaption"])
    }

    func testTheCaptionLeavesRoomForTheSoundButtonOfAVideo() throws {
        let stage = try StoryStageDocument()
        func width(_ facts: StoryEditorFacts) -> Value { stage.decide("captionWidth", facts.record.merging(["width": 400.0])) }
        let video = facts("hasSource", "editor", "video")
        XCTAssertEqual(width(video), 283.0)
        XCTAssertEqual(width(facts("hasSource", "editor")), 324.0)
        XCTAssertEqual(whatChanges(video, width), ["editor", "video", "adjustments"])
    }

    func testAnEditorCanBeSwipedAwayOnlyWhileItIsIdle() throws {
        let stage = try StoryStageDocument()
        func dismissal(_ facts: StoryEditorFacts) -> Value { stage.decide("editorDismissal", facts.record.merging(["draft": ["imported": true, "period": 24]])) }
        let editor = facts("hasSource", "editor", "video")
        XCTAssertEqual(dismissal(editor), "dismiss")
        XCTAssertEqual(whatChanges(editor, dismissal), ["hasSource", "busy", "closing", "confirming", "saving", "sharing", "choosing", "noteCamera", "insetGesture", "hasCanvas",
                                                        "adjustments", "editingSoundtrack", "editingCollage", "editingCaption"])
    }

    func testTheScreenReadsTheStateThatFollowsFromTheFacts() throws {
        let fields = ["editor": "editorActive", "adjustments": "adjustmentsOpen", "busy": "busy", "choosing": "choosing", "closing": "closing", "confirming": "confirmingClose",
                      "saving": "savingDraft", "hasCanvas": "hasCanvas", "hasSource": "hasSource", "video": "sourceIsVideo", "editingCaption": "isEditingCaption",
                      "framing": "hasActiveGesture", "insetGesture": "hasActiveGesture", "noteCamera": "hasNoteCamera", "editingCollage": "isEditingCollageFromEditor",
                      "tile": "editingVideoTile", "audio": "hasSoundtrack", "editingSoundtrack": "editingSoundtrack"]
        for name in Self.facts.keys {
            XCTAssertEqual(facts(name).state.filter { $0.value == true }.map(\.key), fields[name].map { [$0] } ?? [], name)
        }
        let screen = try StoryStageDocument.source("stories.creation.loom")
        for field in StoryEditorFacts().state.keys + StoryPhotoCollage.state(filling: nil, tiles: 0, finished: nil).keys {
            XCTAssertNotNil(screen.range(of: "\\bs\\.\(field)\\b", options: .regularExpression), field)
        }
    }
}

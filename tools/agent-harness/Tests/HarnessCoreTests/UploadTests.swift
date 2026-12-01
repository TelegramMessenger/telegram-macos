import XCTest
@testable import HarnessCore

final class UploadTests: XCTestCase {
    func testStoreKeepsUploadsUntilTheyExpire() {
        let store = UploadStore(lifetime: 60)
        let start = Date()
        let upload = store.add(name: "../../etc/report.pdf", mimeType: "application/pdf", data: Data([1, 2, 3]), now: start)
        XCTAssertEqual(upload.name, "report.pdf")
        XCTAssertTrue(upload.id.hasPrefix("up_"))
        XCTAssertEqual(store.upload(id: upload.id, now: start)?.data, Data([1, 2, 3]))
        XCTAssertNil(store.upload(id: upload.id, now: start.addingTimeInterval(61)))
    }

    func testStoreDropsOldestOverCapacity() {
        let store = UploadStore(capacity: 10)
        let first = store.add(name: "a", mimeType: "", data: Data(count: 8))
        let second = store.add(name: "b", mimeType: "", data: Data(count: 8))
        XCTAssertNil(store.upload(id: first.id))
        XCTAssertEqual(store.upload(id: second.id)?.mimeType, "application/octet-stream")
    }

    func testHiddenNamesAreRenamed() {
        XCTAssertEqual(UploadStore.fileName(".bashrc"), "file.bashrc")
        XCTAssertEqual(UploadStore.fileName(""), "file")
    }

    func testParseValidatesFiles() {
        XCTAssertEqual(try UploadStore.parse(nil).get().count, 0)
        let files = try? UploadStore.parse([["name": "a.txt", "mime_type": "text/plain", "data": Data("hi".utf8).base64EncodedString()]]).get()
        XCTAssertEqual(files?.first?.data, Data("hi".utf8))
        XCTAssertNotNil(UploadStore.parse([["name": "a", "data": "%%%"]]).failureMessage)
        XCTAssertNotNil(UploadStore.parse("nope").failureMessage)
    }

    func testNoteListsIdsAndTool() {
        let upload = UploadStore().add(name: "photo.jpg", mimeType: "image/jpeg", data: Data(count: 2048))
        let note = UploadStore.note([upload])
        XCTAssertTrue(note.contains(upload.id))
        XCTAssertTrue(note.contains("open_attachment"))
        XCTAssertTrue(note.contains("leave region out"), "an empty region makes vision_analyze fail")
    }

    func testNoteLetsMacVisionAnswerOnlyWhenItSawSomething() {
        let upload = UploadStore().add(name: "card.png", mimeType: "image/png", data: Data(count: 2048))
        let plain = UploadStore.note([upload])
        XCTAssertFalse(plain.contains("without opening the file"))
        XCTAssertTrue(plain.contains("mcp__media__analyze_image"))
        let seen = UploadStore.note([upload], briefs: [upload.id: "text: \"HARNESS 4217\""])
        XCTAssertTrue(seen.contains("answer from it without opening the file"))
        XCTAssertTrue(seen.contains("Mac Vision: text: \"HARNESS 4217\""))
        XCTAssertTrue(seen.contains(MediaAnalyzer.cutMark.trimmingCharacters(in: .whitespaces)), "the note names the mark a cut-short text ends with")
    }

    func testAgentGuidanceDoesNotContradictItself() {
        let soul = GuestFiles.soul(config: .default)
        XCTAssertTrue(soul.contains("mcp__tasks__set_timer"))
        XCTAssertTrue(soul.contains("never needs a skill"))
        XCTAssertEqual(soul.components(separatedBy: "Memory can be out of date").count, 2)
        XCTAssertFalse(soul.contains("Before answering anything personal or about the past, recall."))
        XCTAssertFalse(GuestSkills.followUps.contains("Use for \"what did I miss\""))
        XCTAssertFalse(GuestSkills.telegramScreen.contains("Say in one line what you are about to do"))
    }

    func testNoteTellsHowToHearAudio() {
        let upload = UploadStore().add(name: "Niko B - Why's this dealer.mp3", mimeType: "audio/mpeg", data: Data(count: 4096))
        let note = UploadStore.note([upload])
        XCTAssertTrue(note.contains(upload.id))
        XCTAssertTrue(note.contains("transcribe_audio"))
        XCTAssertTrue(note.contains("audio/mpeg"))
        XCTAssertFalse(UploadStore.note([UploadStore().add(name: "a.txt", mimeType: "text/plain", data: Data("x".utf8))]).contains("transcribe_audio"))
    }

    func testBridgeListsAttachmentTool() {
        XCTAssertTrue(ToolCatalog.telegram.tools.contains { $0["name"] as? String == "open_attachment" })
        XCTAssertTrue(GuestFiles.harnessMCP.contains("def open_attachment"))
    }
}

private extension Result {
    var failureMessage: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}

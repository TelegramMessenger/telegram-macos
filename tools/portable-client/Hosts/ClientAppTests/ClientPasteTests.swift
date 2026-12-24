@testable import ClientApp
import Foundation
import PlatformServices
import Postbox
import TelegramCore
import XCTest

final class ClientPasteTests: XCTestCase {
    private let jpeg = PlatformPasteboardType("public.jpeg")
    private lazy var photo = try? Data(contentsOf: Self.sample("photo.jpg"))

    private static func sample(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/sample/\(name)").standardized
    }

    private func board(_ contents: [PlatformPasteboardType: Data], files: [URL] = []) -> MemoryPasteboard {
        let board = MemoryPasteboard()
        if !files.isEmpty { XCTAssertTrue(board.writeFileURLs(files)) } else { _ = board.declareTypes(Array(contents.keys)) }
        for (type, data) in contents { _ = board.setData(data, forType: type) }
        return board
    }

    private func open(_ test: String) throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("the chats") { !sample.chats.isEmpty }
        let chat = try XCTUnwrap(sample.chats.first)
        sample.app.main?.open(PeerAndThreadId(peerId: chat, threadId: nil))
        try sample.settle("the chat") { sample.shows("draft") && sample.app.main?.takesFiles == true }
        try sample.tap("draft")
        try sample.settle("the caret") { sample.app.window?.editing == true }
        return sample
    }

    private func attached(_ sample: SampleApp) -> [String] { sample.app.window?.value("attached").asList?.compactMap { $0.fields?["name"]?.asString } ?? [] }

    func testFilesComeBeforePicturesAndPicturesBeforeText() throws {
        let text = Data("Lake".utf8), png = Data([1]), file = URL(fileURLWithPath: "/tmp/a.txt")
        XCTAssertEqual(ClientPaste.media(board([.string: text, .png: png], files: [file])), .files([file]))
        XCTAssertEqual(ClientPaste.media(board([.string: text, jpeg: Data([2]), .png: png])), .picture(png, name: "image.png"))
        XCTAssertEqual(ClientPaste.media(board([jpeg: Data([2])])), .picture(Data([2]), name: "image.jpg"))
        XCTAssertNil(ClientPaste.media(board([.string: text])))
        XCTAssertNil(ClientPaste.media(board([.png: Data()])))
        XCTAssertEqual(ClientPaste.text(board([.string: text, .png: png])), .text("Lake"))
        XCTAssertNil(ClientPaste.text(board([.png: png])))
    }

    func testAPictureAndFilesWaitAboveTheMessage() throws {
        let sample = try open("media"), picture = try XCTUnwrap(photo)
        sample.app.paste(board([jpeg: picture, .string: Data("https://example.org/photo.jpg".utf8)]))
        try sample.settle("the picture") { self.attached(sample) == ["image.jpg"] }
        sample.app.paste(board([:], files: [Self.sample("photo.jpg")]))
        try sample.settle("the file") { self.attached(sample) == ["image.jpg", "photo.jpg"] }
        XCTAssertEqual(sample.app.window?.value("draft").asString, "")
    }

    func testTextGoesIntoTheMessage() throws {
        let sample = try open("text")
        sample.app.paste(board([.string: Data("Hello".utf8)]))
        try sample.settle("the text") { sample.app.window?.value("draft").asString == "Hello" }
        XCTAssertEqual(attached(sample), [])
    }

    func testAnotherFieldTakesOnlyText() throws {
        let sample = try open("search"), picture = try XCTUnwrap(photo)
        XCTAssertEqual(sample.app.window?.focus(on: "search"), true)
        try sample.settle("the search") { sample.app.window?.painter.field?.element?.style.id == "search" }
        sample.app.paste(board([jpeg: picture, .string: Data("Lake".utf8)]))
        try sample.settle("the words") { sample.app.window?.value("search").asString == "Lake" }
        XCTAssertEqual(attached(sample), [])
    }
}

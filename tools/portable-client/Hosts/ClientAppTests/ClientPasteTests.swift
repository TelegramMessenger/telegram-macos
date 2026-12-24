@testable import ClientApp
import Foundation
import ImageDecodeIsolated
import LoomCore
import PlatformServices
import XCTest

final class ClientPasteTests: XCTestCase {
    private struct Board: PlatformPasteboardReading {
        var filePaths: [String]?
        var text: String?
        var picture: Data?
        var type = PlatformPasteboardType.png

        func string(forType type: PlatformPasteboardType) -> String? { type == .string ? text : nil }
        func data(forType type: PlatformPasteboardType) -> Data? { type == self.type ? picture : nil }
        func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? { picture != nil && types.contains(type) ? type : nil }
    }

    private let picture = Data("picture".utf8), sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    private var files: [String] { ["SampleApp.swift", "ClientPasteTests.swift"].map { sources.appendingPathComponent($0).path } }

    override func setUp() {
        let helpers = HeadlessIsolatedHelpers(), jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 0xFF, 0xD9])
        helpers.handle(IsolatedHelper.imageDecode.name) { [picture] request, reply in
            let photo = PhotoRequest(request.payload).flatMap { $0.input == picture ? EncodedPhoto(width: 640, height: 480, jpeg: jpeg) : nil }
            reply(photo.map { .reply($0.encode()) } ?? .failure(.unsupportedInput))
        }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
    }

    override func tearDown() { Platform.install(Platform.headless()) }

    private func open(_ chat: String = "Design Review") throws -> (SampleApp, Screen) {
        let sample = try SampleApp(self, opensSettings: false), window = try XCTUnwrap(sample.app.window)
        try sample.chat(chat)
        try sample.settle("message field") { window.focusedField == ClientComposer.field }
        return (sample, window)
    }

    private func attached(_ window: Screen) -> [String] {
        (window.value("attached").asList ?? []).compactMap(\.fields).map { "\($0["name"]?.asString ?? "") \($0["photo"] == true ? "photo" : $0["ready"] == true ? "file" : "waits")" }
    }

    func testTheMessageFieldTakesFilesThenTextThenAPicture() throws {
        let (sample, window) = try open()
        sample.app.paste(Board(filePaths: files, text: "SampleApp.swift", picture: picture))
        let first = ["SampleApp.swift file", "ClientPasteTests.swift file"]
        try sample.settle("both files") { attached(window) == first }
        XCTAssertEqual(window.value("draft"), "")
        sample.app.paste(Board(text: "a\tb", picture: picture))
        XCTAssertEqual(window.value("draft"), "a\tb")
        XCTAssertEqual(attached(window), first)
        sample.app.paste(Board(text: " \n", picture: picture))
        try sample.settle("the picture") { attached(window) == first + ["image.png photo"] }
        sample.app.paste(Board())
        sample.app.paste(Board(text: ""))
        sample.app.paste(Board(text: " c"))
        XCTAssertEqual(window.value("draft"), "a\tb c")
        XCTAssertEqual(attached(window).count, 3)
    }

    func testAPictureThatIsNotPNGIsAttachedToo() throws {
        let (sample, window) = try open()
        for (count, name) in ["public.jpeg", "org.webmproject.webp"].enumerated() {
            sample.app.paste(Board(picture: picture, type: PlatformPasteboardType(name)))
            try sample.settle("the picture") { attached(window) == Array(repeating: "image.png photo", count: count + 1) }
        }
        XCTAssertEqual(window.value("draft"), "")
    }

    func testOtherFieldsTakeOnlyText() throws {
        let (sample, window) = try open()
        XCTAssertTrue(window.focus(on: "search"))
        sample.app.paste(Board(filePaths: files, picture: picture))
        sample.app.paste(Board(filePaths: files, text: "Mira", picture: picture))
        sample.draw(3)
        XCTAssertEqual(window.value("search"), "Mira")
        XCTAssertEqual(window.value("draft"), "")
        XCTAssertEqual(attached(window), [])
    }

    func testAnEditedMessageKeepsItsMedia() throws {
        let (sample, window) = try open("Cloud Diary"), history = try XCTUnwrap(sample.app.screens["history"])
        try sample.settle("posts") { history.count("rows") > 1 }
        let key = try XCTUnwrap(history.value("rows").asList?.last?.fields?["k"])
        XCTAssertEqual(history.emitted?("drawnRow", [key, "menu"]), true)
        try sample.tap("Edit")
        try sample.settle("edited post") { window.value("quote") != .null }
        sample.app.paste(Board(picture: picture))
        try sample.settle("the answer") { sample.dialog == "Sorry, you can't attach new media while editing a message." }
        XCTAssertEqual(attached(window), [])
    }
}

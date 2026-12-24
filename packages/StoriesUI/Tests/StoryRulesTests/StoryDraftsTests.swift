import Foundation
import XCTest
@testable import StoryRules

final class StoryDraftsTests: XCTestCase {
    private struct Adjustments: Codable, Equatable { var caption: String? }
    private struct Dual: Codable, Equatable { var zoom = 1.0 }
    private struct Failure: Error {}
    private typealias Store = StoryDraftStore<Adjustments, Dual>
    private typealias Clip = Store.Clip

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("story-drafts-" + UUID().uuidString, isDirectory: true)
    private var store: Store { Store(accountPath: root.path) }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func source(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url
    }

    private func text(_ url: URL?) throws -> String { String(decoding: try Data(contentsOf: XCTUnwrap(url)), as: UTF8.self) }

    private func folders() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: store.directory.path)) ?? [] }

    private func write(_ json: String, id: String, files: [String]) throws {
        let folder = store.directory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in files { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
        try Data(json.utf8).write(to: folder.appendingPathComponent("draft.json"))
    }

    func testAPhotoComesBackWithoutItsSource() throws {
        let photo = try source("photo.heic")
        let saved = try store.save(Clip(media: photo, adjustments: .init(caption: "Hi")))
        try FileManager.default.removeItem(at: photo)
        let draft = try XCTUnwrap(store.list().first)
        XCTAssertEqual(draft.id, saved.id)
        XCTAssertEqual(draft.filename, "media.heic")
        XCTAssertEqual(draft.adjustments, .init(caption: "Hi"))
        XCTAssertEqual(try text(store.media(draft)), "photo.heic")
        XCTAssertNil(store.note(draft))
        XCTAssertNil(try store.canvas(draft))
        XCTAssertNil(try store.collage(draft))
        XCTAssertNil(try store.soundtrack(draft))
        store.remove(draft)
        XCTAssertEqual(folders(), [])
    }

    func testEveryPartOfAVideoComesBack() throws {
        var clip = Clip(media: try source("clip.mp4"), adjustments: .init())
        clip.note = (try source("note.mov"), .init(start: 1, duration: 9, trimStart: 2, trimEnd: 5, dualVideo: Dual(zoom: 2)))
        clip.soundtrack = (try source("song.m4a"), "Song", .init(start: 3, trim: 4...8, volume: 0.5))
        clip.canvas = { Data("canvas".utf8) }
        try store.save(clip)
        let draft = try XCTUnwrap(store.list().first)
        let note = try XCTUnwrap(store.note(draft)), soundtrack = try XCTUnwrap(store.soundtrack(draft))
        XCTAssertEqual(try text(note.file), "note.mov")
        XCTAssertEqual(note.timing, clip.note?.timing)
        XCTAssertEqual(try text(soundtrack.file), "song.m4a")
        XCTAssertEqual(soundtrack.title, "Song")
        XCTAssertEqual([soundtrack.timing.start, soundtrack.timing.trim.lowerBound, soundtrack.timing.trim.upperBound], [3, 4, 8])
        XCTAssertEqual(soundtrack.timing.volume, 0.5)
        XCTAssertEqual(try store.canvas(draft), Data("canvas".utf8))
    }

    func testACollageKeepsItsTilesInOrder() throws {
        let framing = StoryCollageFraming(zoom: 2, offset: CGPoint(x: 0.1, y: -0.2))
        var clip = Clip(media: try source("rendered.jpg"), adjustments: .init())
        clip.collage = (StoryPhotoCollage(rows: [1, 2]), [
            StoryDraftTile(file: try source("a.png"), trim: nil, framing: .init(), volume: 1),
            StoryDraftTile(file: try source("b.mov"), trim: 1...4, framing: framing, volume: 0.25),
            StoryDraftTile(file: try source("c"), trim: nil, framing: .init(), volume: 1),
        ])
        try store.save(clip)
        let draft = try XCTUnwrap(store.list().first), collage = try XCTUnwrap(store.collage(draft))
        XCTAssertEqual(draft.collage?.tiles.map(\.filename), ["tile-0.png", "tile-1.mov", "tile-2"])
        XCTAssertEqual(draft.collage?.tiles.map { $0.framing == nil && $0.volume == nil }, [true, false, true])
        XCTAssertEqual(collage.grid.rows, [1, 2])
        XCTAssertEqual(try collage.tiles.map { try text($0.file) }, ["a.png", "b.mov", "c"])
        XCTAssertEqual(collage.tiles.map(\.trim), [nil, 1...4, nil])
        XCTAssertEqual(collage.tiles.map(\.framing), [.init(), framing, .init()])
        XCTAssertEqual(collage.tiles.map(\.volume), [1, 0.25, 1])
        XCTAssertEqual(try text(store.media(draft)), "a.png")
    }

    func testDraftsOfEarlierVersionsOpen() throws {
        let id = "6B1D0C51-3E0B-4F57-9C55-0D2C9B2C7A11"
        try write("""
        {"id":"\(id)","filename":"tile-0.jpg","createdAt":788000000,"adjustments":{"caption":"Old"},
         "note":{"start":0,"duration":4,"trimStart":0,"trimEnd":4},
         "collage":{"rows":[2],"tiles":[{"filename":"tile-0.jpg"},{"filename":"tile-1.mov","trim":[1,3],"framing":{"zoom":2,"offset":[0.5,0]},"volume":0.5}]},
         "soundtrack":{"filename":"soundtrack.m4a","title":"Song","timing":{"start":0,"trim":[0,10],"volume":1}}}
        """, id: id, files: ["tile-0.jpg", "tile-1.mov", "video-note.mov", "soundtrack.m4a"])
        let draft = try XCTUnwrap(store.list().first)
        XCTAssertEqual(draft.createdAt, Date(timeIntervalSinceReferenceDate: 788000000))
        XCTAssertEqual(draft.adjustments.caption, "Old")
        XCTAssertEqual(store.note(draft)?.timing.trimEnd, 4)
        XCTAssertEqual(try store.collage(draft)?.tiles.last?.trim, 1...3)
        XCTAssertEqual(try store.collage(draft)?.tiles.last?.framing, .init(zoom: 2, offset: CGPoint(x: 0.5, y: 0)))
        XCTAssertEqual(try text(store.soundtrack(draft)?.file), "soundtrack.m4a")
    }

    func testAFailedSaveLeavesNothingBehind() throws {
        let photo = Clip(media: try source("photo.jpg"), adjustments: .init())
        var broken = photo
        broken.canvas = { throw Failure() }
        XCTAssertThrowsError(try store.save([photo, photo, broken])) { XCTAssertTrue($0 is Failure) }
        XCTAssertEqual(folders(), [])
        XCTAssertThrowsError(try store.save([photo, Clip(media: root.appendingPathComponent("gone.jpg"), adjustments: .init())]))
        XCTAssertEqual(folders(), [])
        try store.save([photo, photo])
        XCTAssertEqual(store.list().count, 2)
    }

    func testDamagedDraftsAreLeftOut() throws {
        func json(_ id: String, _ filename: String, _ rest: String = "") -> String {
            "{\"id\":\"\(id)\",\"filename\":\"\(filename)\",\"createdAt\":0,\"adjustments\":{}\(rest)}"
        }
        XCTAssertTrue(store.list().isEmpty)
        try write("{", id: UUID().uuidString, files: ["media.jpg"])
        try write(json(UUID().uuidString, "media.jpg"), id: UUID().uuidString, files: ["media.jpg"])
        let lost = UUID().uuidString, outside = UUID().uuidString, partial = UUID().uuidString
        try write(json(lost, "media.jpg"), id: lost, files: [])
        try write(json(outside, "../media.jpg"), id: outside, files: [])
        _ = try Data().write(to: store.directory.appendingPathComponent("media.jpg"))
        XCTAssertTrue(store.list().isEmpty)

        try write(json(partial, "media.jpg", ",\"collage\":{\"rows\":[2],\"tiles\":[{\"filename\":\"media.jpg\"}]},"
            + "\"note\":{\"start\":0,\"duration\":4,\"trimStart\":3,\"trimEnd\":3}"), id: partial, files: ["media.jpg", "video-note.mov"])
        let draft = try XCTUnwrap(store.list().first)
        XCTAssertThrowsError(try store.collage(draft))
        XCTAssertNil(store.note(draft))
    }
}

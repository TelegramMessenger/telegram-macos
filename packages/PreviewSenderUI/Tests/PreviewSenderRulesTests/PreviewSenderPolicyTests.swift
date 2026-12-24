import Foundation
import LoomCompiler
import LoomCore
import XCTest
@testable import PreviewSenderRules

final class PreviewSenderPolicyTests: XCTestCase {
    private static let documents = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/PreviewSenderUI/Loom").standardizedFileURL

    private static func source(_ name: String) throws -> String { try String(contentsOf: documents.appendingPathComponent(name), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n") }

    private func makePolicy() throws -> PreviewSenderPolicy {
        let rules = try Self.source("media.preview_presentation.rules.loom"), text = try Self.source("media.preview_presentation.loom")
        return PreviewSenderPolicy(try LoomCompiler.compile(text.replacingOccurrences(of: "import \"./media.preview_presentation.rules.loom\"\n", with: rules)))
    }

    private func state(_ mode: PreviewSenderSendingState.Mode, grouped: Bool = false, above: Bool = false, price: Int64? = nil) -> PreviewSenderSendingState {
        var state = PreviewSenderSendingState(mode: mode, isCollage: grouped)
        state.captionAbove = above
        state.setPrice(price)
        return state
    }

    func testFirstModeFollowsTheFilesAndSlowMode() throws {
        let policy = try makePolicy()
        func start(_ asMedia: Bool, _ onlyMedia: Bool, _ canCollage: Bool, wants: Bool = true, slow: Bool = false, count: Int = 3) -> PreviewSenderSendingState? {
            policy.initial(asMedia: asMedia, onlyMedia: onlyMedia, canCollage: canCollage, wantsCollage: wants, slowMode: slow, count: count)
        }
        XCTAssertEqual(start(true, true, true), state(.media, grouped: true))
        XCTAssertEqual(start(true, true, true, wants: false), state(.media))
        XCTAssertEqual(start(true, false, true), state(.file, grouped: true))
        XCTAssertEqual(start(false, true, true), state(.file, grouped: true))
        XCTAssertEqual(start(true, true, true, wants: false, slow: true), state(.media, grouped: true))
        XCTAssertEqual(start(true, false, false, slow: true), state(.archive))
        XCTAssertEqual(start(true, false, false, slow: true, count: 1), state(.file))
    }

    func testAnAlbumEndsWhenTheFilesNoLongerFit() throws {
        let policy = try makePolicy()
        XCTAssertTrue(policy.reconciled(state(.media, grouped: true), canCollage: true, onlyMedia: true).isCollage)
        XCTAssertFalse(policy.reconciled(state(.media, grouped: true), canCollage: true, onlyMedia: false).isCollage)
        XCTAssertTrue(policy.reconciled(state(.file, grouped: true), canCollage: true, onlyMedia: false).isCollage)
        XCTAssertFalse(policy.reconciled(state(.file, grouped: true), canCollage: false, onlyMedia: true).isCollage)
        XCTAssertFalse(policy.reconciled(state(.archive, grouped: true), canCollage: true, onlyMedia: true).isCollage)
        var asked = false
        func canCollage() -> Bool {
            asked = true
            return true
        }
        XCTAssertFalse(policy.reconciled(state(.media), canCollage: canCollage(), onlyMedia: true).isCollage)
        XCTAssertFalse(asked)
    }

    func testDeliverySplitsAlbumsAndPlacesTheCaption() throws {
        let policy = try makePolicy()
        func plan(_ state: PreviewSenderSendingState, _ count: Int, _ first: Int?) -> Value { policy.delivery(state, count: count, firstInteractive: first) }
        XCTAssertEqual(plan(state(.media, grouped: true, above: true), 23, 0), ["album": true, "stride": 10, "captionItem": 0, "leading": true])
        XCTAssertEqual(plan(state(.file, grouped: true, above: true), 4, nil), ["album": true, "stride": 10, "captionItem": 3, "leading": false])
        XCTAssertEqual(plan(state(.media, grouped: true, price: 50), 4, 0), ["album": true, "stride": 10, "captionItem": .null, "leading": false])
        XCTAssertEqual(plan(state(.media, grouped: true), 1, 0), ["album": false, "stride": 1, "captionItem": .null, "leading": false])
        XCTAssertEqual(plan(state(.media), 12, 0), ["album": false, "stride": 12, "captionItem": .null, "leading": false])
    }

    func testRowsFollowTheMode() throws {
        let policy = try makePolicy()
        func rows(_ state: PreviewSenderSendingState, _ count: Int, urls: Int? = nil, height: CGFloat? = 800, single: Bool = false) -> PreviewSenderPolicy.Rows? {
            policy.rows(state, media: count, urls: urls ?? count, windowHeight: height, composerHeight: 40, singlePreview: single)
        }
        let album = try XCTUnwrap(rows(state(.media, grouped: true), 23))
        XCTAssertEqual(album.kind, .album)
        XCTAssertEqual(album.parts, [0 ..< 10, 10 ..< 20, 20 ..< 23])
        XCTAssertNil(album.maxHeight)
        let photo = try XCTUnwrap(rows(state(.media), 1))
        XCTAssertEqual(photo, .init(kind: .single, parts: [0 ..< 1], previewWidth: 320, maxHeight: 570, showsRenderingPreview: true))
        XCTAssertEqual(rows(state(.file, grouped: true), 3)?.parts, [0 ..< 1, 1 ..< 2, 2 ..< 3])
        XCTAssertEqual(rows(state(.archive), 1, urls: 5), .init(kind: .archive, parts: [0 ..< 1], previewWidth: 320, maxHeight: 570, showsRenderingPreview: false))
        XCTAssertEqual(rows(state(.archive), 0, urls: 5)?.parts, [])
        XCTAssertEqual(rows(state(.media, grouped: true), 3, urls: 2)?.parts, [0 ..< 2])
        XCTAssertEqual(rows(state(.media, grouped: true), 1, single: true)?.kind, .single)
        XCTAssertEqual(rows(state(.media, grouped: true), 2, single: true)?.previewWidth, 308)
        XCTAssertNil(rows(state(.media), 1, height: nil)?.maxHeight)
    }

    func testHeightsStayInTheirBounds() throws {
        let policy = try makePolicy()
        XCTAssertEqual(policy.singleHeight(windowHeight: 800, composerHeight: 40), 570)
        XCTAssertNil(policy.singleHeight(windowHeight: 200, composerHeight: 40))
        XCTAssertNil(policy.singleHeight(windowHeight: nil, composerHeight: 40))
        XCTAssertEqual(policy.composerHeight(caption: 96, current: 40), 96)
        XCTAssertEqual(policy.composerHeight(caption: 500, current: 40), 180)
        XCTAssertEqual(policy.composerHeight(caption: 10, current: 60), 40)
        XCTAssertNil(policy.composerHeight(caption: 40.4, current: 40))
    }

    func testTheRecordHasTheFieldsOfTheDocument() throws {
        let text = try Self.source("media.preview_sender.loom")
        let body = try XCTUnwrap(text.components(separatedBy: "state session = [\n").last?.components(separatedBy: "\n] from messages.attachmentDraft()").first)
        let expected = Set(body.split(separator: "\n").compactMap { $0.split(separator: "\"").dropFirst().first.map(String.init) })
        XCTAssertGreaterThan(expected.count, 40)
        guard case let .record(fields) = PreviewSenderSnapshot(state(.media, grouped: true, price: 5)).value else { return XCTFail() }
        XCTAssertEqual(Set(fields.keys), expected.union(["acceptsMoreMedia"]))
    }
}

@testable import ClientApp
import Foundation
import ImageDecodeIsolated
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientPhotoTests: SampleProfileTests {
    private final class Panels: PlatformFilePanels, PlatformPanel {
        var requests: [PlatformOpenPanelRequest] = [], cancels = 0
        var answer: ((PlatformPanelResult<[URL]>) -> Void)?

        func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
            requests.append(request)
            answer = completion
            return self
        }

        func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel { self }
        func cancel() { cancels += 1 }
    }

    private final class Profiles: ClientProfiles {
        var photos: [(photo: EncodedPhoto, answer: Subscriber<Float, ClientFailure>)] = [], stopped = 0

        func check(_ name: String, _ domain: AddressNameDomain) -> Signal<AddressNameValidationStatus, NoError> { .never() }
        func setName(_ name: String?, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { .never() }
        func setActive(_ name: String, _ active: Bool, _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { .never() }
        func reorder(_ names: [TelegramPeerUsername], _ domain: AddressNameDomain) -> Signal<Never, ClientFailure> { .never() }
        func setProfile(first: String?, last: String?, about: String?) -> Signal<Never, ClientFailure> { .never() }
        func removeBirthday() -> Signal<Never, ClientFailure> { .never() }
        func setInfo(_ id: PeerId, title: String?, about: String?) -> Signal<Never, ClientFailure> { .never() }
        func setAccess(_ id: PeerId, _ access: ClientAccess) -> Signal<Never, ClientFailure> { .never() }
        func revokeLink(_ id: PeerId) -> Signal<Never, ClientFailure> { .never() }
        func published() -> Signal<[Peer], NoError> { .never() }

        func setPhoto(_ photo: EncodedPhoto) -> Signal<Float, ClientFailure> {
            Signal { subscriber in
                self.photos.append((photo, subscriber))
                return ActionDisposable { self.stopped += 1 }
            }
        }
    }

    private struct Stage {
        let run: SampleProfile
        let page: Screen
        let panels: Panels
        let profiles: Profiles

        var editor: Screen? { run.window.embedded?("screen:editor") }
        var crop: Screen? { editor?.embedded?("editImage.canvas") }
        var progress: Double? { page.value("data").fields?["uploadProgress"]?.asDouble }
    }

    private static let red: [UInt8] = [255, 0, 0, 255], green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [0, 0, 255, 255], white: [UInt8] = [255, 255, 255, 255]
    private let own = SamplePeers.id(1), folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-photo-" + UUID().uuidString)
    private let slow = DispatchSemaphore(value: 0)
    private var isSlow = false

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func quarters(_ width: Int, _ height: Int, _ inks: [[UInt8]]) -> DecodedImage? {
        var pixels: [UInt8] = []
        for y in 0 ..< height {
            for x in 0 ..< width { pixels += inks[(y * 2 / height) * 2 + x * 2 / width] }
        }
        return DecodedImage(width: width, height: height, pixels: pixels)
    }

    private static func jpeg(_ png: Data) -> Data { Data([0xFF, 0xD8, 0xFF]) + png + [0xFF, 0xD9] }

    private func stage(_ picture: DecodedImage?, isSample: Bool = false) throws -> Stage {
        let run = try sample(), profile = try run.open(own), backend = try XCTUnwrap(run.backend), panels = Panels(), profiles = Profiles()
        let service = HeadlessIsolatedHelpers.service(.imageDecode) { [weak self] request, _ in
            if request.operation == .imageDecode { return picture.map { .success(ImageDecodeReply.encode($0)) } ?? .failure(.malformedInput) }
            if self?.isSlow == true { self?.slow.wait() }
            return PhotoRequest(request.payload).flatMap { EncodedPhoto(width: 1, height: 1, jpeg: Self.jpeg($0.input))?.encode() }.map { .success($0) } ?? .failure(.malformedInput)
        }
        let used: ClientProfiles = isSample ? ClientSampleProfiles(run.account, backend.engine) : profiles, photo = ClientPhoto(used, images: ImageDecodeIsolatedClient(service: { service }), panels: panels)
        backend.editing = ClientEditing(run.account, engine: backend.engine, labels: run.labels, avatars: run.avatars, profiles: used, birthdayRule: .single(nil), photo: photo)
        XCTAssertTrue(run.wait { profile.value("bar") != .null })
        try run.act("Navigation.Edit")
        XCTAssertTrue(run.wait { run.page !== profile && run.page?.value("data").fields?["avatar"] != nil })
        return Stage(run: run, page: try XCTUnwrap(run.page), panels: panels, profiles: profiles)
    }

    private func ask(_ stage: Stage) throws {
        let asked = stage.panels.requests.count
        stage.page.send("photo")
        XCTAssertTrue(stage.run.wait { stage.run.window.value("menu").asList?.count == 2 })
        _ = stage.run.window.emitted?("menuPick", [0])
        XCTAssertTrue(stage.run.wait(5) { stage.panels.requests.count == asked + 1 })
    }

    private func choose(_ stage: Stage, _ name: String = "picture.png") throws {
        let file = folder.appendingPathComponent(name)
        try Data([1]).write(to: file)
        try ask(stage)
        stage.panels.answer?(.chosen([file]))
    }

    private func edit(_ stage: Stage) throws -> (editor: Screen, crop: Screen) {
        try choose(stage)
        XCTAssertTrue(stage.run.wait { stage.crop?.value("initialized") == true })
        return (try XCTUnwrap(stage.editor), try XCTUnwrap(stage.crop))
    }

    private func upload(_ stage: Stage) throws {
        let sent = stage.profiles.photos.count
        try edit(stage).editor.send("done")
        XCTAssertTrue(stage.run.wait { stage.profiles.photos.count == sent + 1 && stage.progress == 0 && stage.run.window.value("editor") == .null })
        XCTAssertNil(stage.editor)
    }

    func testEveryTurnKeepsThePixelsOfThePartThatIsShown() throws {
        let picture = try XCTUnwrap(DecodedImage(width: 3, height: 2, pixels: (0 ..< 6).flatMap { [UInt8($0), 0, 0, 255] }))
        func shown(_ orientation: Value, _ isMirrored: Bool, _ crop: [Int]? = nil) -> [UInt8]? {
            var edit: [String: Value] = ["orientation": orientation, "isHorizontalFlipped": .bool(isMirrored)]
            if let crop { edit["crop"] = ["x": .double(Double(crop[0])), "y": .double(Double(crop[1])), "w": .double(Double(crop[2])), "h": .double(Double(crop[3]))] }
            let turned = picture.turned(edit, cropped: crop != nil)
            return turned.map { made in stride(from: 0, to: made.pixels.count, by: 4).map { made.pixels[$0] } + [UInt8(made.width)] }
        }
        XCTAssertEqual(shown(.null, false), [0, 1, 2, 3, 4, 5, 3])
        XCTAssertEqual(shown(.null, true), [2, 1, 0, 5, 4, 3, 3])
        XCTAssertEqual(shown("right", false), [2, 5, 1, 4, 0, 3, 2])
        XCTAssertEqual(shown("right", true), [5, 2, 4, 1, 3, 0, 2])
        XCTAssertEqual(shown("down", false), [5, 4, 3, 2, 1, 0, 3])
        XCTAssertEqual(shown("down", true), [3, 4, 5, 0, 1, 2, 3])
        XCTAssertEqual(shown("left", false), [3, 0, 4, 1, 5, 2, 2])
        XCTAssertEqual(shown("left", true), [0, 3, 1, 4, 2, 5, 2])
        XCTAssertEqual(shown(.null, false, [1, 0, 2, 2]), [1, 2, 4, 5, 2])
        XCTAssertEqual(shown("right", false, [0, 1, 2, 2]), [1, 4, 0, 3, 2])
        XCTAssertEqual(shown("left", true, [1, 2, 1, 1]), [5, 1])
        for wrong in [[2, 0, 2, 2], [0, 1, 1, 2], [-1, 0, 2, 2], [0, 0, 0, 1]] { XCTAssertNil(shown(.null, false, wrong)) }
        XCTAssertNil(picture.turned(["crop": ["x": 0.5, "y": 0, "w": 1, "h": 1]], cropped: true))
        XCTAssertNil(picture.turned([:], cropped: true))
    }

    func testTheChosenPartIsSentAndItsProgressIsShown() throws {
        let stage = try stage(quarters(400, 400, [Self.red, Self.green, Self.blue, Self.white])), run = stage.run, (editor, crop) = try edit(stage)
        XCTAssertEqual(stage.panels.requests.map(\.allowsMultipleSelection), [false])
        XCTAssertEqual([crop.value("rx"), crop.value("ry"), crop.value("rw"), crop.value("rh")].map(\.asDouble), [0, 0, 400, 400])
        editor.send("rotate")
        editor.send("flip")
        XCTAssertEqual(editor.value("data").fields?["orientation"], "right")
        XCTAssertEqual(editor.value("data").fields?["isHorizontalFlipped"], true)
        crop.send("setRect", [0, 0, 200, 200, "square", false])
        editor.send("done")
        XCTAssertEqual(editor.value("data").fields?["isExporting"], true)
        XCTAssertTrue(run.wait { stage.profiles.photos.count == 1 && stage.progress == 0 })
        XCTAssertNil(stage.editor)
        XCTAssertEqual(stage.profiles.photos[0].photo.jpeg, Self.jpeg(try XCTUnwrap(quarters(200, 200, [Self.white, Self.white, Self.white, Self.white])).png()))
        XCTAssertEqual(stage.page.value("data").fields?["uploadImage"], .null)
        stage.profiles.photos[0].answer.putNext(0.5)
        XCTAssertTrue(run.wait { stage.progress == 0.5 })
        stage.profiles.photos[0].answer.putCompletion()
        XCTAssertTrue(run.wait { stage.progress == nil })
    }

    func testTheSampleAccountGetsTheNewPhoto() throws {
        let stage = try stage(quarters(400, 400, [Self.red, Self.green, Self.blue, Self.white]), isSample: true), run = stage.run
        XCTAssertNil(run.peer(own)?.largeProfileImage)
        try edit(stage).editor.send("done")
        XCTAssertTrue(run.wait { stage.progress.map { $0 > 0 && $0 < 1 } == true })
        XCTAssertTrue(run.wait { stage.progress == nil })
        let peer = try XCTUnwrap(run.peer(own)), image = try XCTUnwrap(peer.largeProfileImage), box = run.account.postbox.mediaBox
        let path = try XCTUnwrap(box.completedResourcePath(image.resource))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)).prefix(3), Data([0xFF, 0xD8, 0xFF]))
        XCTAssertNotNil(PeerReference(peer))
    }

    func testAStoppedUploadLeavesNoFile() throws {
        let run = try SampleProfile(self), engine = TelegramEngine(account: run.account), photo = try XCTUnwrap(EncodedPhoto(width: 1, height: 1, jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9])))
        let media = URL(fileURLWithPath: run.account.postbox.mediaBox.basePath)
        func files() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: media.path))?.filter { $0.hasPrefix("telegram-local-file") } ?? []) }
        let before = files(), upload = ClientEngineProfiles(engine).setPhoto(photo).start()
        XCTAssertEqual(files().subtracting(before).count, 1)
        upload.dispose()
        XCTAssertTrue(run.wait { files() == before })
    }

    func testClosingTheEditorSendsNothing() throws {
        let stage = try stage(quarters(400, 200, [Self.red, Self.green, Self.blue, Self.white])), run = stage.run
        for close in [{ try run.tap("cancel") }, { _ = run.window.send("escape") }, { _ = run.window.emitted?("editorClosed", []) }] as [() throws -> Void] {
            _ = try edit(stage)
            XCTAssertEqual(run.window.value("editor"), true)
            try close()
            XCTAssertTrue(run.wait { stage.editor == nil && run.window.value("editor") == .null })
        }
        XCTAssertTrue(run.page === stage.page)
        XCTAssertTrue(stage.profiles.photos.isEmpty)
        XCTAssertNil(stage.progress)
    }

    func testAFileThatIsNoPictureIsRefused() throws {
        let stage = try stage(nil), run = stage.run
        try choose(stage, "notes.txt")
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("AIAssistant.ChatContents.CouldNotReadFile", "notes.txt"))
        try ask(stage)
        stage.panels.answer?(.chosen([folder.appendingPathComponent("missing.png")]))
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("AIAssistant.ChatContents.CouldNotReadFile", "missing.png"))
        try ask(stage)
        stage.panels.answer?(.failed)
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("UserInfo.Entries.Unavailable"))
        try ask(stage)
        stage.panels.answer?(.cancelled)
        XCTAssertFalse(run.wait(0.3) { stage.editor != nil || run.window.value("dialog") != .null })
    }

    func testAChangeDuringTheExportKeepsTheEditorOpen() throws {
        let stage = try stage(quarters(400, 400, [Self.red, Self.green, Self.blue, Self.white])), run = stage.run, (editor, _) = try edit(stage)
        isSlow = true
        editor.send("done")
        XCTAssertTrue(run.wait { editor.value("data").fields?["isExporting"] == true })
        editor.send("rotate")
        slow.signal()
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("EditImage.ModalController.SaveFailed"))
        XCTAssertTrue(stage.editor === editor)
        editor.send("done")
        XCTAssertFalse(run.wait(0.2) { stage.editor !== editor })
        editor.send("cancel")
        slow.signal()
        XCTAssertFalse(run.wait(0.3) { !stage.profiles.photos.isEmpty })
        XCTAssertNil(stage.editor)
    }

    func testAnErrorOnlyRemovesTheProgress() throws {
        let stage = try stage(quarters(400, 400, [Self.red, Self.green, Self.blue, Self.white]))
        try upload(stage)
        stage.profiles.photos[0].answer.putError(.text("UnknownError"))
        XCTAssertTrue(stage.run.wait { stage.progress == nil })
        try upload(stage)
        XCTAssertEqual(stage.profiles.photos.count, 2)
    }

    func testACancelledPhotoNeverTouchesTheNextOne() throws {
        let stage = try stage(quarters(400, 400, [Self.red, Self.green, Self.blue, Self.white])), run = stage.run
        try upload(stage)
        stage.page.send("photo")
        XCTAssertTrue(run.wait { stage.progress == nil })
        XCTAssertEqual(stage.profiles.stopped, 1)
        XCTAssertEqual(run.window.value("menu"), .null)
        try upload(stage)
        stage.profiles.photos[1].answer.putNext(0.25)
        XCTAssertTrue(run.wait { stage.progress == 0.25 })
        stage.profiles.photos[0].answer.putNext(0.75)
        stage.profiles.photos[0].answer.putCompletion()
        XCTAssertFalse(run.wait(0.3) { stage.progress != 0.25 })
        XCTAssertEqual(stage.profiles.stopped, 1)
    }

    func testAClosedPageOpensNoEditorAndStopsTheUpload() throws {
        let stage = try stage(quarters(400, 400, [Self.red, Self.green, Self.blue, Self.white])), run = stage.run
        try upload(stage)
        run.pages?.back()
        XCTAssertEqual(stage.profiles.stopped, 1)
        let next = try self.stage(quarters(400, 400, [Self.red, Self.green, Self.blue, Self.white]))
        try choose(next)
        run.pages?.back()
        XCTAssertGreaterThan(next.panels.cancels, 0)
        XCTAssertFalse(run.wait(0.4) { next.editor != nil })
    }
}

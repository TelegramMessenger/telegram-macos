import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsToastPictureTests: XCTestCase {
    private let toasts = FakeToasts()
    private var folder = FileManager.default.temporaryDirectory.appendingPathComponent("фото & \(UUID().uuidString)", isDirectory: true)
    private lazy var center = makeCenter()

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testThePictureKeepsItsPixels() throws {
        let pixels: [UInt8] = [255, 0, 0, 255, 0, 64, 32, 128, 0, 0, 0, 0, 10, 20, 30, 255]
        XCTAssertTrue(post("m1", picture(width: 2, height: 2, pixels: pixels)))
        let logo = try XCTUnwrap(logo("m1"))
        XCTAssertEqual(logo["placement"], "appLogoOverride")
        XCTAssertEqual(logo["hint-crop"], "circle")
        let file = try Data(contentsOf: try XCTUnwrap(logo["src"].flatMap(URL.init(string:))))
        XCTAssertEqual(file, PlatformPNG.encode(width: 2, height: 2, premultipliedRGBA: pixels))
    }

    func testALargePictureIsScaledDown() throws {
        let image = picture(width: 300, height: 200, pixels: Array(repeating: [UInt8(40), 80, 120, 255], count: 60_000).flatMap { $0 })
        XCTAssertTrue(post("m1", image))
        let scaled: [UInt8] = Array(repeating: [40, 80, 120, 255], count: 96 * 64).flatMap { $0 }
        let file = try Data(contentsOf: try XCTUnwrap(files().first))
        XCTAssertEqual(file, PlatformPNG.encode(width: 96, height: 64, premultipliedRGBA: scaled))
    }

    func testAFileLivesAsLongAsItsToast() throws {
        XCTAssertEqual(files(), [])
        post("m1", dot)
        let first = files()
        XCTAssertEqual(first.count, 1)
        post("m1", dot)
        XCTAssertEqual(files().count, 1)
        XCTAssertNotEqual(files(), first)
        XCTAssertEqual(logo("m1")?["src"].flatMap(URL.init(string:))?.lastPathComponent, files().first?.lastPathComponent)
        post("m1", nil)
        XCTAssertEqual(files(), [])
        XCTAssertNil(logo("m1"))
        let quit: (String) -> Void = { _ in NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil) }
        for end in [{ self.toasts.activate($0) }, { self.center.removeDelivered(identifiers: [$0]) }, { self.toasts.dismiss($0) }, quit] as [(String) -> Void] {
            post("m2", dot)
            XCTAssertEqual(files().count, 1)
            end("m2")
            center.delivered { _ in }
            XCTAssertEqual(files(), [])
        }
    }

    func testARefusedToastLeavesNoFileAndKeepsTheEarlierOne() {
        toasts.refuses = true
        XCTAssertFalse(post("m1", dot))
        XCTAssertEqual(files(), [])
        toasts.refuses = false
        post("m1", dot)
        let shown = files()
        toasts.refuses = true
        XCTAssertFalse(post("m1", dot))
        XCTAssertEqual(files(), shown)
    }

    func testFilesOfAnEarlierRunAreDeleted() {
        post("m1", dot)
        XCTAssertEqual(files().count, 1)
        center = makeCenter()
        XCTAssertEqual(files().count, 1)
        center.setCategories([])
        XCTAssertEqual(files(), [])
        XCTAssertTrue(post("m2", nil))
    }

    func testAPictureThatCannotBeUsedDoesNotStopTheToast() throws {
        XCTAssertTrue(post("m1", PlatformImage(width: 1, height: 1, storage: Unreadable())))
        XCTAssertNil(logo("m1"))
        try Data().write(to: folder)
        center = WindowsNotificationCenter(bus: toasts, pictures: folder.appendingPathComponent("inside a file"), isolate: { $0() }, deliver: { $0() })
        XCTAssertTrue(post("m2", dot))
        XCTAssertNil(logo("m2"))
        center = WindowsNotificationCenter(bus: toasts, pictures: folder.deletingLastPathComponent().appendingPathComponent(String(repeating: "ж", count: 80)),
                                           isolate: { $0() }, deliver: { $0() })
        XCTAssertTrue(post("m3", dot))
        XCTAssertNil(logo("m3"))
    }

    private var dot: PlatformImage { picture(width: 1, height: 1, pixels: [1, 2, 3, 255]) }

    private func picture(width: Int, height: Int, pixels: [UInt8]) -> PlatformImage {
        PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))) ?? .empty
    }

    private func makeCenter() -> WindowsNotificationCenter {
        WindowsNotificationCenter(bus: toasts, pictures: folder, isolate: { $0() }, deliver: { $0() })
    }

    @discardableResult private func post(_ identifier: String, _ image: PlatformImage?) -> Bool {
        var posted = false
        center.post(PlatformNotificationRequest(identifier: identifier, title: identifier, body: "", image: image)) { posted = $0 == nil }
        return posted
    }

    private func logo(_ title: String) -> [String: String]? {
        toasts.shown.compactMap { ToastDocument($0.xml) }.last { $0.texts.first == title }?.attributes("image").first
    }

    private func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
    }
}

private final class Unreadable: PlatformImageStorage {
    func pixels() -> PlatformPixels? { nil }
}

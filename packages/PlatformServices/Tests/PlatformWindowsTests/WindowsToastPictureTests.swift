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
        let image = picture(width: 2, height: 2, pixels: [255, 0, 0, 255, 0, 64, 32, 128, 0, 0, 0, 0, 10, 20, 30, 255])
        XCTAssertTrue(post("m1", image))
        let logo = try XCTUnwrap(logo("m1"))
        XCTAssertEqual(logo["placement"], "appLogoOverride")
        XCTAssertEqual(logo["hint-crop"], "circle")
        let png = try XCTUnwrap(PNG(Data(contentsOf: try XCTUnwrap(logo["src"].flatMap(URL.init(string:))))))
        XCTAssertEqual([png.width, png.height], [2, 2])
        XCTAssertEqual(png.pixels, [255, 0, 0, 255, 0, 128, 64, 128, 0, 0, 0, 0, 10, 20, 30, 255])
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
        for end in [{ self.toasts.activate($0) }, { self.center.removeDelivered(identifiers: [$0]) }, { self.toasts.dismiss($0) }] as [(String) -> Void] {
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
        XCTAssertTrue(post("m2", nil))
        XCTAssertEqual(files(), [])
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

private struct PNG {
    let width: Int
    let height: Int
    private(set) var pixels: [UInt8] = []

    init?(_ file: Data) {
        var rest = [UInt8](file)
        guard rest.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return nil }
        rest.removeFirst(8)
        var chunks: [String: [UInt8]] = [:]
        while !rest.isEmpty {
            let length = Self.number(rest[0 ..< 4]), body = Array(rest[4 ..< 8 + length])
            guard Self.number(rest[8 + length ..< 12 + length]) == Self.checksum(body) else { return nil }
            chunks[String(decoding: body[0 ..< 4], as: UTF8.self)] = Array(body[4...])
            rest.removeFirst(12 + length)
        }
        guard let header = chunks["IHDR"], Array(header[8...]) == [8, 6, 0, 0, 0], chunks["IEND"] == [],
              let rows = chunks["IDAT"].flatMap(Self.inflated) else { return nil }
        width = Self.number(header[0 ..< 4])
        height = Self.number(header[4 ..< 8])
        guard rows.count == (width * 4 + 1) * height else { return nil }
        for start in stride(from: 0, to: rows.count, by: width * 4 + 1) {
            guard rows[start] == 0 else { return nil }
            pixels += rows[start + 1 ... start + width * 4]
        }
    }

    private static func number(_ bytes: ArraySlice<UInt8>) -> Int { bytes.reduce(0) { $0 << 8 | Int($1) } }

    private static func checksum(_ bytes: [UInt8]) -> Int {
        var value = UInt32.max
        for byte in bytes {
            value ^= UInt32(byte)
            for _ in 0 ..< 8 { value = value >> 1 ^ (value & 1 == 1 ? 0xEDB8_8320 : 0) }
        }
        return Int(~value)
    }

    private static func inflated(_ stream: [UInt8]) -> [UInt8]? {
        guard number(stream[0 ..< 2]) % 31 == 0, stream[0] & 15 == 8 else { return nil }
        var result: [UInt8] = [], at = 2, isLast = false
        while !isLast {
            isLast = stream[at] == 1
            let length = Int(stream[at + 1]) | Int(stream[at + 2]) << 8, inverse = Int(stream[at + 3]) | Int(stream[at + 4]) << 8
            guard stream[at] <= 1, length ^ inverse == 0xFFFF else { return nil }
            result += stream[at + 5 ..< at + 5 + length]
            at += 5 + length
        }
        var low = 1, high = 0
        for byte in result {
            low = (low + Int(byte)) % 65_521
            high = (high + low) % 65_521
        }
        return number(stream[at...]) == high << 16 | low ? result : nil
    }
}

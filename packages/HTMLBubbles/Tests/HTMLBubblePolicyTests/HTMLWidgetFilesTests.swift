import Foundation
import HTMLBubblePolicy
import XCTest

final class HTMLWidgetFilesTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        for name in ["first", "second"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func base(_ name: String = "first") -> String {
        folder.appendingPathComponent(name).path
    }

    private func key(_ peerId: Int64, _ namespace: Int32 = 0, _ id: Int32 = 1, isProfile: Bool = false, base name: String = "first") -> HTMLWidgetKey {
        HTMLWidgetKey(basePath: base(name), accountPeerId: 100, message: HTMLWidgetMessage(peerId: peerId, namespace: namespace, id: id), isProfile: isProfile)
    }

    private func names(_ base: String = "first") -> Set<String>? {
        (try? FileManager.default.contentsOfDirectory(atPath: self.base(base) + "/widget-storage")).map(Set.init)
    }

    func testAMessageIsFoundAgainByTheNameOfItsFile() {
        let messages = [HTMLWidgetMessage(peerId: 5, namespace: 0, id: 7), HTMLWidgetMessage(peerId: -5, namespace: 3, id: -7), HTMLWidgetMessage(peerId: .min, namespace: .max, id: .max)]
        for message in messages {
            HTMLWidgetFiles.write(["a": "b"], key: key(message.peerId, message.namespace, message.id))
        }
        HTMLWidgetFiles.write(["a": "b"], key: key(777, .max, 0, isProfile: true))
        XCTAssertEqual(names(), ["5_0_7.json", "-5_3_-7.json", "-9223372036854775808_2147483647_2147483647.json", "777_profile.json"])
        XCTAssertEqual(Set(HTMLWidgetFiles.messages(basePath: base())), Set(messages))
        XCTAssertEqual(HTMLWidgetFiles.messages(basePath: base("second")), [])
    }

    func testOtherNamesAreNotMessages() {
        for name in ["", ".json", "5_0_7", "5_0_7.txt", "5_0_7.JSON", "5_0.json", "5_0_7_1.json", "777_profile.json", "a_0_7.json", "5_a_7.json", "5_0_a.json", "5_0_7 .json",
                     "9223372036854775808_0_7.json", "5_2147483648_7.json", "5_0_2147483648.json"] {
            XCTAssertNil(HTMLWidgetMessage(fileName: name), name)
        }
        XCTAssertEqual(HTMLWidgetMessage(fileName: "5_0_7.json"), HTMLWidgetMessage(peerId: 5, namespace: 0, id: 7))
    }

    private func fill() {
        for base in ["first", "second"] {
            for key in [key(1, base: base), key(1, 0, 2, base: base), key(1, .max, 0, isProfile: true, base: base), key(12, base: base), key(-1, base: base)] {
                HTMLWidgetFiles.write(["a": "b"], key: key)
            }
        }
    }

    func testClearingAChatRemovesItsMessagesAndItsProfileOnly() {
        fill()
        HTMLWidgetFiles.remove(.peer(1), basePath: base())
        XCTAssertEqual(names(), ["12_0_1.json", "-1_0_1.json"])
        XCTAssertEqual(names("second")?.count, 5)
    }

    func testDeletedMessagesLoseTheirOwnFilesOnly() {
        fill()
        let message = HTMLWidgetMessage(peerId: 1, namespace: 0, id: 1)
        HTMLWidgetFiles.remove(.messages([message, HTMLWidgetMessage(peerId: 1, namespace: .max, id: 0), HTMLWidgetMessage(peerId: 3, namespace: 0, id: 1)]), basePath: base())
        XCTAssertEqual(names(), ["1_0_2.json", "1_profile.json", "12_0_1.json", "-1_0_1.json"])
        HTMLWidgetFiles.remove(.messages([]), basePath: base())
        XCTAssertEqual(names()?.count, 4)
        XCTAssertEqual(names("second")?.count, 5)
    }

    func testClearingAnAccountRemovesItsFolder() {
        fill()
        HTMLWidgetFiles.remove(.all, basePath: base())
        XCTAssertNil(names())
        XCTAssertTrue(FileManager.default.fileExists(atPath: base()))
        XCTAssertEqual(names("second")?.count, 5)
    }

    func testValuesAreWrittenReplacedAndRemoved() throws {
        let key = key(5)
        XCTAssertNil(HTMLWidgetFiles.data(atPath: key.path))
        for values in [["a": "b", "ж": "\"\n"], ["a": "c"]] {
            HTMLWidgetFiles.write(values, key: key)
            XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(HTMLWidgetFiles.data(atPath: key.path))) as? [String: String], values)
        }
        HTMLWidgetFiles.write([:], key: key)
        XCTAssertEqual(names(), [])
    }

    func testAnAccountThatIsGoneIsNotCreatedAgain() {
        HTMLWidgetFiles.write(["a": "b"], key: key(5, base: "third"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base("third")))
    }

    func testAFileOverTheLimitIsNotRead() throws {
        let path = base() + "/file"
        XCTAssertEqual(HTMLWidgetFiles.maximumSize, 262_144)
        for (size, isRead) in [(0, true), (262_144, true), (262_145, false)] {
            try Data(count: size).write(to: URL(fileURLWithPath: path))
            XCTAssertEqual(HTMLWidgetFiles.data(atPath: path)?.count, isRead ? size : nil)
        }
    }
}

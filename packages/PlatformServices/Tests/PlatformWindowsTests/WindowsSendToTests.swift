import Foundation
@testable import PlatformWindows
import XCTest

final class WindowsSendToTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("send-to-" + UUID().uuidString)
    private var sendTo: String { root.appendingPathComponent("SendTo").path }
    private var marker: String { root.appendingPathComponent("data/send-to-written").path }
    private var shortcut: String { sendTo + "/Telegram.lnk" }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(atPath: sendTo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root.appendingPathComponent("data").path, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func install(_ program: String = #"C:\Program Files\Telegram\Telegram.exe"#, folder: String? = nil) -> Bool {
        WindowsSendTo(folder: folder ?? sendTo, program: program, marker: marker).installOnce()
    }

    private func u16(_ data: Data, _ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 }
    private func u32(_ data: Data, _ at: Int) -> Int { u16(data, at) | u16(data, at + 2) << 16 }

    private func strings(_ link: Data) -> [String] {
        var at = 0x4C + u32(link, 0x4C), found: [String] = []
        for _ in 0 ..< 4 {
            let count = u16(link, at)
            found.append(String(decoding: stride(from: at + 2, to: at + 2 + count * 2, by: 2).map { UInt16(u16(link, $0)) }, as: UTF16.self))
            at += 2 + count * 2
        }
        XCTAssertEqual(u32(link, at), 0)
        XCTAssertEqual(link.count, at + 4)
        return found
    }

    func testTheShortcutIsAShellLinkWithTheProgramAndTheOption() throws {
        XCTAssertTrue(install(#"C:\Users\Анна\Telegram\Telegram.exe"#))
        let link = try Data(contentsOf: URL(fileURLWithPath: shortcut))
        XCTAssertEqual(u32(link, 0), 0x4C)
        XCTAssertEqual(Array(link[4 ..< 20]), [0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46])
        XCTAssertEqual(u32(link, 20) & 0xFF, 0b1111_0110, "link info, name, folder, arguments, icon, unicode")
        let info = 0x4C, size = u32(link, info), header = u32(link, info + 4)
        XCTAssertEqual(header, 0x24)
        XCTAssertEqual(u32(link, info + 8), 1)
        let wide = info + u32(link, info + 28), path = String(decoding: stride(from: wide, to: info + size, by: 2).map { UInt16(u16(link, $0)) }.prefix { $0 != 0 }, as: UTF16.self)
        XCTAssertEqual(path, #"C:\Users\Анна\Telegram\Telegram.exe"#)
        let ansi = info + u32(link, info + 16), end = link[ansi...].firstIndex(of: 0) ?? 0
        XCTAssertEqual(String(decoding: link[ansi ..< end], as: UTF8.self), #"C:\Users\????\Telegram\Telegram.exe"#)
        XCTAssertEqual(strings(link), ["Send the files to Telegram", #"C:\Users\Анна\Telegram"#, "--share", #"C:\Users\Анна\Telegram\Telegram.exe"#])
    }

    func testItIsWrittenOnceAndStaysGoneWhenAPersonRemovesIt() throws {
        XCTAssertTrue(install())
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker))
        try FileManager.default.removeItem(atPath: shortcut)
        XCTAssertFalse(install())
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortcut))
    }

    func testAShortcutOfSomebodyElseIsLeftAlone() throws {
        try Data("theirs".utf8).write(to: URL(fileURLWithPath: shortcut))
        XCTAssertFalse(install())
        XCTAssertEqual(try String(contentsOfFile: shortcut, encoding: .utf8), "theirs")
        try FileManager.default.removeItem(atPath: shortcut)
        XCTAssertFalse(install(), "the choice is made once")
    }

    func testWithoutAFolderOrAPathNothingIsWrittenAndItIsTriedAgainNextTime() throws {
        XCTAssertFalse(install(folder: root.appendingPathComponent("missing").path))
        XCTAssertFalse(install("Telegram.exe"))
        XCTAssertFalse(WindowsSendTo(folder: nil, program: #"C:\Telegram.exe"#, marker: marker).installOnce())
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
        XCTAssertFalse(FileManager.default.fileExists(atPath: shortcut))
        XCTAssertTrue(install())
    }

    func testTheFolderComesFromTheRoamingFolderOfThePerson() {
        XCTAssertEqual(WindowsSendTo.folder(environment: ["AppData": #"C:\Users\a\AppData\Roaming"#]), #"C:\Users\a\AppData\Roaming\Microsoft\Windows\SendTo"#)
        XCTAssertNil(WindowsSendTo.folder(environment: ["APPDATA": ""]))
        XCTAssertNil(WindowsSendTo.folder(environment: [:]))
    }
}

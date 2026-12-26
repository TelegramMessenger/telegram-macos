import PlatformServices
import XCTest

final class PlatformShareMessageTests: XCTestCase {
    private func files(_ paths: [String], windows: Bool = false) throws -> [UInt8] {
        try PlatformShareMessage.encode(paths, windows: windows).get()
    }

    func testFilesComeBackAsTheyWere() throws {
        for paths in [["/home/a/b.txt"], ["/tmp/ü 👋.png", "/tmp/with\nbreak", "/tmp/tg://x", "/tmp/ a /", "//tmp/double"]] {
            XCTAssertEqual(PlatformShareMessage.decode(try files(paths), windows: false), paths)
        }
        let windows = [#"C:\Users\me\Мои файлы\a.png"#, "D:/b.txt"]
        XCTAssertEqual(PlatformShareMessage.decode(try files(windows, windows: true), windows: true), windows)
    }

    func testAListOfLinksIsNeverAListOfFiles() throws {
        let links = try XCTUnwrap(PlatformLinkMessage.encode(["tg://resolve?domain=a", "/etc/passwd"]))
        XCTAssertNil(PlatformShareMessage.decode(links))
        XCTAssertNil(PlatformLinkMessage.decode(try files(["/etc/passwd"])))
        XCTAssertNil(PlatformLinkMessage.decode(try files(["/tmp/a", "/tmp/b"])))
        for bytes in [Array("\0tg://a".utf8), Array("\0\(PlatformShareMessage.head)\0/tmp/a".utf8), Array("tg://a".utf8)] {
            XCTAssertNil(PlatformShareMessage.decode(bytes))
        }
    }

    func testOnlyAbsolutePathsOfAFileSystemAreFiles() throws {
        for path in ["tg://resolve?domain=a", "TG:resolve", "a.txt", "./a.txt", "", "https://t.me/a", "file:///etc/passwd", "~/a"] {
            XCTAssertEqual(PlatformShareMessage.encode([path]), .failure(.notAPath(path)))
        }
        XCTAssertEqual(PlatformShareMessage.encode(["/tmp/a", "tg:x"], windows: false), .failure(.notAPath("tg:x")))
        XCTAssertEqual(PlatformShareMessage.encode([]), .failure(.noFiles))
        for path in [#"\\server\share\a.txt"#, #"\\?\C:\a.txt"#, #"\\.\pipe\x"#, "//server/share/a", "C:a.txt", #"\a.txt"#, "a.txt", "C:\\a\u{7}b"] {
            XCTAssertNil(PlatformShareMessage.decode(Array(([PlatformShareMessage.head, path].joined(separator: "\0")).utf8), windows: true), path)
        }
    }

    func testDamagedMessagesAreRefused() throws {
        let head = Array(PlatformShareMessage.head.utf8)
        let tails: [[UInt8]] = [[], [0], [0, 0x2F, 0], [0, 0xC3], [0, 0x2F, 0xFF], [0] + Array(repeating: 0x2F, count: PlatformShareMessage.byteLimit)]
        let others: [[UInt8]] = [[], Array("telegram-files-2\0/a".utf8), Array(repeating: 0x61, count: 10) + head]
        for bytes in others + tails.map({ head + $0 }) {
            XCTAssertNil(PlatformShareMessage.decode(bytes))
        }
    }

    func testAListThatIsTooLongIsAnswered() throws {
        let name = "/folder/" + String(repeating: "n", count: 500)
        let fits = (PlatformShareMessage.byteLimit - PlatformShareMessage.head.utf8.count) / (name.utf8.count + 1)
        XCTAssertNotNil(try? files(Array(repeating: name, count: fits)))
        guard case let .failure(.tooLong(bytes, limit)) = PlatformShareMessage.encode(Array(repeating: name, count: fits + 1), windows: false) else { return XCTFail("the list should be too long") }
        XCTAssertEqual(limit, PlatformShareMessage.byteLimit)
        XCTAssertGreaterThan(bytes, limit)
    }

    func testMoreFilesThanTheLimitAreAnswered() throws {
        let many = (0 ... PlatformShareMessage.fileLimit).map { "/a/\($0)" }
        XCTAssertEqual(PlatformShareMessage.encode(many), .failure(.tooMany(count: many.count, limit: PlatformShareMessage.fileLimit)))
        XCTAssertEqual(PlatformShareMessage.decode(try files(Array(many.dropLast())), windows: false), Array(many.dropLast()))
        let bytes = Array(([PlatformShareMessage.head] + many).joined(separator: "\0").utf8)
        XCTAssertNil(PlatformShareMessage.decode(bytes))
    }

    func testArgumentsBecomeAbsoluteAtOnce() {
        func resolve(_ arguments: String..., windows: Bool = false, in folder: String = "/work/here") -> [PlatformShareMessage.Argument] {
            PlatformShareMessage.resolve(arguments, in: folder, windows: windows)
        }
        XCTAssertEqual(resolve("a.txt", "sub/b c.png", "../up", "/abs/c", "./tg:x"), [.file("/work/here/a.txt"), .file("/work/here/sub/b c.png"), .file("/work/here/../up"), .file("/abs/c"), .file("/work/here/./tg:x")])
        XCTAssertEqual(resolve("a\nb"), [.file("/work/here/a\nb")])
        XCTAssertEqual(resolve("a.txt", in: "/work/here/"), [.file("/work/here/a.txt")])
        XCTAssertEqual(resolve(#"a.txt"#, #"sub\b.png"#, #"D:\c.txt"#, windows: true, in: #"C:\work"#), [.file(#"C:\work\a.txt"#), .file(#"C:\work\sub\b.png"#), .file(#"D:\c.txt"#)])
    }

    func testALinkOrANetworkNameIsNotAFile() {
        for argument in ["tg://resolve?domain=a", "tg:resolve", "TG://a", "Tg:msg", "https://t.me/a", "file:///etc/passwd", "smb://server/share", "ftp://x/y"] {
            guard case .refused = PlatformShareMessage.resolve([argument], in: "/work").first else { return XCTFail("\(argument) must be refused") }
        }
        for argument in [#"\\server\share\a"#, #"\a"#, "C:a", "", "a\0b"] {
            guard case .refused = PlatformShareMessage.resolve([argument], in: #"C:\work"#, windows: true).first else { return XCTFail("\(argument) must be refused") }
        }
        XCTAssertEqual(PlatformShareMessage.resolve(["tg"], in: "/work", windows: false), [.file("/work/tg")])
        XCTAssertEqual(PlatformShareMessage.resolve(["a:b"], in: "/work", windows: false), [.file("/work/a:b")])
        XCTAssertEqual(PlatformShareMessage.resolve(["sub/x://y"], in: "/work", windows: false), [.file("/work/sub/x://y")])
        guard case .refused = PlatformShareMessage.resolve(["a.txt"], in: "relative").first else { return XCTFail("a working folder that is not absolute must be refused") }
    }
}

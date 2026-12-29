import Foundation
import PlatformLinux
import PlatformServices
import PlatformTestSupport
import XCTest

final class DesktopPasteboardTests: XCTestCase {
    private let clipboard = FakeClipboard()
    private var scheduled: [() -> Void] = []
    private var png: Data? = Data("png".utf8)
    private lazy var pasteboard: PlatformPasteboard = DesktopPasteboard(bus: clipboard, encodePNG: { [unowned self] _ in self.png },
                                                                        schedule: { [unowned self] in self.scheduled.append($0) })

    func testCopiedTextIsOfferedOnceInEveryTextFormat() {
        XCTAssertTrue(pasteboard.copy("Привет 👋"))
        XCTAssertEqual(pasteboard.string(forType: .string), "Привет 👋")
        XCTAssertEqual(clipboard.offers.count, 0)
        settle()
        XCTAssertEqual(clipboard.offers.count, 1)
        for format in ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain"] {
            XCTAssertEqual(clipboard.text(format), "Привет 👋", format)
        }
        XCTAssertEqual(clipboard.releases, 0)
    }

    func testTextIsReadInTheBestFormatAnotherAppOffers() {
        let cases: [([String: Data], String?)] = [
            (["STRING": Data([0x63, 0x61, 0x66, 0xE9]), "UTF8_STRING": Data("café".utf8)], "café"),
            (["STRING": Data([0x63, 0x61, 0x66, 0xE9])], "café"),
            (["text/plain; charset=\"UTF-8\"": Data("да".utf8)], "да"),
            (["text/plain;charset=utf8": Data("да".utf8)], "да"),
            (["text/plain;charset=utf-8;format=flowed": Data("да".utf8)], "да"),
            (["text/plain; format=flowed; charset = \"UTF8\"": Data("да".utf8)], "да"),
            (["text/plain;format=flowed;charset=unknown": Data("no".utf8)], nil),
            (["text/plain": Data([0xFF, 0xFE, 0x41, 0x00])], "A"),
            (["UTF8_STRING": Data("end\0".utf8)], "end"),
            (["text/plain;charset=utf-8": Data([0xC3]), "text/plain": Data("next".utf8)], "next"),
            (["text/plain;format=flowed;charset=utf-16le": Data([65, 0])], "A"),
            (["text/plain;charset=iso-8859-1;format=flowed": Data([0xE9])], "é"),
            (["text/plain": Data()], ""),
            (["image/png": Data("png".utf8)], nil),
            ([:], nil),
        ]
        for (contents, expected) in cases {
            clipboard.copyElsewhere(contents)
            XCTAssertEqual(pasteboard.string(forType: .string), expected, "\(contents.keys.sorted())")
            XCTAssertEqual(pasteboard.hasString, expected != nil, "\(contents.keys.sorted())")
        }
    }

    func testX11StringReturnsLatin1TextAndItsUTF8Bytes() {
        for (contents, expected): ([String: Data], String) in [
            (["STRING": Data([0xFF, 0xFE, 9, 0xE9, 10, 0, 0])], "ÿþ\té\n"),
            (["STRING": Data([0xFE, 0xFF, 65, 66])], "þÿAB"),
            (["STRING": Data([99, 97, 102, 0xE9])], "café"),
            (["sTrInG": Data([0xE9])], "é"),
            (["STRING": Data([65, 0, 66, 0])], "A\0B"),
            (["STRING": Data()], ""),
            (["STRING": Data([0xE9]), "UTF8_STRING": Data("Привет".utf8)], "Привет"),
        ] {
            clipboard.copyElsewhere(contents)
            XCTAssertEqual(pasteboard.string(forType: .string), expected)
            XCTAssertEqual(pasteboard.data(forType: .string), Data(expected.utf8))
        }
    }

    func testClipboardCharsetsProvideUTF8TextAndHTML() throws {
        let value = "Я👋A"
        for (charset, encoding) in [("utf-16", String.Encoding.utf16), ("utf-16le", .utf16LittleEndian), ("utf-16be", .utf16BigEndian)] {
            let data = try XCTUnwrap((value + "\0").data(using: encoding))
            clipboard.copyElsewhere(["text/plain; charset=\"\(charset.uppercased())\"": data, "text/html;charset=\(charset)": data])
            XCTAssertTrue(pasteboard.hasString)
            XCTAssertEqual(pasteboard.types, [.html, .string])
            for type in [PlatformPasteboardType.string, .html] {
                XCTAssertEqual(pasteboard.string(forType: type), value)
                XCTAssertEqual(pasteboard.data(forType: type), Data(value.utf8))
            }
        }
        clipboard.copyElsewhere(["text/plain;charset=iso-8859-1": Data([0xFF, 0xFE, 10, 0xE9, 0])])
        XCTAssertEqual(pasteboard.string(forType: .string), "ÿþ\né")
        XCTAssertEqual(pasteboard.data(forType: .string), Data("ÿþ\né".utf8))
    }

    func testUTF16ByteOrderMarkGivesTextAndHTMLTheSameUTF8Bytes() throws {
        let value = "<b>Я👋A</b>"
        for (marker, encoding) in [(Data([0xFF, 0xFE]), String.Encoding.utf16LittleEndian), (Data([0xFE, 0xFF]), .utf16BigEndian)] {
            let bytes = marker + (try XCTUnwrap((value + "\0\0").data(using: encoding)))
            clipboard.copyElsewhere(["text/plain": bytes, "text/html": bytes, "image/png": bytes])
            for type in [PlatformPasteboardType.string, .html] {
                XCTAssertEqual(pasteboard.string(forType: type), value)
                XCTAssertEqual(pasteboard.data(forType: type), Data(value.utf8))
            }
            XCTAssertEqual(pasteboard.data(forType: .png), bytes)
            clipboard.copyElsewhere(["text/html": marker + Data([65]), "text/html;charset=utf-8": Data(value.utf8)])
            XCTAssertEqual(pasteboard.data(forType: .html), Data(value.utf8))
            XCTAssertEqual(pasteboard.string(forType: .html), value)
        }
    }

    func testUTF16ClipboardKeepsInteriorZerosAndRefusesUnpairedSurrogates() {
        let cases: [(String, Data, String?)] = [
            ("utf-16le", Data([65, 0, 0, 0, 66, 0, 0, 0]), "A\0B"),
            ("utf-16be", Data([0, 65, 0, 0, 0, 66, 0, 0]), "A\0B"),
            ("utf-16", Data([0xFF, 0xFE, 0x3D, 0xD8, 0, 0xDE, 0, 0]), "😀"),
            ("utf-16le", Data([0, 0xD8]), nil),
            ("utf-16be", Data([0xDC, 0]), nil),
        ]
        for (charset, data, expected) in cases {
            clipboard.copyElsewhere(["text/plain;charset=\(charset)": data, "text/html;charset=\(charset)": data])
            XCTAssertEqual(pasteboard.string(forType: .string), expected)
            XCTAssertEqual(pasteboard.data(forType: .html), expected.map { Data($0.utf8) })
        }
    }

    func testClipboardPrefersUTF8AndSkipsIncompleteUTF16() {
        clipboard.copyElsewhere(["text/plain;charset=utf-16le": Data([65, 0]), "UTF8_STRING": Data("B".utf8)])
        XCTAssertEqual(pasteboard.string(forType: .string), "B")
        clipboard.copyElsewhere(["text/plain;charset=utf-16le": Data([65]), "text/plain;charset=iso-8859-1": Data([0xE9])])
        XCTAssertEqual(pasteboard.data(forType: .string), Data("é".utf8))
    }

    func testAPictureIsPastedOnlyWithoutText() throws {
        let desktop = try XCTUnwrap(pasteboard as? DesktopPasteboard)
        var paste: () -> Void = {}, pictures: [Data?] = []
        desktop.onPaste({ press in paste = { press() } }) { pictures.append($0.pictureWithoutText?()) }
        for (format, name) in [("image/png", "png"), ("image/jpeg", "jpeg"), ("image/webp", "webp")] {
            clipboard.copyElsewhere([format: Data(name.utf8)])
            paste()
            clipboard.copyElsewhere([format: Data(name.utf8), "text/plain;charset=utf-8": Data(" \n".utf8)])
            paste()
            clipboard.copyElsewhere([format: Data(name.utf8), "text/plain;charset=utf-8": Data("caption".utf8)])
            paste()
        }
        XCTAssertEqual(pictures, ["png", "jpeg", "webp"].flatMap { [Data($0.utf8), Data($0.utf8), nil] })
        clipboard.copyElsewhere(["text/plain;charset=utf-8": Data("text".utf8)])
        paste()
        XCTAssertEqual(pictures.last, .some(nil))
    }

    func testPictureLoaderStaysWithTheOriginalCopy() throws {
        let reader: PlatformPasteboardReading = pasteboard
        let old = Data([1]), next = Data([2])
        XCTAssertNil(reader.pictureWithoutText)
        clipboard.copyElsewhere(["image/png": old, "image/jpeg": next])
        let load = try XCTUnwrap(reader.pictureWithoutText), pending = try XCTUnwrap(reader.pictureWithoutText)
        XCTAssertTrue(clipboard.reads.isEmpty)
        XCTAssertEqual(load(), old)
        clipboard.copyElsewhere(["image/png": next])
        XCTAssertNil(pending())
        XCTAssertNil(load())
        XCTAssertEqual(clipboard.reads, ["image/png"])
        XCTAssertEqual(reader.pictureWithoutText?(), next)
    }

    func testTwoCopiesOfOnePictureInARowPasteTwice() throws {
        let picture = Data([1, 2, 3])
        clipboard.copyElsewhere(["image/png": picture])
        let first = try XCTUnwrap(pasteboard.pictureWithoutText)
        XCTAssertEqual(first(), picture)
        clipboard.copyElsewhere(["image/png": picture])
        XCTAssertNil(first())
        let second = try XCTUnwrap(pasteboard.pictureWithoutText)
        XCTAssertEqual([second(), second()], [picture, picture])
    }

    func testPictureSelectionStopsWhenTheTextOwnerChanges() {
        let reader: PlatformPasteboardReading = pasteboard
        clipboard.copyElsewhere(["text/plain": Data([32]), "image/png": Data([1])])
        clipboard.duringRead = { [clipboard] in clipboard.copyElsewhere(["image/png": Data([2])]) }
        XCTAssertNil(reader.pictureWithoutText)
        XCTAssertEqual(clipboard.reads, ["text/plain"])
    }

    func testPictureFallsBackOnlyWithinOneCopy() throws {
        let png = "image/png", jpeg = "image/jpeg", webp = "image/webp"
        let images = [png: Data(), jpeg: Data([2]), webp: Data([3])]
        clipboard.copyElsewhere(images)
        let load = try XCTUnwrap(pasteboard.pictureWithoutText)
        XCTAssertEqual(load(), images[jpeg])
        clipboard.unavailable = jpeg
        XCTAssertEqual(load(), images[webp])
        XCTAssertEqual(clipboard.reads, [png, jpeg, png, jpeg, webp])
        clipboard.duringRead = { [clipboard] in clipboard.copyElsewhere(images) }
        XCTAssertNil(load())
        XCTAssertEqual(clipboard.reads, [png, jpeg, png, jpeg, webp, png])
        clipboard.copyElsewhere([png: Data(), jpeg: Data([2])])
        let failed = try XCTUnwrap(pasteboard.pictureWithoutText)
        XCTAssertNil(failed())
    }

    func testFilesFromAFileManager() {
        let formats = ["text/uri-list", "text/uri-list;charset=utf-8", "Text/URI-List; charset = \"UTF8\"", "text/uri-list;version=1"]
        for format in formats {
            clipboard.copyElsewhere([format: Data("# comment\r\nfile:///home/u/a%20b.txt\r\nfile://localhost/home/u/%D1%84/\r\nfile:/home/u/c%23d.txt\r\n".utf8)])
            XCTAssertEqual(pasteboard.filePaths, ["/home/u/a b.txt", "/home/u/ф", "/home/u/c#d.txt"])
            XCTAssertEqual(pasteboard.pasteboardItems.map(\.fileURL?.path), ["/home/u/a b.txt", "/home/u/ф", "/home/u/c#d.txt"])
            XCTAssertEqual(pasteboard.string(forType: .fileURL), "file:///home/u/a%20b.txt")
            XCTAssertEqual(pasteboard.types, [.fileURL, .fileNames])
            XCTAssertEqual(pasteboard.availableType(from: [.string, .fileURL]), .fileURL)
        }
        XCTAssertEqual(clipboard.reads, formats)
        clipboard.copyElsewhere(["text/uri-list;charset=utf-16": Data("file:///bad".utf8)])
        XCTAssertNil(pasteboard.filePaths)
    }

    func testFilesStayWithTheOriginalClipboardDuringPaste() {
        let uri = "text/uri-list"
        clipboard.copyElsewhere([uri: Data("file:///home/u/first.txt\r\n".utf8), "text/plain": Data("first".utf8)])
        clipboard.duringRead = { [clipboard] in clipboard.copyElsewhere([uri: Data("file:///home/u/second.txt\r\n".utf8)]) }
        let initial = pasteboard.pasteboardItems
        XCTAssertTrue(initial.isEmpty, "\(initial)")
        XCTAssertEqual(clipboard.reads, [uri])
        let next = pasteboard.pasteboardItems
        XCTAssertEqual(next.map(\.fileURL?.lastPathComponent), ["second.txt"])
        XCTAssertEqual(next.first?.types, [.fileURL, .fileNames])
    }

    func testChoosingATypeStopsWhenTheClipboardChanges() {
        let uri = "text/uri-list"
        for fallback in [PlatformPasteboardType.url, .string] {
            clipboard.copyElsewhere([uri: Data("file:///first".utf8), "text/plain": Data("first".utf8)])
            let count = clipboard.reads.count
            clipboard.duringRead = { [clipboard] in clipboard.copyElsewhere([uri: Data("https://example.org/second".utf8)]) }
            XCTAssertNil(pasteboard.availableType(from: [.fileURL, fallback]))
            XCTAssertEqual(clipboard.reads.count, count + 1)
            XCTAssertEqual(pasteboard.availableType(from: [.fileURL, .url]), .url)
            XCTAssertEqual(pasteboard.string(forType: .url), "https://example.org/second")
        }
    }

    func testLinkFallbackStopsWhenTheAppCopiesDuringTheRead() {
        let next = "https://example.org/second"
        for bytes in [false, true] {
            clipboard.copyElsewhere(["text/uri-list": Data("https://example.org/first".utf8)])
            clipboard.duringRead = { [pasteboard] in
                _ = pasteboard.clearContents()
                XCTAssertTrue(pasteboard.setString(next, forType: .url))
            }
            if bytes { XCTAssertNil(pasteboard.data(forType: .url)) }
            else { XCTAssertNil(pasteboard.string(forType: .url)) }
            XCTAssertEqual(pasteboard.string(forType: .url), next)
            settle()
        }
    }

    func testFileFallbackStopsWhenAnotherCopyOffersTheSameFormats() {
        let uri = "text/uri-list", gnome = "x-special/gnome-copied-files"
        clipboard.unavailable = uri
        clipboard.copyElsewhere([uri: Data(), gnome: Data("copy\nfile:///tmp/first".utf8)])
        clipboard.duringRead = { [clipboard] in clipboard.copyElsewhere([uri: Data(), gnome: Data("copy\nfile:///tmp/second".utf8)]) }
        XCTAssertTrue(pasteboard.pasteboardItems.isEmpty)
        XCTAssertEqual(clipboard.reads, [uri])
        XCTAssertEqual(pasteboard.pasteboardItems.map(\.fileURL?.path), ["/tmp/second"])
        XCTAssertEqual(clipboard.reads, [uri, uri, gnome])
    }

    func testGnomeFilesAreReadWithoutAURIList() {
        clipboard.copyElsewhere(["x-special/gnome-copied-files": Data("cut\nfile:///tmp/one\nfile:///tmp/two\0".utf8)])
        XCTAssertEqual(pasteboard.filePaths, ["/tmp/one", "/tmp/two"])
    }

    func testUnusableURIListFallsBackWithinTheSameCopy() throws {
        let uri = "text/uri-list", gnome = "x-special/gnome-copied-files"
        clipboard.copyElsewhere([uri: Data("file:///tmp/".utf8) + [0xff], gnome: Data("copy\nfile:///tmp/a".utf8)])
        XCTAssertEqual(pasteboard.filePaths, ["/tmp/a"])
        XCTAssertEqual(pasteboard.types, [.fileURL, .fileNames])
        XCTAssertEqual(clipboard.reads, [uri, gnome])
        clipboard.copyElsewhere([uri: Data(), "text/x-moz-url": try XCTUnwrap("https://telegram.org/\nTitle".data(using: .utf16LittleEndian))])
        XCTAssertEqual(pasteboard.string(forType: .url), "https://telegram.org/")
    }

    func testBadFileBytesDoNotRenameOrHideOtherFiles() {
        let data = Data("file:///tmp/a".utf8) + [0xff] + Data("\r\nfile:///tmp/a%2fb\nfile:///tmp/b%252Fc\n".utf8)
        clipboard.copyElsewhere(["text/uri-list": data])
        XCTAssertEqual(pasteboard.filePaths, ["/tmp/b%2Fc"])
    }

    func testUnsafeFileAddressesAreIgnored() {
        let list = ["file://server/share", "file:///a?b", "file:///a#b", "file:///a%00b", "file:relative", "file:localhost/a", "file:/bad%00", "javascript:alert(1)", "/etc/passwd", "http://"]
        clipboard.copyElsewhere(["text/uri-list": Data(list.joined(separator: "\r\n").utf8)])
        XCTAssertNil(pasteboard.filePaths)
        XCTAssertNil(pasteboard.string(forType: .fileURL))
        XCTAssertNil(pasteboard.string(forType: .url))
        XCTAssertEqual(pasteboard.types, [])
    }

    func testAWebAddressIsNotAFile() {
        clipboard.copyElsewhere(["text/uri-list": Data("https://telegram.org/?a=1\r\n".utf8), "Text/URI-List;charset=utf8": Data("file:///other".utf8)])
        XCTAssertNil(pasteboard.filePaths)
        XCTAssertEqual(pasteboard.string(forType: .url), "https://telegram.org/?a=1")
        XCTAssertEqual(pasteboard.types, [.url])
    }

    func testMozillaLinksSkipTitlesAndKeepURIListPriority() throws {
        let format = "text/x-moz-url", url = "https://telegram.org/?a=1"
        let bookmarks = "file:///tmp/a\r\nhttps://title.invalid/\r\n\(url)\nЗаголовок"
        let bytes = try XCTUnwrap(bookmarks.data(using: .utf16LittleEndian))
        clipboard.copyElsewhere([format: bytes])
        XCTAssertEqual(pasteboard.types, [.url])
        XCTAssertEqual(pasteboard.string(forType: .url), url)
        XCTAssertEqual(pasteboard.data(forType: .url), Data(url.utf8))
        XCTAssertEqual(clipboard.reads, [format])
        clipboard.copyElsewhere([format: bytes, "text/uri-list": Data("file:///tmp/report\r\n".utf8)])
        XCTAssertEqual(pasteboard.filePaths, ["/tmp/report"])
        XCTAssertNil(pasteboard.string(forType: .url))
    }

    func testCopiedWebLinkReachesMozillaReaders() throws {
        let url = "https://telegram.org/"
        pasteboard.declareTypes([.url])
        XCTAssertTrue(pasteboard.setString(url, forType: .url))
        settle()
        XCTAssertEqual(clipboard.text("text/uri-list"), "\(url)\r\n")
        let bytes = try XCTUnwrap(clipboard.contents["text/x-moz-url"])
        XCTAssertEqual(String(data: bytes, encoding: .utf16LittleEndian), "\(url)\n")
    }

    func testCopiedFilesReachBothFileManagerFormats() {
        let urls = ["/tmp/a b", "/tmp/c"].map { URL(fileURLWithPath: $0, isDirectory: false) }
        XCTAssertTrue(pasteboard.writeFileURLs(urls))
        settle()
        XCTAssertEqual(clipboard.text("text/uri-list"), "file:///tmp/a%20b\r\nfile:///tmp/c\r\n")
        XCTAssertEqual(clipboard.text("x-special/gnome-copied-files"), "copy\nfile:///tmp/a%20b\nfile:///tmp/c")
        XCTAssertEqual(pasteboard.filePaths, ["/tmp/a b", "/tmp/c"])
        XCTAssertFalse(pasteboard.writeFileURLs([]))
    }

    func testCopiedFileAndWebAddressSurviveAnOwnershipChange() {
        let file = "file:///tmp/report.pdf", url = "https://telegram.org/"
        let reader = DesktopPasteboard(bus: clipboard, encodePNG: { _ in nil })
        pasteboard.declareTypes([.fileURL, .url])
        XCTAssertTrue(pasteboard.setString(file, forType: .fileURL))
        XCTAssertTrue(pasteboard.setString(url, forType: .url))
        settle()
        XCTAssertEqual(clipboard.text("text/uri-list"), "\(file)\r\n\(url)\r\n")
        XCTAssertEqual(clipboard.text("x-special/gnome-copied-files"), "copy\n\(file)")
        clipboard.copyElsewhere(clipboard.contents)
        XCTAssertEqual(reader.filePaths, ["/tmp/report.pdf"])
        XCTAssertEqual(reader.string(forType: .fileURL), file)
        XCTAssertEqual(reader.string(forType: .url), url)
        XCTAssertEqual(reader.types, [.fileURL, .fileNames, .url])
    }

    func testFileAddressDeclaredAsBothURLTypesIsOfferedOnce() {
        let file = "file:///tmp/report.pdf"
        pasteboard.declareTypes([.fileURL, .url])
        XCTAssertTrue(pasteboard.setString(file, forType: .fileURL))
        XCTAssertTrue(pasteboard.setString(file, forType: .url))
        settle()
        XCTAssertEqual(clipboard.text("text/uri-list"), "\(file)\r\n")
        XCTAssertEqual(clipboard.text("x-special/gnome-copied-files"), "copy\n\(file)")
    }

    func testAnImageIsOfferedWithItsFile() throws {
        let file = URL(fileURLWithPath: "/tmp/photo.jpg", isDirectory: false)
        XCTAssertTrue(pasteboard.write(fileURLs: [file], images: [try image()]))
        settle()
        XCTAssertEqual(clipboard.formats, ["text/uri-list", "x-special/gnome-copied-files", "image/png"])
        XCTAssertEqual(clipboard.text("image/png"), "png")
        XCTAssertTrue(pasteboard.canReadImage)
        XCTAssertTrue(pasteboard.copyImage(try image()))
        settle()
        XCTAssertEqual(clipboard.formats, ["image/png"])
        XCTAssertNil(pasteboard.filePaths)
        png = nil
        XCTAssertFalse(pasteboard.write(fileURLs: [], images: [try image()]))
    }

    func testACopyThatFailsKeepsThePreviousContents() throws {
        pasteboard.copy("text")
        settle()
        let before = pasteboard.changeCount
        png = nil
        XCTAssertFalse(pasteboard.copyImage(try image()))
        XCTAssertFalse(pasteboard.write(fileURLs: [], images: [try image()]))
        XCTAssertFalse(pasteboard.writeFileURLs([]))
        settle()
        XCTAssertEqual(pasteboard.changeCount, before)
        XCTAssertEqual(pasteboard.string(forType: .string), "text")
        XCTAssertEqual(clipboard.text("text/plain"), "text")
        XCTAssertEqual([clipboard.offers.count, clipboard.releases], [1, 0])
    }

    func testImageFormatsFromOtherApps() {
        for (format, type) in [("image/png", "public.png"), ("image/jpeg", "public.jpeg"), ("image/webp", "org.webmproject.webp"), ("image/gif", "com.compuserve.gif")] {
            clipboard.copyElsewhere([format: Data(format.utf8)])
            XCTAssertTrue(pasteboard.canReadImage, format)
            XCTAssertEqual(pasteboard.types, [PlatformPasteboardType(type)])
            XCTAssertEqual(pasteboard.data(forType: PlatformPasteboardType(type)), Data(format.utf8))
        }
        clipboard.copyElsewhere(["text/plain": Data("text".utf8)])
        XCTAssertFalse(pasteboard.canReadImage)
    }

    func testImageCopiesKeepTheirTypeAndBytes() {
        let bytes = Data([0, 255, 0, 128])
        for (name, formats) in [("public.heif", ["image/heif"]), ("public.svg-image", ["image/svg+xml"]),
                                ("com.microsoft.ico", ["image/x-icon", "image/vnd.microsoft.icon"]),
                                ("com.adobe.photoshop-image", ["image/vnd.adobe.photoshop"])] {
            let type = PlatformPasteboardType(name)
            for format in formats {
                clipboard.copyElsewhere([format: bytes])
                XCTAssertTrue(pasteboard.canReadImage, format)
                XCTAssertEqual(pasteboard.availableType(from: [.png, type]), type, format)
                XCTAssertEqual(pasteboard.pasteboardItems.first?.types, [type], format)
                XCTAssertEqual(pasteboard.data(forType: type), bytes, format)
            }
            pasteboard.declareTypes([type])
            XCTAssertTrue(pasteboard.setData(bytes, forType: type))
            settle()
            XCTAssertEqual(clipboard.formats, formats)
            for format in formats { XCTAssertEqual(clipboard.contents[format], bytes) }
        }
    }

    func testSVGAndHEIFFollowRequestedTypeOrder() {
        let svg = PlatformPasteboardType("public.svg-image"), heif = PlatformPasteboardType("public.heif")
        let vector = Data("<svg/>".utf8), picture = Data([0, 1, 0, 255])
        clipboard.copyElsewhere(["image/svg+xml; charset=UTF-8": vector, "image/heif": picture])
        XCTAssertEqual(pasteboard.availableType(from: [svg, heif]), svg)
        XCTAssertEqual(pasteboard.availableType(from: [heif, svg]), heif)
        XCTAssertEqual(pasteboard.data(forType: svg), vector)
        XCTAssertEqual(pasteboard.data(forType: heif), picture)
    }

    func testDeclaredConcealmentMarksTheFirstOfferAndEndsWithTheCopy() {
        pasteboard.declareTypes([.string, .concealed])
        pasteboard.setString("private", forType: .string)
        settle()
        XCTAssertEqual(clipboard.text("text/plain"), "private")
        XCTAssertEqual(clipboard.text("x-kde-passwordManagerHint"), "secret")
        pasteboard.copy("ordinary")
        settle()
        XCTAssertEqual(clipboard.text("text/plain"), "ordinary")
        XCTAssertNil(clipboard.text("x-kde-passwordManagerHint"))
    }

    func testAPasswordIsMarkedWithoutBeingRepeatedInTheMark() {
        pasteboard.declareTypes([.string, .concealed])
        pasteboard.setString("hunter2", forType: .string)
        pasteboard.setString("hunter2", forType: .concealed)
        settle()
        XCTAssertEqual(clipboard.offers.count, 1)
        XCTAssertEqual(clipboard.text("x-kde-passwordManagerHint"), "secret")
        XCTAssertEqual(clipboard.text("text/plain"), "hunter2")
    }

    func testPrivateTypesSurviveATripThroughTheClipboard() {
        let type = PlatformPasteboardType("Telegram Rich/Text;1")
        pasteboard.clearContents()
        pasteboard.setData(Data([0, 1, 2]), forType: type)
        settle()
        clipboard.copyElsewhere(clipboard.contents)
        XCTAssertEqual(pasteboard.types, [type])
        XCTAssertEqual(pasteboard.data(forType: type), Data([0, 1, 2]))
    }

    func testClearingReleasesTheClipboard() {
        pasteboard.copy("text")
        settle()
        pasteboard.clearContents()
        settle()
        XCTAssertEqual(clipboard.releases, 1)
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(pasteboard.types, [])
    }

    func testChangesAfterAnotherAppCopiesAreRefused() {
        pasteboard.copy("ours")
        settle()
        let before = pasteboard.changeCount
        clipboard.copyElsewhere(["text/plain": Data("theirs".utf8)])
        XCTAssertGreaterThan(pasteboard.changeCount, before)
        XCTAssertFalse(pasteboard.setString("late", forType: .string))
        XCTAssertEqual(pasteboard.addTypes([.html]), 0)
        XCTAssertEqual(pasteboard.string(forType: .string), "theirs")
        settle()
        XCTAssertEqual(clipboard.offers.count, 1)
    }

    func testAClearThatHasNotRunDoesNotEraseWhatAnotherAppCopied() {
        pasteboard.copy("ours")
        settle()
        pasteboard.clearContents()
        clipboard.copyElsewhere(["text/plain": Data("theirs".utf8)])
        settle()
        XCTAssertEqual(clipboard.releases, 0)
        XCTAssertEqual(pasteboard.string(forType: .string), "theirs")
    }

    func testANewCopyWinsOverAnEarlierOneElsewhere() {
        pasteboard.copy("ours")
        clipboard.copyElsewhere(["text/plain": Data("theirs".utf8)])
        settle()
        XCTAssertEqual(pasteboard.string(forType: .string), "ours")
        XCTAssertEqual(clipboard.text("text/plain"), "ours")
    }

    func testARefusedOfferShowsWhatTheClipboardStillHolds() {
        clipboard.copyElsewhere(["text/plain": Data("theirs".utf8)])
        clipboard.refuses = true
        pasteboard.copy("ours")
        let before = pasteboard.changeCount
        settle()
        XCTAssertEqual(pasteboard.string(forType: .string), "theirs")
        XCTAssertGreaterThan(pasteboard.changeCount, before)
    }

    func testDataIsDroppedWhenTheClipboardChangesDuringTheRead() {
        clipboard.copyElsewhere(["text/plain": Data("old".utf8), "text/uri-list": Data("file:///old\r\n".utf8)])
        _ = pasteboard.changeCount
        clipboard.duringRead = { [clipboard] in clipboard.copyElsewhere(["text/plain": Data("new".utf8)]) }
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
        clipboard.copyElsewhere(["text/uri-list": Data("file:///old\r\n".utf8)])
        clipboard.duringRead = { [clipboard] in clipboard.copyElsewhere(["text/plain": Data("new".utf8)]) }
        XCTAssertNil(pasteboard.filePaths)
    }

    func testTheObserverIsRemovedWithThePasteboard() {
        var pasteboard: DesktopPasteboard? = DesktopPasteboard(bus: clipboard, encodePNG: { _ in nil })
        XCTAssertEqual(clipboard.observers, 1)
        XCTAssertNotNil(pasteboard)
        pasteboard = nil
        XCTAssertEqual(clipboard.observers, 0)
    }

    private func settle() {
        let work = scheduled
        scheduled = []
        work.forEach { $0() }
    }

    private func image() throws -> PlatformImage {
        try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([0, 0, 0, 255]))))
    }
}

private final class FakeClipboard: DesktopClipboardBus {
    private(set) var contents: [String: Data] = [:]
    private(set) var formats: [String] = [], reads: [String] = []
    private(set) var offers: [[DesktopClipboardContent]] = []
    private(set) var releases = 0
    var refuses = false
    var unavailable: String?
    var duringRead: (() -> Void)?
    private let owners = Listeners<([String]) -> Void>()

    var observers: Int { owners.count }

    func observeOtherOwners(_ handler: @escaping ([String]) -> Void) -> PlatformObservation { owners.add(handler) }

    func read(_ format: String, limit: Int) -> Data? {
        reads.append(format)
        let hook = duringRead
        duringRead = nil
        defer { hook?() }
        return format == unavailable ? nil : contents[format].flatMap { $0.count <= limit ? $0 : nil }
    }

    func offer(_ contents: [DesktopClipboardContent]) -> Bool {
        guard !refuses else { return false }
        offers.append(contents)
        formats = contents.map(\.format)
        self.contents = Dictionary(uniqueKeysWithValues: contents.map { ($0.format, $0.data) })
        return true
    }

    func release() {
        releases += 1
        contents = [:]
        formats = []
    }

    func copyElsewhere(_ contents: [String: Data]) {
        self.contents = contents
        formats = contents.keys.sorted()
        owners.all.forEach { $0(formats) }
    }

    func text(_ format: String) -> String? { contents[format].map { String(decoding: $0, as: UTF8.self) } }
}

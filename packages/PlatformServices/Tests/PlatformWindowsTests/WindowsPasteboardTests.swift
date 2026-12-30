import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsPasteboardTests: XCTestCase {
    private let transport = FakeClipboardTransport()
    private lazy var pasteboard = WindowsPasteboard(transport: transport)

    func testStringsAndUTF8DataProduceTheSameEntries() {
        for (type, text) in [(PlatformPasteboardType.string, "Привет\r\n👋"), (.html, "<b>hi</b>"), (.url, "https://telegram.org"), (.fileURL, "file:///C:/Test.txt"), (.concealed, "secret"), (.rtf, "rtf")] {
            let a = FakeClipboardTransport(), b = FakeClipboardTransport()
            XCTAssertTrue(WindowsPasteboard(transport: a).setString(text, forType: type))
            XCTAssertTrue(WindowsPasteboard(transport: b).setData(Data(text.utf8), forType: type))
            XCTAssertEqual(a.availableFormats(), b.availableFormats())
            XCTAssertEqual(a.availableFormats().map { a.read($0) }, b.availableFormats().map { b.read($0) })
        }
        for type in [PlatformPasteboardType.string, .html, .url, .fileURL] { XCTAssertFalse(pasteboard.setData(Data([0xff]), forType: type)) }
    }

    func testPictureStaysWithItsCopyAndSurvivesDelayedRendering() throws {
        let reader: PlatformPasteboardReading = pasteboard
        let images = [.png, WindowsClipboardFormat.jpeg].map { WindowsClipboardEntry(format: $0, data: Data([1])) }
        transport.setExternal(images)
        transport.duringDiscovery = { $0.setExternal(images) }
        XCTAssertNil(reader.pictureWithoutText)
        transport.duringDiscovery = nil
        let load = try XCTUnwrap(reader.pictureWithoutText)
        var reads: [WindowsClipboardFormat] = []
        transport.duringRead = { board, format in
            reads.append(format)
            board.setExternal(images)
        }
        XCTAssertEqual(load(), Data([1]))
        XCTAssertNil(load())
        XCTAssertEqual(reads, [.png])
    }

    func testFallbackFormatsNeverReadTheNextCopy() throws {
        let dib = try XCTUnwrap(WindowsClipboardCodec.encodeDIB(width: 1, height: 1, premultipliedRGBA: Data([0, 0, 0, 255])))
        let jpeg = WindowsClipboardEntry(format: .jpegMIME, data: Data([1]))
        let text = WindowsClipboardEntry(format: .text, data: Data("new".utf8))
        let bitmap = WindowsClipboardEntry(format: .dib, data: dib)
        transport.setExternal([jpeg])
        let load = try XCTUnwrap(pasteboard.pictureWithoutText)
        transport.duringRead = { board, _ in board.setExternal([jpeg, text, bitmap]) }
        XCTAssertNil(load())
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertNil(pasteboard.data(forType: .png))
        transport.duringRead = nil
        XCTAssertEqual(pasteboard.data(forType: PlatformPasteboardType("public.jpeg")), jpeg.data)
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
        XCTAssertNotNil(pasteboard.data(forType: .png))
    }

    func testCopyAndReadUnicodeTextNormalizesLineEndingsAndTracksChanges() {
        let initial = pasteboard.changeCount
        XCTAssertTrue(pasteboard.copy("Hello\nWorld\r\nПривет 👋\rEnd"))
        XCTAssertGreaterThan(pasteboard.changeCount, initial)
        XCTAssertTrue(pasteboard.hasString)
        XCTAssertEqual(pasteboard.types, [.string])
        XCTAssertEqual(pasteboard.availableType(from: [.html, .string]), .string)
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello\nWorld\nПривет 👋\nEnd")
        XCTAssertEqual(pasteboard.data(forType: .string), Data("Hello\nWorld\nПривет 👋\nEnd".utf8))

        XCTAssertEqual(transport.read(.unicodeText), WindowsClipboardCodec.encodeUnicodeText("Hello\r\nWorld\r\nПривет 👋\r\nEnd"))

        pasteboard.clearContents()
        XCTAssertFalse(pasteboard.hasString)
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertTrue(pasteboard.types.isEmpty)
        XCTAssertTrue(pasteboard.pasteboardItems.isEmpty)
    }

    func testTablesAndListsOfOfficeProgramsArePastedFromTheirHTML() {
        let html = WindowsClipboardEntry(format: .html, data: WindowsClipboardCodec.encodeHTML("<table><tr><td>a<td>b</table>"))
        for (body, type) in [(#"\trowd\cellx9\intbl a\cell b\cell\row"#, PlatformPasteboardType.html), (#"{\listtext 1.\tab}a\par"#, .html), (#"\b a\b0\par"#, .rtf)] {
            let rtf = WindowsClipboardEntry(format: .rtf, data: Data("{\\rtf1 \(body)}".utf8))
            transport.setExternal([rtf, html])
            XCTAssertEqual(pasteboard.richText?.type, type, body)
            XCTAssertEqual(pasteboard.richText?.data, pasteboard.data(forType: type), body)
            transport.setExternal([rtf])
            XCTAssertEqual(pasteboard.richText?.type, .rtf, body)
        }
        XCTAssertEqual(Array(WindowsClipboardCodec.encodeUnicodeText("a\r\0\n\r\r\n\nb\r")), Array("a\r\n\r\n\r\n\r\nb\r\n\0".utf16).flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] })
    }

    func testTextDropsOneInitialByteOrderMarkAndStopsAtNUL() throws {
        for (format, text, expected) in [(WindowsClipboardFormat.text, "line1\r\nline2", "line1\nline2"), (.unicodeText, "visible", "visible"),
                                         (.text, "\u{feff}\u{feff}тест\r\n👋", "\u{feff}тест\n👋"), (.unicodeText, "\u{feff}\u{feff}a\u{feff}b", "\u{feff}a\u{feff}b"),
                                         (.url, "\u{feff}tg://resolve?domain=telegram", "tg://resolve?domain=telegram")] {
            let bytes = try XCTUnwrap((text + "\0hidden").data(using: format == .text ? .utf8 : .utf16LittleEndian))
            transport.setExternal([WindowsClipboardEntry(format: format, data: bytes)])
            let type: PlatformPasteboardType = format == .url ? .url : .string
            if type == .string { XCTAssertTrue(pasteboard.hasString) }
            XCTAssertEqual(pasteboard.string(forType: type), expected)
            XCTAssertEqual(pasteboard.data(forType: type), Data(expected.utf8))
        }
    }

    func testHTMLFormatRoundTripAndMalformedHeaders() {
        let fragment = "<b>Привет</b> &amp; <i>Telegram</i>"
        XCTAssertTrue(pasteboard.setString(fragment, forType: .html))
        let encoded = transport.read(.html)
        XCTAssertNotNil(encoded)
        let header = encoded.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(header.hasPrefix("Version:0.9\r\nStartHTML:"))
        XCTAssertTrue(header.contains("<!--StartFragment-->\(fragment)<!--EndFragment-->"))
        XCTAssertEqual(pasteboard.string(forType: .html), fragment)
        XCTAssertEqual(pasteboard.data(forType: .html), Data(fragment.utf8))

        let prefix = "Version:0.9\r\nStartHTML:0000000055\r\nEndHTML:0000000125\r\n"
        let body = "<html><body><!--StartFragment--><span>ok</span><!--EndFragment--></body></html>"
        let exact = "Version:0.9\r\nStartHTML:\(String(format: "%010d", prefix.utf8.count))\r\nEndHTML:\(String(format: "%010d", prefix.utf8.count + body.utf8.count))\r\n" + body
        transport.setExternal([WindowsClipboardEntry(format: .html, data: Data(exact.utf8))])
        XCTAssertEqual(pasteboard.string(forType: .html), "<span>ok</span>")

        transport.setExternal([WindowsClipboardEntry(format: .html, data: Data("Version:0.9\r\nStartFragment:9999\r\nEndFragment:100\r\n<html></html>".utf8))])
        XCTAssertNil(pasteboard.string(forType: .html))

        transport.setExternal([WindowsClipboardEntry(format: .html, data: Data("<em>plain</em>".utf8))])
        XCTAssertEqual(pasteboard.string(forType: .html), "<em>plain</em>")
    }

    func testHTMLOffsetsIncludeTerminatingNUL() {
        let data = Data("Version:0.9\r\nStartHTML:0000000055\r\nEndHTML:0000000064\r\n<b>x</b>\0".utf8)
        XCTAssertEqual(WindowsClipboardCodec.decodeHTML(data), "<b>x</b>")
        XCTAssertNil(WindowsClipboardCodec.decodeHTML(data.dropLast()))
    }

    func testConcealedPasswordEmitsWindowsPrivacyMarkersAtomically() {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, .concealed])
        XCTAssertTrue(pasteboard.types.contains(.concealed))
        XCTAssertEqual(transport.read(.excludeFromMonitor), Data())
        XCTAssertEqual(transport.read(.canIncludeInHistory), Data([0, 0, 0, 0]))
        XCTAssertEqual(transport.read(.canUploadToCloud), Data([0, 0, 0, 0]))

        XCTAssertTrue(pasteboard.setString("s3cr3t!", forType: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), "s3cr3t!")
        XCTAssertEqual(transport.read(.excludeFromMonitor), Data())
        XCTAssertEqual(transport.read(.canIncludeInHistory), Data([0, 0, 0, 0]))
        XCTAssertEqual(transport.read(.canUploadToCloud), Data([0, 0, 0, 0]))

        XCTAssertTrue(pasteboard.setString("s3cr3t!", forType: .concealed))
        XCTAssertEqual(pasteboard.string(forType: .string), "s3cr3t!")
        XCTAssertEqual(pasteboard.string(forType: .concealed), "s3cr3t!")
        XCTAssertEqual(transport.read(.canIncludeInHistory), Data([0, 0, 0, 0]))

        transport.setExternal([
            WindowsClipboardEntry(format: .unicodeText, data: WindowsClipboardCodec.encodeUnicodeText("from-manager")),
            WindowsClipboardEntry(format: .excludeFromMonitor, data: Data()),
        ])
        XCTAssertTrue(pasteboard.types.contains(.concealed))
        XCTAssertEqual(pasteboard.string(forType: .string), "from-manager")
    }

    func testConcealedCopiesKeepTheirMarkersAcrossFailedWritesAndOtherCopies() {
        func fail(_ body: () -> Void) {
            transport.acceptWrites = false
            body()
            transport.acceptWrites = true
        }
        let interruptions: [() -> Void] = [
            { [self] in fail { pasteboard.declareTypes([.string, .concealed]) } },
            { [self] in
                pasteboard.declareTypes([.string])
                fail { pasteboard.addTypes([.concealed]) }
            },
            { [self] in
                pasteboard.declareTypes([.string])
                fail { XCTAssertFalse(pasteboard.setString("s3cr3t!", forType: .concealed)) }
            },
            { [self] in
                pasteboard.declareTypes([.string, .concealed])
                transport.setExternal([])
            },
            { [self] in
                pasteboard.declareTypes([.string])
                transport.setExternal([])
                pasteboard.addTypes([.concealed])
            },
            { [self] in
                transport.setExternal([])
                fail { XCTAssertFalse(pasteboard.setString("s3cr3t!", forType: .concealed)) }
            },
        ]
        for interrupt in interruptions {
            XCTAssertTrue(pasteboard.copy("open"))
            XCTAssertNil(transport.read(.excludeFromMonitor))
            interrupt()
            XCTAssertTrue(pasteboard.setString("s3cr3t!", forType: .string))
            XCTAssertEqual(pasteboard.string(forType: .string), "s3cr3t!")
            XCTAssertEqual(transport.read(.excludeFromMonitor), Data())
            XCTAssertEqual(transport.read(.canIncludeInHistory), Data([0, 0, 0, 0]))
            XCTAssertEqual(transport.read(.canUploadToCloud), Data([0, 0, 0, 0]))
        }
        pasteboard.declareTypes([.string])
        fail { pasteboard.addTypes([.concealed]) }
        pasteboard.addTypes([.concealed])
        XCTAssertEqual(transport.read(.excludeFromMonitor), Data())
    }

    func testOneCopyIsOneChangeWithAllItsFormats() {
        let parts: [(PlatformPasteboardType, Data)] = [(.html, Data("<b>hi</b>".utf8)), (.rtf, Data("rtf".utf8)), (.string, Data("hi".utf8))]
        let markers: [WindowsClipboardFormat] = [.excludeFromMonitor, .canIncludeInHistory, .canUploadToCloud]
        for (contents, formats) in [(parts, [.html, .rtf, .unicodeText]), (parts + [(.concealed, Data("hi".utf8))], [.html, .rtf, .unicodeText, .concealedMarker] + markers)] {
            let count = pasteboard.changeCount
            XCTAssertTrue(pasteboard.write(contents))
            XCTAssertEqual(pasteboard.changeCount, count + 1)
            XCTAssertEqual(transport.availableFormats(), formats)
            XCTAssertEqual(pasteboard.string(forType: .string), "hi")
            XCTAssertEqual(pasteboard.string(forType: .html), "<b>hi</b>")
        }
        XCTAssertFalse(pasteboard.write([(.url, Data("javascript:alert(1)".utf8)), (.string, Data("text".utf8))]))
        XCTAssertEqual(transport.availableFormats(), [.unicodeText])
        transport.refused = .rtf
        XCTAssertTrue(pasteboard.write(parts))
        XCTAssertEqual(transport.availableFormats(), [.unicodeText])
        XCTAssertEqual(pasteboard.string(forType: .string), "hi")
        transport.refused = nil
        let count = pasteboard.changeCount
        XCTAssertTrue(pasteboard.copy("next"))
        XCTAssertEqual(pasteboard.changeCount, count + 1)
        transport.acceptWrites = false
        XCTAssertFalse(pasteboard.write(parts))
        XCTAssertEqual(pasteboard.string(forType: .string), "next")
        XCTAssertFalse(transport.availableFormats().contains(.html))
    }

    func testAPlainCopyAfterAConcealedOneAndAnotherProgramHasNoMarkers() {
        for addsTypes in [false, true] {
            pasteboard.declareTypes([.string, .concealed])
            XCTAssertTrue(pasteboard.setString("s3cr3t!", forType: .string))
            transport.setExternal([])
            if addsTypes { pasteboard.addTypes([.string]) }
            XCTAssertTrue(pasteboard.setString("open", forType: .string))
            XCTAssertEqual(transport.availableFormats(), [.unicodeText])
        }
    }

    func testTheRestOfACopyNeverReplacesTheCopyOfAnotherProgram() {
        let rich = PlatformPasteboardType("TelegramRichTextMessagePboardType")
        let theirs = [WindowsClipboardEntry(format: .unicodeText, data: WindowsClipboardCodec.encodeUnicodeText("theirs"))]
        for types: [PlatformPasteboardType] in [[.string], [.string, .concealed]] {
            pasteboard.declareTypes(types)
            XCTAssertTrue(pasteboard.setString("ours", forType: .string))
            transport.setExternal(theirs)
            pasteboard.addTypes([rich])
            XCTAssertFalse(pasteboard.setData(Data([1]), forType: rich))
            XCTAssertFalse(pasteboard.setData(nil, forType: .string))
            XCTAssertEqual(transport.availableFormats(), [.unicodeText])
            XCTAssertTrue(pasteboard.setString("ours", forType: .string))
            XCTAssertTrue(pasteboard.setData(Data([1]), forType: rich))
            transport.setExternal(theirs)
            XCTAssertFalse(pasteboard.setString("ours", forType: .string))
            XCTAssertFalse(pasteboard.setString("s3cr3t!", forType: .concealed))
            XCTAssertEqual(pasteboard.string(forType: .string), "theirs")
            XCTAssertTrue(pasteboard.setString("s3cr3t!", forType: .string))
            XCTAssertEqual(transport.availableFormats().prefix(2), [.unicodeText, .excludeFromMonitor])
            XCTAssertTrue(pasteboard.copy("open"))
            XCTAssertEqual(transport.availableFormats(), [.unicodeText])
        }
    }

    func testACopyMadeWhileOursWaitsForTheClipboardIsKept() throws {
        let theirs = [WindowsClipboardEntry(format: .unicodeText, data: WindowsClipboardCodec.encodeUnicodeText("theirs"))]
        let parts: [() -> Void] = [
            { [self] in XCTAssertFalse(pasteboard.setString("<b>ours</b>", forType: .html)) },
            { [self] in XCTAssertFalse(pasteboard.setString("s3cr3t!", forType: .concealed)) },
            { [self] in XCTAssertFalse(pasteboard.setData(nil, forType: .string)) },
            { [self] in pasteboard.addTypes([.concealed]) },
        ]
        for part in parts {
            XCTAssertTrue(pasteboard.copy("ours"))
            transport.beforeWrite = { $0.setExternal(theirs) }
            part()
            transport.beforeWrite = nil
            XCTAssertEqual(transport.availableFormats(), [.unicodeText])
            XCTAssertEqual(pasteboard.string(forType: .string), "theirs")
            XCTAssertFalse(pasteboard.setString("<b>ours</b>", forType: .html))
            XCTAssertEqual(pasteboard.string(forType: .string), "theirs")
        }
        transport.beforeWrite = { $0.setExternal(theirs) }
        pasteboard.clearContents()
        XCTAssertEqual(transport.availableFormats(), [])
        XCTAssertTrue(pasteboard.copy("ours"))
        XCTAssertEqual(pasteboard.string(forType: .string), "ours")
        XCTAssertTrue(pasteboard.setString("again", forType: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), "again")
        XCTAssertTrue(pasteboard.writeFileURLs([try XCTUnwrap(URL(string: "file:///C:/ours.txt"))]))
        XCTAssertEqual(transport.availableFormats(), [.dropFiles])
    }

    func testMarkersThatAreAlreadyThereAreNotWrittenAgain() {
        pasteboard.declareTypes([.string, .concealed])
        XCTAssertTrue(pasteboard.setString("s3cr3t!", forType: .string))
        let count = pasteboard.changeCount
        pasteboard.addTypes([.concealed])
        XCTAssertEqual(pasteboard.changeCount, count)
        XCTAssertEqual(pasteboard.string(forType: .string), "s3cr3t!")
    }

    func testAddTypesPreservesStagedTextAndCustomTelegramFormats() {
        let richType = PlatformPasteboardType("TelegramRichTextMessagePboardType")
        let refType = PlatformPasteboardType("TelegramRichTextMessageRefPboardType")
        let payload = Data("{\"text\":\"hi\"}".utf8)
        let ref = Data("msg-42".utf8)

        XCTAssertTrue(pasteboard.copy("hi"))
        pasteboard.addTypes([richType])
        XCTAssertTrue(pasteboard.setData(payload, forType: richType))
        pasteboard.addTypes([refType])
        XCTAssertTrue(pasteboard.setData(ref, forType: refType))

        XCTAssertEqual(pasteboard.string(forType: .string), "hi")
        XCTAssertEqual(pasteboard.data(forType: richType), payload)
        XCTAssertEqual(pasteboard.data(forType: refType), ref)
        XCTAssertEqual(pasteboard.availableType(from: [richType, .string]), richType)

        XCTAssertFalse(pasteboard.setData(Data([1]), forType: PlatformPasteboardType("")))
        XCTAssertFalse(pasteboard.setData(Data([1]), forType: PlatformPasteboardType("bad\nname")))
        XCTAssertFalse(pasteboard.setData(Data([1]), forType: PlatformPasteboardType(String(repeating: "a", count: 256))))

        transport.setExternal([WindowsClipboardEntry(format: .unicodeText, data: WindowsClipboardCodec.encodeUnicodeText("other app"))])
        XCTAssertEqual(pasteboard.string(forType: .string), "other app")
        XCTAssertNil(pasteboard.data(forType: richType))
    }

    func testFileItemsStayWithOneClipboardCopy() throws {
        let file = try XCTUnwrap(URL(string: "file:///C:/Media/photo.jpg"))
        let files = [WindowsClipboardEntry(format: .dropFiles, data: try XCTUnwrap(WindowsClipboardCodec.encodeDropFiles([file])))]
        transport.setExternal([WindowsClipboardEntry(format: .unicodeText, data: WindowsClipboardCodec.encodeUnicodeText("caption"))])
        transport.duringRead = { _, _ in XCTFail("Text does not require file data") }
        XCTAssertEqual(pasteboard.pasteboardItems.first?.types, [.string])
        transport.duringDiscovery = { $0.setExternal(files) }
        XCTAssertTrue(pasteboard.pasteboardItems.isEmpty)
        transport.duringDiscovery = nil
        transport.duringRead = { board, _ in board.setExternal([]) }
        XCTAssertTrue(pasteboard.pasteboardItems.isEmpty)
        transport.duringRead = nil
        transport.setExternal(files)
        XCTAssertEqual(pasteboard.pasteboardItems.compactMap(\.fileURL), [file])
    }

    private let narrowHeader = Data([20] + Array(repeating: 0, count: 19))

    func testDropFilesEncodesDecodesAndFiltersDangerousPaths() throws {
        let localA = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/Report%201.pdf"))
        let localADuplicate = try XCTUnwrap(URL(string: "file:///c:/users/alice/report%201.pdf"))
        let localB = try XCTUnwrap(URL(string: "file:///D:/Media/%D0%A4%D0%BE%D1%82%D0%BE.png"))
        let unc = try XCTUnwrap(URL(string: "file://server/share/secret.txt"))
        let device = try XCTUnwrap(URL(string: "file:///C:/NUL.txt"))
        let stream = try XCTUnwrap(URL(string: "file:///C:/doc.pdf:hidden"))
        let driveRoot = try XCTUnwrap(URL(string: "file:///C:/"))

        XCTAssertTrue(pasteboard.writeFileURLs([localA, localADuplicate, unc, device, stream, driveRoot, localB]))
        XCTAssertEqual(pasteboard.filePaths, [
            "C:\\Users\\Alice\\Report 1.pdf",
            "\\\\server\\share\\secret.txt",
            "D:\\Media\\Фото.png",
        ])
        XCTAssertEqual(pasteboard.string(forType: .fileURL), "file:///C:/Users/Alice/Report%201.pdf")
        XCTAssertEqual(pasteboard.pasteboardItems.compactMap(\.fileURL), [localA, try XCTUnwrap(URL(string: "file:////server/share/secret.txt")), localB])
        XCTAssertTrue(pasteboard.types.contains(.fileNames))
        XCTAssertTrue(pasteboard.types.contains(.fileURL))

        let paths = ["\\\\.\\share\\x.exe", "C:\\CON", "C:\\a\\..\\b.txt", "C:\\Safe\\note.txt", "C:\\Safe\\note.txt:ads"]
        let ansiDrop = narrowHeader + Data((paths.joined(separator: "\0") + "\0\0").utf8)
        transport.setExternal([WindowsClipboardEntry(format: .dropFiles, data: ansiDrop)])
        XCTAssertEqual(pasteboard.filePaths, ["C:\\Safe\\note.txt"])

        XCTAssertFalse(pasteboard.writeFileURLs([device, driveRoot]))
        XCTAssertNil(pasteboard.filePaths)
    }

    func testFilesOnASharePassTheChecksOfLocalFiles() throws {
        let taken = [#"\\server\share\東京 1.txt"#, #"\\server\C$\docs\a.txt"#, "\\\\server\\share\\\u{301}b"]
        let refused = [#"\\server\share"#, #"\\server\share\"#, #"\\server\share\\a"#, #"\\server\share\NUL.txt"#, #"\\server\share\a.txt:hidden"#,
                       #"\\server\share\a."#, #"\\server\share\a "#, #"\\server\share\..\a"#, #"\\server\share\a*"#, "\\\\server\\share\\a\u{7f}",
                       #"\\server\PIPE\a"#, #"\\server\mailslot\a"#, #"\\.\share\a"#, #"\\?\share\a\b"#, #"\\\share\a\b"#]
        var drop = narrowHeader
        drop[16] = 1
        for path in refused + taken + [#"\\SERVER\c$\DOCS\a.txt"#, #"\\?\UNC\server\c$\docs\A.txt"#] {
            drop.append(WindowsClipboardCodec.encodeUnicodeText(path))
        }
        transport.setExternal([WindowsClipboardEntry(format: .dropFiles, data: drop + Data(count: 2))])
        XCTAssertEqual(pasteboard.filePaths?.map { Array($0.utf16) }, taken.map { Array($0.utf16) })
        let urls = pasteboard.pasteboardItems.compactMap(\.fileURL)
        XCTAssertEqual(urls.map(\.absoluteString), ["file:////server/share/%E6%9D%B1%E4%BA%AC%201.txt", "file:////server/C$/docs/a.txt", "file:////server/share/%CC%81b"])
        for path in refused {
            var parts = URLComponents()
            parts.scheme = "file"
            parts.host = ""
            parts.path = path.replacingOccurrences(of: "\\", with: "/", options: .literal)
            XCTAssertNil(parts.url.flatMap { WindowsClipboardCodec.encodeDropFiles([$0]) }, path)
        }
        XCTAssertTrue(pasteboard.writeFileURLs(urls))
        XCTAssertEqual(pasteboard.pasteboardItems.compactMap(\.fileURL), urls)
    }

    func testFilesWhoseNamesDifferOnlyInUnicodeFormStayApart() throws {
        let urls = try ["file:///C:/docs/%C3%A9.txt", "file:///C:/docs/e%CC%81.txt", "file:///C:/docs/E%CC%81.txt", "file:///C:/%CC%81"]
            .map { try XCTUnwrap(URL(string: $0)) }
        let expected = ["C:\\docs\\\u{E9}.txt", "C:\\docs\\e\u{301}.txt", "C:\\\u{301}"].map { Array($0.utf16) }
        XCTAssertTrue(pasteboard.writeFileURLs(urls))
        XCTAssertEqual(transport.read(.dropFiles)?.count, 20 + expected.reduce(2) { $0 + $1.count * 2 + 2 })
        XCTAssertEqual(pasteboard.filePaths?.map { Array($0.utf16) }, expected)
        XCTAssertEqual(pasteboard.pasteboardItems.compactMap(\.fileURL?.absoluteString), [0, 1, 3].map { urls[$0].absoluteString })

        let narrow = narrowHeader + Data("C:\\docs\\\u{E9}.txt\0C:\\docs\\e\u{301}.txt\0C:\\DOCS\\\u{C9}.txt\0\0".utf8)
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(narrow).map { Array($0.utf16) }, Array(expected.prefix(2)))
    }

    #if os(Windows)
    func testLegacyDropFiles() {
        var data = narrowHeader + Data([67, 58, 92, 0xEE, 0xF2, 0xF7, 0xB8, 0xF2, 0])
        data.append(contentsOf: "C:\\ОТЧЁТ\0D:\\plain\0C:\\unfinished".utf8)
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(data, codePage: 1251), [#"C:\отчёт"#, #"D:\plain"#])
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(data, codePage: 65001), [#"C:\ОТЧЁТ"#, #"D:\plain"#])
        let dbcs = narrowHeader + Data([67, 58, 92, 0x95, 0, 67, 58, 92, 0x95, 0x5c, 0])
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(dbcs, codePage: 932), [#"C:\表"#])
        let latin = narrowHeader + Data([67, 58, 92, 0xe9, 0, 67, 58, 92, 0xe9, 58, 97, 0])
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(latin, codePage: 1252), [#"C:\é"#])
    }
    #endif

    func testDropFilesRequiresCompleteHeaderAndTerminatedPaths() {
        var data = narrowHeader
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(data.dropLast()), [])
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(data), [])
        data.append(contentsOf: "C:\\a\0D:\\b".utf8)
        XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(data), ["C:\\a"])
        for offset in [19, data.count, data.count + 1] {
            data[0] = UInt8(offset)
            XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(data), [])
        }
        var wide = narrowHeader
        wide[16] = 1
        wide.append(WindowsClipboardCodec.encodeUnicodeText("C:\\a"))
        wide.append(WindowsClipboardCodec.encodeUnicodeText("D:\\b"))
        for missing in 1...3 {
            XCTAssertEqual(WindowsClipboardCodec.decodeDropFiles(wide.dropLast(missing)), ["C:\\a"])
        }
    }

    func testDisplayP3ImagesAreCopiedAsSRGBInBothFormats() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([70, 130, 196, 255, 36, 72, 108, 144]), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: pixels))
        XCTAssertTrue(pasteboard.copyImage(image))
        let expected = PlatformPixels(premultipliedRGBA: Data([44, 132, 202, 255, 18, 73, 111, 144]))
        XCTAssertEqual(transport.read(.png), PlatformPNG.encode(width: 2, height: 1, pixels: expected))
        XCTAssertEqual(transport.read(.dib), WindowsClipboardCodec.encodeDIB(width: 2, height: 1, premultipliedRGBA: expected.premultipliedRGBA))
    }

    func testCopyImageAndWriteFileURLsWithImage() throws {
        let pixels = PlatformPixels(premultipliedRGBA: Data([
            255, 0, 0, 255,
            0, 128, 0, 128,
            0, 0, 255, 255,
            255, 255, 255, 255,
        ]))
        let image = try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: pixels))
        XCTAssertTrue(pasteboard.copyImage(image))
        XCTAssertTrue(pasteboard.canReadImage)
        XCTAssertEqual(pasteboard.availableType(from: [.png, .string]), .png)

        let png = try XCTUnwrap(pasteboard.data(forType: .png))
        XCTAssertTrue(png.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        let dib = try XCTUnwrap(transport.read(.dib))
        XCTAssertEqual(dib.count, 40 + 2 * 2 * 4)

        let file = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/photo.png"))
        XCTAssertTrue(pasteboard.write(fileURLs: [file], images: [image]))
        XCTAssertEqual(pasteboard.filePaths, ["C:\\Users\\Alice\\photo.png"])
        XCTAssertTrue(pasteboard.canReadImage)
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertEqual(pasteboard.pasteboardItems.first?.fileURL, file)
    }

    func testOversizedClipboardImagesLeaveThePreviousCopyIntactWithoutReadingPixels() throws {
        final class Storage: PlatformImageStorage {
            var reads = 0
            func pixels() -> PlatformPixels? {
                reads += 1
                return nil
            }
        }

        let storage = Storage()
        let image = PlatformImage(width: 4096, height: 4097, storage: storage)
        XCTAssertTrue(pasteboard.copy("previous"))
        let count = pasteboard.changeCount
        XCTAssertFalse(pasteboard.copyImage(image))
        XCTAssertFalse(pasteboard.copyImage(PlatformImage(width: 8192, height: 8192, storage: storage)))
        XCTAssertFalse(pasteboard.write(fileURLs: [], images: [image]))
        XCTAssertEqual(pasteboard.changeCount, count)
        XCTAssertEqual(pasteboard.string(forType: .string), "previous")

        let file = try XCTUnwrap(URL(string: "file:///C:/example.png"))
        XCTAssertTrue(pasteboard.write(fileURLs: [file], images: [image]))
        XCTAssertEqual(transport.availableFormats(), [.dropFiles])
        XCTAssertEqual(storage.reads, 0)
        XCTAssertFalse(pasteboard.copyImage(PlatformImage(width: 4096, height: 4096, storage: storage)))
        XCTAssertGreaterThan(storage.reads, 0)
    }

    func testLongPicturesAreCopiedInBothFormatsAndTooLargeOnesStillAsPNG() throws {
        let file = try XCTUnwrap(URL(string: "file:///C:/example.png"))
        let sizes: [(Int, Int, [WindowsClipboardFormat])] = [(8193, 2, [.png, .dib]), (2, 8193, [.png, .dib]), (32_769, 1, [.png])]
        for (width, height, formats) in sizes {
            let pixels = PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: width * height * 4))
            let image = try XCTUnwrap(PlatformImage(width: width, height: height, pixels: pixels))
            XCTAssertTrue(pasteboard.write(fileURLs: [file], images: [image]))
            XCTAssertEqual(transport.availableFormats(), [.dropFiles] + formats)
            XCTAssertTrue(pasteboard.copyImage(image))
            XCTAssertEqual(transport.availableFormats(), formats)
            XCTAssertEqual(pasteboard.data(forType: .png), PlatformPNG.encode(width: width, height: height, pixels: pixels, compressed: formats == [.png]))
        }
    }

    func testDIBWritesBottomUpBGRAFromSlicedPixels() throws {
        let bytes = Data([
            222, 173, 190,
            255, 42, 10, 255, 32, 64, 128, 128,
            6, 5, 4, 0, 1, 0, 1, 1,
            239,
        ])
        let pixels = bytes.dropFirst(3).dropLast()
        let dib = try XCTUnwrap(WindowsClipboardCodec.encodeDIB(width: 2, height: 2, premultipliedRGBA: pixels))
        var expected = makeDIBHeader(size: 40, width: 2, height: 2, bitCount: 32, compression: 0)
        expected.replaceSubrange(20..<24, with: littleEndianBytes(16))
        expected.append(contentsOf: [
            0, 0, 0, 0, 255, 0, 255, 1,
            10, 42, 255, 255, 255, 128, 64, 128,
        ])
        XCTAssertEqual(dib, expected)
        XCTAssertNil(WindowsClipboardCodec.encodeDIB(width: 2, height: 2, premultipliedRGBA: pixels.dropLast()))
    }

    func testDIBKeepsRowsInOrderAcrossBatches() throws {
        let width = 255
        let height = 65
        var pixels = Data([0xFF])
        var expected = Data()
        for row in 0 ..< height {
            for column in 0 ..< width {
                pixels.append(contentsOf: [UInt8(row), 30, UInt8(column), 255])
                expected.append(contentsOf: [UInt8(column), 30, UInt8(height - 1 - row), 255])
            }
        }
        let dib = try XCTUnwrap(WindowsClipboardCodec.encodeDIB(width: width, height: height, premultipliedRGBA: pixels.dropFirst()))
        XCTAssertEqual(dib.dropFirst(40), expected)
    }

    func testDecodes24Bit32BitOpaqueAndBitfieldsDIBToPNG() throws {
        let dib24 = makeDIBHeader(size: 40, width: 1, height: 2, bitCount: 24, compression: 0, pixels: [0, 0, 255, 0, 255, 0, 0, 0])
        transport.setExternal([WindowsClipboardEntry(format: .dib, data: dib24)])
        XCTAssertTrue(pasteboard.canReadImage)
        XCTAssertEqual(pasteboard.types, [.png])
        let png24 = try XCTUnwrap(pasteboard.data(forType: .png))
        XCTAssertTrue(png24.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

        transport.duringRead = { board, _ in board.setExternal([]) }
        let first = try XCTUnwrap(pasteboard.deferredPNG())
        transport.duringRead = nil
        let dib32BGRX = makeDIBHeader(size: 40, width: 2, height: -1, bitCount: 32, compression: 0, pixels: [10, 20, 30, 0, 40, 50, 60, 0])
        let pngBGRX = try XCTUnwrap(WindowsClipboardCodec.decodeDIBToPNG(dib32BGRX))
        XCTAssertEqual(
            pngBGRX,
            PlatformPNG.encode(width: 2, height: 1, premultipliedRGBA: [30, 20, 10, 255, 60, 50, 40, 255])
        )

        let dibV5 = makeDIBHeader(size: 124, width: 1, height: -1, bitCount: 32, compression: 3,
                                  masks: [0xff, 0xff00, 0xff0000, 0xff000000], pixels: [200, 100, 50, 255])
        transport.setExternal([WindowsClipboardEntry(format: .dibV5, data: dibV5)])
        XCTAssertEqual(first(), png24)
        XCTAssertEqual(try XCTUnwrap(pasteboard.deferredPNG())(), pasteboard.data(forType: .png))
        XCTAssertEqual(
            pasteboard.data(forType: .png),
            PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [200, 100, 50, 255])
        )

        for (width, height, count) in [(100, 100, 4), (20_000, 20_000, 4), (4096, 4097, 0)] {
            let header = makeDIBHeader(size: 40, width: Int32(width), height: Int32(height), bitCount: 32, compression: 0)
            XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(header + Data(count: count)))
        }

        let badMasks = makeDIBHeader(size: 56, width: 1, height: 1, bitCount: 32, compression: 3,
                                     masks: [0xff0000, 0xff0000, 0xff], pixels: [0, 0, 0, 255])
        XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(badMasks))
        let plain = WindowsClipboardEntry(format: .dib, data: dib24)
        for (offered, expected) in [(dibV5, pasteboard.data(forType: .png)), (badMasks, png24)] {
            transport.setExternal([plain, .init(format: .dibV5, data: offered)])
            var reads: [WindowsClipboardFormat] = []
            transport.duringRead = { _, format in reads.append(format) }
            let convert = try XCTUnwrap(pasteboard.deferredPNG())
            XCTAssertEqual(reads, offered == dibV5 ? [.dibV5] : [.dibV5, .dib])
            transport.setExternal([])
            XCTAssertEqual(convert(), expected)
        }
        transport.setExternal([.init(format: .dibV5, data: badMasks), plain])
        transport.duringRead = { board, _ in board.setExternal([plain]) }
        XCTAssertNil(try XCTUnwrap(pasteboard.deferredPNG())())
        transport.setExternal([plain, .init(format: .png, data: png24)])
        XCTAssertNil(pasteboard.deferredPNG())
    }

    func testWideAndLongScreenshotsArePastedButNoStripThatTheDecoderRefuses() {
        for (width, height, isPasted) in [(8_560, 4, true), (4, -12_000, true), (32_768, 1, true), (1, 32_768, true),
                                          (32_769, 1, false), (1, -32_769, false), (1 << 24, 1, false), (1, 1 << 24, false)] {
            for bitCount in [24, 32] {
                var dib = makeDIBHeader(size: 40, width: Int32(width), height: Int32(height), bitCount: UInt16(bitCount), compression: 0)
                dib.append(Data(repeating: 255, count: (width * bitCount + 31) / 32 * 4 * abs(height)))
                transport.setExternal([WindowsClipboardEntry(format: .dib, data: dib)])
                let white = isPasted ? [UInt8](repeating: 255, count: width * abs(height) * 4) : []
                XCTAssertEqual(pasteboard.data(forType: .png), PlatformPNG.encode(width: width, height: abs(height), premultipliedRGBA: white), "\(width) x \(height)")
            }
        }
    }

    func testABitmapOverTheLimitIsHalved() {
        let white = Data(repeating: 255, count: 4_097 * 4_096 * 4)
        transport.setExternal([WindowsClipboardEntry(format: .dib, data: makeDIBHeader(size: 40, width: 4_097, height: 4_096, bitCount: 32, compression: 0) + white)])
        XCTAssertEqual(pasteboard.data(forType: .png), PlatformPNG.encode(width: 2_048, height: 2_048, premultipliedRGBA: [UInt8](white.prefix(1 << 24))))
        let dib = makeDIBHeader(size: 40, width: 3, height: -2, bitCount: 32, compression: 0, pixels: [10, 20, 30, 0, 20, 30, 40, 0, 1, 1, 1, 0, 30, 40, 50, 0, 41, 50, 60, 0, 1, 1, 1, 0])
        XCTAssertEqual(WindowsClipboardCodec.decodeDIBToPNG(dib, maximumPixels: 6), WindowsClipboardCodec.decodeDIBToPNG(dib))
        XCTAssertEqual(WindowsClipboardCodec.decodeDIBToPNG(dib, maximumPixels: 5),
                       PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [45, 35, 25, 255]))
        XCTAssertNotNil(WindowsClipboardCodec.decodeDIBToPNG(dib + Data(count: (128 << 20) - dib.count)))
        XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(dib + Data(count: (128 << 20) - dib.count + 1)))
    }

    func testMalformedDIBHeadersAndPixels() {
        let dib = makeDIBHeader(size: 40, width: 1, height: 1, bitCount: 32, compression: 0, pixels: [1, 2, 3, 255])
        XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(dib.prefix(39)))
        XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(dib.dropLast()))
        for (offset, value) in [(0, 41), (0, 124), (4, 0), (8, 0), (8, 0x8000_0000),
                                (4, 8193), (12, 0x0020_0002), (12, 0x0010_0001), (16, 1), (32, 257)] {
            var bad = dib
            bad.replaceSubrange(offset..<offset + 4, with: littleEndianBytes(UInt32(value)))
            XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(bad), "offset \(offset), value \(value)")
        }
    }

    func testAlphaBitfieldsRequireFourCompleteDisjointContiguousMasks() {
        var dib = makeDIBHeader(size: 40, width: 1, height: 1, bitCount: 32, compression: 6,
                                masks: [0xff, 0xff00, 0xff0000, 0xff000000], pixels: [200, 100, 50, 128])
        XCTAssertEqual(WindowsClipboardCodec.decodeDIBToPNG(dib),
                       PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [100, 50, 25, 128]))
        XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(dib.prefix(55)))
        XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(dib.dropLast()))
        for (index, value) in [(40, 0), (40, 5), (52, 1), (55, 0), (55, 5), (14, 24)] {
            var bad = dib
            bad[index] = UInt8(value)
            XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(bad))
        }
        dib[16] = 3
        XCTAssertNil(WindowsClipboardCodec.decodeDIBToPNG(dib.prefix(51)))
    }

    func testReplacingAndReaddingFormatsPreservesCommittedOrder() {
        XCTAssertTrue(pasteboard.copy("first"))
        XCTAssertTrue(pasteboard.setData(Data([1]), forType: .rtf))
        XCTAssertTrue(pasteboard.setString("second", forType: .string))
        XCTAssertEqual(transport.availableFormats(), [.unicodeText, .rtf])
        transport.acceptWrites = false
        XCTAssertFalse(pasteboard.setString("blocked", forType: .string))
        transport.acceptWrites = true
        XCTAssertTrue(pasteboard.setData(nil, forType: .rtf))
        XCTAssertEqual(transport.availableFormats(), [.unicodeText])
        XCTAssertEqual(pasteboard.string(forType: .string), "second")
        XCTAssertTrue(pasteboard.setData(Data([2]), forType: .png))
        XCTAssertTrue(pasteboard.setData(Data([3]), forType: .rtf))
        XCTAssertEqual(transport.availableFormats(), [.unicodeText, .png, .rtf])
    }

    func testURLFormatAndWriteFailureHandling() {
        XCTAssertTrue(pasteboard.setString("https://telegram.org/apps", forType: .url))
        XCTAssertEqual(pasteboard.string(forType: .url), "https://telegram.org/apps")

        for invalid in ["javascript:alert(1)", "ms-msdt:/id", "https://example.org/a b"] {
            XCTAssertFalse(pasteboard.setString(invalid, forType: .url))
        }
        transport.acceptWrites = false
        XCTAssertFalse(pasteboard.setString("blocked", forType: .string))
        XCTAssertEqual(pasteboard.string(forType: .url), "https://telegram.org/apps")
        XCTAssertNil(pasteboard.string(forType: .string))
    }

    func testRTFJPEG40ByteBitfieldsAddConcealedAndNilRemoval() throws {
        let rtf = #"{\rtf1\ansi Hello}"#
        XCTAssertTrue(pasteboard.copy("Hello"))
        XCTAssertTrue(pasteboard.setString(rtf, forType: .rtf))
        XCTAssertEqual(pasteboard.string(forType: .rtf), rtf)

        pasteboard.addTypes([.concealed])
        XCTAssertEqual(transport.read(.canIncludeInHistory), Data([0, 0, 0, 0]))
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello")

        XCTAssertTrue(pasteboard.setData(nil, forType: .rtf))
        XCTAssertNil(pasteboard.string(forType: .rtf))
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello")

        let jpegType = PlatformPasteboardType("public.jpeg")
        let jpegBytes = Data([0xFF, 0xD8, 0xFF, 0xE0])
        transport.setExternal([WindowsClipboardEntry(format: .jpegMIME, data: jpegBytes)])
        XCTAssertTrue(pasteboard.canReadImage)
        XCTAssertEqual(pasteboard.data(forType: jpegType), jpegBytes)

        let translucent = Data([255, 0, 0, 255, 0, 128, 0, 128])
        let dib = try XCTUnwrap(WindowsClipboardCodec.encodeDIB(width: 2, height: 1, premultipliedRGBA: translucent))
        let roundTripped = try XCTUnwrap(WindowsClipboardCodec.decodeDIBToPNG(dib))
        XCTAssertEqual(roundTripped, PlatformPNG.encode(width: 2, height: 1, premultipliedRGBA: Array(translucent)))

        let dib40Bitfields = makeDIBHeader(size: 40, width: 1, height: -1, bitCount: 32, compression: 3,
                                           masks: [0xff0000, 0xff00, 0xff], pixels: [10, 20, 30, 0])
        XCTAssertEqual(
            WindowsClipboardCodec.decodeDIBToPNG(dib40Bitfields),
            PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [30, 20, 10, 255])
        )
    }

    private func makeDIBHeader(size: Int, width: Int32, height: Int32, bitCount: UInt16, compression: UInt32,
                               masks: [UInt32] = [], pixels: [UInt8] = []) -> Data {
        let words: [UInt32] = [UInt32(size), UInt32(bitPattern: width), UInt32(bitPattern: height),
                               1 | UInt32(bitCount) << 16, compression, 0, 0, 0, 0, 0] + masks
        let prefix = Data(words.flatMap(littleEndianBytes))
        return prefix + Data(count: max(0, size - prefix.count)) + Data(pixels)
    }

    private func littleEndianBytes(_ value: UInt32) -> [UInt8] {
        [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: value >> $0) }
    }
}

private final class FakeClipboardTransport: WindowsClipboardTransport {
    private var entries: [WindowsClipboardEntry] = []
    private(set) var sequenceNumber: UInt32 = 1
    var acceptWrites = true
    var refused: WindowsClipboardFormat?
    var duringDiscovery: ((FakeClipboardTransport) -> Void)?
    var duringRead: ((FakeClipboardTransport, WindowsClipboardFormat) -> Void)?
    var beforeWrite: ((FakeClipboardTransport) -> Void)?

    func availableFormats() -> [WindowsClipboardFormat] {
        defer { duringDiscovery?(self) }
        return entries.map(\.format)
    }

    func read(_ format: WindowsClipboardFormat) -> Data? {
        defer { duringRead?(self, format) }
        return entries.first { $0.format == format }?.data
    }

    func write(_ entries: [WindowsClipboardEntry], expecting sequence: UInt32?) -> Bool {
        beforeWrite?(self)
        guard acceptWrites, !entries.contains(where: { $0.format == refused }), sequence == nil || sequence == sequenceNumber else { return false }
        self.entries = entries
        sequenceNumber &+= 1
        return true
    }

    func setExternal(_ entries: [WindowsClipboardEntry]) {
        self.entries = entries
        sequenceNumber &+= 1
    }
}

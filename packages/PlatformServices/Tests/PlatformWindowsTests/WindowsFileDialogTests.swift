import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFileDialogTests: XCTestCase {
    func testUnicodeFolderSelectionsRoundTripThroughInitialDirectory() throws {
        let folders = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, allowsMultipleSelection: true), host: .modal)
        let paths = ["C:\\\u{301}album", "D:\\photos\\\u{FE0F}2026", "\\\\server\\\u{301}share\\#100%", "\\\\server\\share\\\u{308}folder"]
        let urls = try XCTUnwrap(WindowsFileDialogResponse.chosen(paths).files(for: folders).value)
        XCTAssertEqual(urls.count, paths.count)
        for (path, url) in zip(paths, urls) {
            XCTAssertTrue(url.hasDirectoryPath)
            XCTAssertFalse(url.absoluteString.contains("%5C"))
            let reopened = WindowsFileDialogRequest(save: PlatformSavePanelRequest(directoryURL: url), host: .modal)
            XCTAssertEqual(reopened.initialDirectory.map { Array($0.utf16) }, Array(path.utf16))
        }
    }

    func testExtendedUnicodeSelectionsPreserveShareAndFileBoundaries() throws {
        let request = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let paths = ["\\\\?\\UNC\\server\\\u{301}share\\a%2F.txt", "\\\\?\\D:\\\u{308}file.txt"]
        let urls = try XCTUnwrap(WindowsFileDialogResponse.chosen(paths).files(for: request).value)
        XCTAssertEqual(urls.map(\.absoluteString), ["file:////server/%CC%81share/a%252F.txt", "file:///D:/%CC%88file.txt"])
        for invalid in ["\\\\server\\\u{301}share\\bad\0", "\\\\server\\\\\u{301}file", "\\\\.\\\u{301}share\\file"] {
            XCTAssertNil(WindowsFileDialogResponse.chosen(paths + [invalid]).files(for: request).value)
        }
    }

    func testAFileOnAShareAndALongPathKeepEveryPart() throws {
        let open = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .modal), save = WindowsFileDialogRequest(save: PlatformSavePanelRequest(), host: .modal)
        let long = Array(repeating: "folder", count: 50).joined(separator: "/") + "/daily.txt"
        for path in ["//fileserver/team/daily.txt", "//otherhost/team/daily.txt", "//fileserver/team/" + long, "/C:/" + long] {
            let chosen = WindowsFileDialogResponse.chosen([String(path.dropFirst(path.hasPrefix("//") ? 0 : 1)).replacingOccurrences(of: "/", with: "\\")])
            for url in try [XCTUnwrap(chosen.files(for: open).value?.first), XCTUnwrap(chosen.file(for: save).value)] {
                XCTAssertEqual(url.absoluteString, "file://" + path)
                XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.path, path)
            }
        }
    }

    func testSaveNameFitsWindowsFileComponent() {
        func suggestion(_ name: String, _ types: [String]? = nil) -> String? {
            WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: name, allowedFileExtensions: types), host: .modal).fileName
        }
        let stem = String(repeating: "😀", count: 125)
        XCTAssertEqual(suggestion(stem + "a.PNG", ["png"]), stem + "a.PNG")
        XCTAssertEqual(suggestion(stem + "😀b", ["png"]), stem + ".png")
        XCTAssertEqual(suggestion(stem + "a    long"), stem + "a")
        XCTAssertEqual(suggestion(stem + "ab👨‍👩‍👧‍👦.zip"), stem + "a.zip")
        XCTAssertEqual(suggestion(stem + "long.\u{301}txt"), stem + ".\u{301}txt")
        let suffix = String(repeating: "x", count: 251)
        XCTAssertNil(suggestion("CONtent." + suffix))
        XCTAssertNil(suggestion("a." + suffix + "xxx"))
    }

    func testOpenAndSaveOptionsMatchWin32Flags() {
        let openSingle = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .modal)
        XCTAssertEqual(openSingle.mode, .open)
        XCTAssertEqual(openSingle.options, [.forceFileSystem, .noChangeDir, .pathMustExist, .fileMustExist])
        XCTAssertEqual(openSingle.options.rawValue, 0x0000_1848)

        let openMulti = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        XCTAssertTrue(openMulti.options.contains(.allowMultiSelect))
        XCTAssertFalse(openMulti.options.contains(.pickFolders))

        let folder = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, allowedFileExtensions: ["png"]), host: .modal)
        XCTAssertTrue(folder.options.contains(.pickFolders))
        XCTAssertEqual(folder.filters, [])

        let mixed = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(canChooseFiles: true, canChooseDirectories: true, allowedFileExtensions: ["png"]), host: .modal)
        XCTAssertFalse(mixed.options.contains(.pickFolders))
        XCTAssertEqual(mixed.filters, [WindowsFileFilter(name: "*.png", pattern: "*.png")])

        let savePlain = WindowsFileDialogRequest(save: PlatformSavePanelRequest(), host: .modal)
        XCTAssertEqual(savePlain.mode, .save)
        XCTAssertEqual(savePlain.options, [.forceFileSystem, .noChangeDir, .overwritePrompt, .pathMustExist])
        XCTAssertNil(savePlain.defaultExtension)

        let saveTyped = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: "theme", allowedFileExtensions: ["tgskin"]), host: .modal)
        XCTAssertTrue(saveTyped.options.contains(.strictFileTypes))
        XCTAssertEqual(saveTyped.defaultExtension, "tgskin")
        XCTAssertEqual(saveTyped.fileName, "theme.tgskin")
    }

    func testOwnerWindowLabelsAndInitialDirectories() throws {
        let window = FakeWindow(windowHandle: 0x0001_0203)
        let zeroWindow = FakeWindow(windowHandle: 0)
        XCTAssertEqual(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .sheet(window: window)).ownerWindowHandle, 0x0001_0203)
        XCTAssertNil(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .sheet(window: zeroWindow)).ownerWindowHandle)
        XCTAssertNil(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .sheet(window: FakeObject())).ownerWindowHandle)
        XCTAssertNil(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .floating).ownerWindowHandle)

        let dir = try XCTUnwrap(URL(string: "file:///C:/Users/Alice/Downloads/"))
        let unc = try XCTUnwrap(URL(string: "file://fileserver/share/Folder/"))
        let driveRoot = try XCTUnwrap(URL(string: "file:///C:/"))
        let remote = try XCTUnwrap(URL(string: "https://example.org/files"))
        let posix = URL(fileURLWithPath: "/home/alice/files", isDirectory: true)

        let labelled = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: dir, message: "Select file", prompt: "Save & Close"), host: .modal)
        XCTAssertEqual(labelled.title, "Select file")
        XCTAssertEqual(labelled.okButtonLabel, "Save && Close")
        XCTAssertEqual(labelled.initialDirectory, "C:\\Users\\Alice\\Downloads")

        XCTAssertEqual(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: unc), host: .modal).initialDirectory, "\\\\fileserver\\share\\Folder")
        XCTAssertEqual(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: driveRoot), host: .modal).initialDirectory, "C:\\")
        XCTAssertNil(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: remote), host: .modal).initialDirectory)
        XCTAssertNil(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: posix), host: .modal).initialDirectory)
        XCTAssertNil(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(message: "", prompt: "a\0b"), host: .modal).title)
        XCTAssertNil(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(message: "", prompt: "a\0b"), host: .modal).okButtonLabel)
    }

    func testLocalhostDriveDirectoriesAndShares() throws {
        let local = try XCTUnwrap(URL(string: "file://LOCALHOST/C:/My%20Files/"))
        let root = try XCTUnwrap(URL(string: "file://localhost/D:/"))
        let share = try XCTUnwrap(URL(string: "file://localhost/share/folder/"))
        XCTAssertEqual(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: local), host: .modal).initialDirectory, "C:\\My Files")
        XCTAssertEqual(WindowsFileDialogRequest(save: PlatformSavePanelRequest(directoryURL: root), host: .modal).initialDirectory, "D:\\")
        XCTAssertEqual(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: share), host: .modal).initialDirectory, "\\\\localhost\\share\\folder")
    }

    func testInitialDirectoryDoesNotDropCredentialsOrPort() throws {
        for value in ["file://user@localhost/C:/test", "file://server:8080/share/folder"] {
            let url = try XCTUnwrap(URL(string: value))
            let request = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(directoryURL: url), host: .modal)
            XCTAssertNil(request.initialDirectory)
        }
    }

    func testFiltersNormalizeExtensionsAndContentTypes() {
        let exts = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowedFileExtensions: [".png", "JPG", "png", "*.bad", "", "mp4"]), host: .modal)
        XCTAssertEqual(exts.filters, [WindowsFileFilter(name: "*.png, *.JPG, *.mp4", pattern: "*.png;*.JPG;*.mp4")])

        XCTAssertEqual(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowedFileExtensions: []), host: .modal).filters, [])
        XCTAssertEqual(WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowedFileExtensions: ["..", "a;b", "a/b"]), host: .modal).filters, [])

        let media = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowedContentTypeIdentifiers: ["public.image", "public.movie"]), host: .modal)
        XCTAssertEqual(media.filters.count, 1)
        XCTAssertEqual(media.filters[0].name, "Images, Videos")
        XCTAssertTrue(media.filters[0].pattern.contains("*.png"))
        XCTAssertTrue(media.filters[0].pattern.contains("*.mp4"))

        let unknown = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowedContentTypeIdentifiers: ["public.image", "org.example.unknown"]), host: .modal)
        XCTAssertEqual(unknown.filters, [])
    }

    func testMediaFiltersIncludeAliasesOnlyInTheirOwnFamily() throws {
        func patterns(_ types: [String], extensions: [String]? = nil) throws -> [Substring] {
            let request = PlatformOpenPanelRequest(allowedFileExtensions: extensions, allowedContentTypeIdentifiers: types)
            return try XCTUnwrap(WindowsFileDialogRequest(open: request, host: .modal).filters.first).pattern.split(separator: ";")
        }

        let images = try patterns(["public.image"])
        let movies = try patterns(["public.movie"])
        for pattern: Substring in ["*.heif", "*.heic", "*.ico", "*.psd", "*.svg"] {
            XCTAssertTrue(images.contains(pattern), String(pattern))
            XCTAssertFalse(movies.contains(pattern))
        }
        XCTAssertTrue(movies.contains("*.qt"))
        XCTAssertFalse(images.contains("*.qt"))
        XCTAssertEqual(try patterns(["public.image", "public.movie", "public.image"]), images + movies)
        XCTAssertEqual(try patterns(["public.image"], extensions: ["png"]), ["*.png"])
    }

    func testExtensionStartingWithCombiningMarkKeepsOneSeparator() {
        let extensions = [".\u{301}txt", "\u{301}txt"]
        let save = WindowsFileDialogRequest(save: PlatformSavePanelRequest(
            nameFieldStringValue: "note", allowedFileExtensions: extensions
        ), host: .modal)
        XCTAssertEqual(save.defaultExtension, "\u{301}txt")
        XCTAssertEqual(save.fileName, "note.\u{301}txt")
        XCTAssertEqual(save.filters.map(\.pattern), ["*.\u{301}txt"])
    }

    func testARenamedFileKeepsTheTypeOfTheSuggestedName() {
        let cases: [(String, [String]?, String?)] = [
            ("photo.jpg", nil, "jpg"), ("Отчёт №1.DOCX", nil, "DOCX"), ("a.tar.gz", nil, "gz"), ("data.fozz", nil, "fozz"),
            (String(repeating: "я", count: 300) + ".mp4", nil, "mp4"), ("photo.jpg", ["png"], "png"),
            ("Makefile", nil, nil), (".gitignore", nil, nil), ("name.", nil, nil), ("Report v1.2 final", nil, nil), ("", nil, nil)
        ]
        for (name, extensions, expected) in cases {
            let save = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: name, allowedFileExtensions: extensions), host: .modal)
            XCTAssertEqual(save.defaultExtension, expected, name)
            XCTAssertEqual(save.filters.isEmpty, extensions == nil, name)
        }
    }

    func testTrailingDotsInExtensionsCannotReappearInSaveNames() {
        let extensions = [".zip.", "tar.gz", "txt.."]
        let save = WindowsFileDialogRequest(save: PlatformSavePanelRequest(
            nameFieldStringValue: "archive.", allowedFileExtensions: extensions
        ), host: .modal)
        XCTAssertEqual(save.defaultExtension, "tar.gz")
        XCTAssertEqual(save.fileName, "archive.tar.gz")
        XCTAssertEqual(save.filters.map(\.pattern), ["*.tar.gz"])
        let open = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(
            allowedFileExtensions: extensions
        ), host: .modal)
        XCTAssertEqual(open.filters, save.filters)
    }

    func testSaveFileNameSanitizesWindowsRestrictions() {
        let cases: [(String, [String]?, String?)] = [
            ("", ["txt"], nil),
            ("   ...  ", ["txt"], nil),
            ("report", ["txt"], "report.txt"),
            ("report.TXT", ["txt"], "report.TXT"),
            ("a<b>c:d\"e/f\\g|h?i*j", ["txt"], "a_b_c_d_e_f_g_h_i_j.txt"),
            ("Theme *️⃣1️⃣.tgskin", ["tgskin"], "Theme _1️⃣.tgskin"),
            ("name. . ", ["png"], "name.png"),
            ("CON", ["txt"], "_CON.txt"),
            ("con.txt", ["txt"], "_con.txt"),
            ("lpt9.backup.log", nil, "_lpt9.backup.log"),
            ("COM¹", ["tgskin"], "_COM¹.tgskin"),
            ("com².txt", ["txt"], "_com².txt"),
            ("LpT³.backup.log", nil, "_LpT³.backup.log"),
            ("nul  .txt", ["txt"], "_nul  .txt"),
            ("AUX.\u{0301}log", nil, "_AUX.\u{0301}log"),
            ("conin$", nil, "_conin$"),
            ("CONOUT$", nil, "_CONOUT$"),
            ("COM10", ["txt"], "COM10.txt"),
            ("LPT⁴.txt", nil, "LPT⁴.txt"),
            (" COM1.txt", nil, " COM1.txt"),
            ("my.COM¹.txt", nil, "my.COM¹.txt"),
            ("console", ["txt"], "console.txt"),
            ("Отчёт №1", ["pdf"], "Отчёт №1.pdf"),
            ("a\u{07}b", nil, "a_b"),
        ]
        for (input, extensions, expected) in cases {
            let request = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: input, allowedFileExtensions: extensions), host: .modal)
            XCTAssertEqual(request.fileName, expected, input)
        }
    }

    func testADisguisedNameShowsItsRealExtension() {
        for (received, extensions, expected) in [("photo_\u{202E}gnp.js", nil, "photo__gnp.js"), ("\u{2066}invoice\u{2069}\u{202E}fdp.exe. ", nil, "_invoice__fdp.exe"), ("photo\u{202E}gnp", ["js"], "photo_gnp.js")] as [(String, [String]?, String)] {
            let request = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: received, allowedFileExtensions: extensions), host: .modal)
            XCTAssertEqual(request.fileName, expected)
        }
    }

    func testSaveFileNameReplacesBidiControlsAndPreservesRtlText() {
        let disguised = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: "photo_\u{202E}gnp.js"), host: .modal)
        XCTAssertEqual(disguised.fileName, "photo__gnp.js")

        let bidiScalars: [Unicode.Scalar] = [
            "\u{061C}", "\u{200E}", "\u{200F}",
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",
        ]
        for scalar in bidiScalars {
            let request = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: "photo_\(scalar)gnp.js"), host: .modal)
            XCTAssertEqual(request.fileName, "photo__gnp.js")
        }

        for unchanged in ["تقرير.pdf", "מסמך.pdf", "می\u{200C}خواهم.txt", "👨‍👩‍👧‍👦.png"] {
            let request = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: unchanged), host: .modal)
            XCTAssertEqual(request.fileName, unchanged)
        }

        let withExtension = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: "photo.png\u{202E}", allowedFileExtensions: ["png"]), host: .modal)
        XCTAssertEqual(withExtension.fileName, "photo.png_.png")

        let badExtension = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: "photo", allowedFileExtensions: ["\u{202E}gnp"]), host: .modal)
        XCTAssertEqual(badExtension.fileName, "photo")
        XCTAssertEqual(badExtension.filters, [])

        let longDisguised = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: String(repeating: "a", count: 260) + "\u{202E}gnp.js"), host: .modal)
        XCTAssertEqual(longDisguised.fileName, String(repeating: "a", count: 252) + ".js")
    }

    func testResponsesNormalizeExtendedLengthUNCAndUnicodePaths() {
        let one = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .modal)
        let many = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let folder = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true), host: .modal)
        let save = WindowsFileDialogRequest(save: PlatformSavePanelRequest(), host: .modal)

        let extended = WindowsFileDialogResponse.chosen(["\\\\?\\C:\\Users\\Alice\\Отчёт №1.txt"]).files(for: one).value
        XCTAssertEqual(extended?.map(\.absoluteString), ["file:///C:/Users/Alice/%D0%9E%D1%82%D1%87%D1%91%D1%82%20%E2%84%961.txt"])

        let unc = WindowsFileDialogResponse.chosen(["\\\\?\\UNC\\fileserver\\share\\a b.txt", "\\\\fileserver\\share\\c.txt"]).files(for: many).value
        XCTAssertEqual(unc?.map(\.absoluteString), ["file:////fileserver/share/a%20b.txt", "file:////fileserver/share/c.txt"])

        let chosenFolder = WindowsFileDialogResponse.chosen(["C:\\Users\\Alice\\Docs"]).files(for: folder).value
        XCTAssertEqual(chosenFolder?.count, 1)
        XCTAssertEqual(chosenFolder?[0].hasDirectoryPath, true)
        XCTAssertEqual(chosenFolder?[0].absoluteString, "file:///C:/Users/Alice/Docs/")

        XCTAssertEqual(WindowsFileDialogResponse.chosen(["C:\\out.txt"]).file(for: save).value?.absoluteString, "file:///C:/out.txt")
        XCTAssertEqual([outcome(WindowsFileDialogResponse.cancelled.files(for: one)), outcome(WindowsFileDialogResponse.cancelled.file(for: save))], ["cancelled", "cancelled"])
        XCTAssertEqual([outcome(WindowsFileDialogResponse.failed.files(for: one)), outcome(WindowsFileDialogResponse.failed.file(for: save))], ["failed", "failed"])
    }

    func testInvalidResponsesFailClosed() {
        let one = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .modal)
        let many = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let save = WindowsFileDialogRequest(save: PlatformSavePanelRequest(), host: .modal)

        let invalid = [
            "",
            "relative\\file.txt",
            "C:relative.txt",
            "C:/forward/slashes.txt",
            "\\\\.\\PhysicalDrive0",
            "\\\\?\\Volume{01234567}\\file.txt",
            "\\\\server",
            "\\\\server\\",
            "C:\\bad\0name.txt",
            "https://example.org/a",
        ]
        for path in invalid {
            XCTAssertEqual(outcome(WindowsFileDialogResponse.chosen([path]).files(for: one)), "failed", path)
            XCTAssertEqual(outcome(WindowsFileDialogResponse.chosen(["C:\\ok.txt", path]).files(for: many)), "failed", path)
        }
        XCTAssertEqual(outcome(WindowsFileDialogResponse.chosen([]).files(for: many)), "failed")
        XCTAssertEqual(outcome(WindowsFileDialogResponse.chosen(["C:\\a.txt", "C:\\b.txt"]).files(for: one)), "failed")
        XCTAssertEqual(outcome(WindowsFileDialogResponse.chosen(["C:\\a.txt", "C:\\b.txt"]).file(for: save)), "failed")
    }

    private func outcome<Value>(_ result: PlatformPanelResult<Value>) -> String {
        switch result {
        case .chosen: return "chosen"
        case .cancelled: return "cancelled"
        case .failed: return "failed"
        }
    }
}

private final class FakeObject {}

private final class FakeWindow: WindowsParentWindow {
    let windowHandle: UInt64
    init(windowHandle: UInt64) { self.windowHandle = windowHandle }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFileDialogTests: XCTestCase {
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

    func testSaveSuggestionsStayWithin255UTF16Units() {
        let stem = String(repeating: "\u{732B}", count: 253)
        let exact = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: stem, allowedFileExtensions: ["ab"]), host: .modal)
        XCTAssertEqual(exact.fileName?.utf16.count, 255)
        XCTAssertTrue(exact.fileName?.hasSuffix(".ab") == true)
        let over = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: stem + "\u{732B}", allowedFileExtensions: ["ab"]), host: .modal)
        XCTAssertNotNil(over.fileName)
        XCTAssertLessThanOrEqual(over.fileName?.utf16.count ?? 0, 255)
        XCTAssertTrue(over.fileName?.hasSuffix(".ab") == true)
    }

    func testTruncationRechecksDeviceNames() {
        let consolidated = "CON" + String(repeating: "x", count: 300)
        let request = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: consolidated, allowedFileExtensions: ["txt"]), host: .modal)
        XCTAssertNotNil(request.fileName)
        XCTAssertFalse(request.fileName?.uppercased().hasPrefix("CON.") == true)
        XCTAssertLessThanOrEqual(request.fileName?.utf16.count ?? 0, 256)
    }

    func testImpossibleWindowsSuggestionsAreOmitted() {
        let longExtension = String(repeating: "x", count: 260)
        let request = WindowsFileDialogRequest(save: PlatformSavePanelRequest(nameFieldStringValue: "a", allowedFileExtensions: [longExtension]), host: .modal)
        XCTAssertNil(request.fileName)
    }

    func testUNCShareStartingWithACombiningMarkRoundTrips() {
        let combining = "\u{301}"
        let share = combining + "share"
        let path = "\\\\" + share + "\\dir\\file.txt"
        let many = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let urls = WindowsFileDialogResponse.chosen([path]).files(for: many).value
        XCTAssertEqual(urls?.count, 1)
        XCTAssertNotNil(urls?.first)
        let folderPicker = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true), host: .modal)
        let folderURL = WindowsFileDialogResponse.chosen(["\\\\" + share + "\\dir"]).files(for: folderPicker).value?.first
        XCTAssertNotNil(folderURL)
        let nextSave = WindowsFileDialogRequest(save: PlatformSavePanelRequest(directoryURL: folderURL), host: .modal)
        XCTAssertEqual(nextSave.initialDirectory, "\\\\" + share + "\\dir")
    }

    func testLiteralPercentEscapesSurviveTheRoundTrip() {
        let path = "C:\\data\\100%file.txt"
        let one = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .modal)
        let urls = WindowsFileDialogResponse.chosen([path]).files(for: one).value
        XCTAssertEqual(urls?.count, 1)
        let folderPicker = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true), host: .modal)
        let folderURL = WindowsFileDialogResponse.chosen(["C:\\data"]).files(for: folderPicker).value?.first
        let nextSave = WindowsFileDialogRequest(save: PlatformSavePanelRequest(directoryURL: folderURL), host: .modal)
        XCTAssertEqual(nextSave.initialDirectory, "C:\\data")
    }

    func testMixedListWithAMalformedShareIsRejected() {
        let many = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let good = "C:\\ok\\file.txt"
        let malformed = "\\\\"
        let urls = WindowsFileDialogResponse.chosen([good, malformed]).files(for: many).value
        XCTAssertNil(urls)
    }

    func testResponsesNormalizeExtendedLengthUNCAndUnicodePaths() {
        let one = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .modal)
        let many = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(allowsMultipleSelection: true), host: .modal)
        let folder = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true), host: .modal)
        let save = WindowsFileDialogRequest(save: PlatformSavePanelRequest(), host: .modal)

        let extended = WindowsFileDialogResponse.chosen(["\\\\?\\C:\\Users\\Alice\\Отчёт №1.txt"]).files(for: one).value
        XCTAssertEqual(extended?.map(\.absoluteString), ["file:///C:/Users/Alice/%D0%9E%D1%82%D1%87%D1%91%D1%82%20%E2%84%961.txt"])

        let unc = WindowsFileDialogResponse.chosen(["\\\\?\\UNC\\fileserver\\share\\a b.txt", "\\\\fileserver\\share\\c.txt"]).files(for: many).value
        XCTAssertEqual(unc?.map(\.absoluteString), ["file://fileserver/share/a%20b.txt", "file://fileserver/share/c.txt"])

        let chosenFolder = WindowsFileDialogResponse.chosen(["C:\\Users\\Alice\\Docs"]).files(for: folder).value
        XCTAssertEqual(chosenFolder?.count, 1)
        XCTAssertEqual(chosenFolder?[0].hasDirectoryPath, true)
        XCTAssertEqual(chosenFolder?[0].absoluteString, "file:///C:/Users/Alice/Docs/")

        XCTAssertEqual(WindowsFileDialogResponse.chosen(["C:\\out.txt"]).file(for: save).value?.absoluteString, "file:///C:/out.txt")
        XCTAssertEqual(outcome(WindowsFileDialogResponse.cancelled.files(for: one)), "cancelled")
        XCTAssertEqual(outcome(WindowsFileDialogResponse.failed.files(for: one)), "failed")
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

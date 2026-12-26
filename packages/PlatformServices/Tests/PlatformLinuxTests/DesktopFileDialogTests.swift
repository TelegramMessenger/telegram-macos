import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class DesktopFileDialogTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func install(_ name: String, _ answer: String) throws {
        let program = folder.appendingPathComponent(name)
        try "#!/bin/sh\nprintf '%s\\0' \(name) \"$@\" > '\(folder.path)/log'\n\(answer)\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
    }

    private func answer(reply: (FilePanelBus) -> Void = { $0.reply(handle: nil) }, _ show: (PlatformFilePanels, @escaping (String) -> Void) -> Void) throws -> (result: String, arguments: [String]) {
        let answered = expectation(description: "answer")
        var result = ""
        let bus = FilePanelBus()
        let panels = PortalFilePanels(bus: bus, dialog: DesktopFileDialog(folders: ["relative", folder.path]),
                                      deliver: { DispatchQueue.main.async(execute: $0) }, mimeType: { $0 }, filenameExtension: { $0 })
        defer { withExtendedLifetime(panels) {} }
        show(panels) {
            XCTAssertTrue(Thread.isMainThread)
            result = $0
            answered.fulfill()
        }
        reply(bus)
        XCTAssertEqual(bus.observers, 0)
        wait(for: [answered], timeout: 10)
        let log = (try? String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8)) ?? ""
        return (result, log.split(separator: "\0").map(String.init))
    }

    private func open(_ request: PlatformOpenPanelRequest) throws -> (result: String, arguments: [String]) {
        try answer { panels, done in panels.open(request, host: .modal) { done(describe($0) { $0.map(\.path).joined(separator: "|") }) } }
    }

    private func save(_ request: PlatformSavePanelRequest) throws -> (result: String, arguments: [String]) {
        try answer { panels, done in panels.save(request, host: .modal) { done(describe($0, \.path)) } }
    }

    func testZenityOpensAndSavesWithoutAPortal() throws {
        try install("zenity", "printf '%s//\\n%s//\\n%s\\n' '/tmp/мои файлы/a b.png' '/tmp/100% #1.png' '/tmp/two\n/lines.png'")
        let files = PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedFileExtensions: ["png", "jpg"], directoryURL: URL(fileURLWithPath: "/tmp/мои файлы"))
        let opened = try open(files)
        XCTAssertEqual(opened.result, "/tmp/мои файлы/a b.png|/tmp/100% #1.png|/tmp/two\n/lines.png")
        XCTAssertEqual(opened.arguments, ["zenity", "--file-selection", "--filename=/tmp/мои файлы/", "--multiple", "--separator=//\n",
                                          "--file-filter=*.png, *.jpg | *.[pP][nN][gG] *.[jJ][pP][gG]"])
        try install("zenity", "echo '/tmp/отчёт 1.pdf'")
        let saved = try save(PlatformSavePanelRequest(nameFieldStringValue: "отчёт.pdf"))
        XCTAssertEqual(saved.result, "/tmp/отчёт 1.pdf")
        XCTAssertEqual(saved.arguments, ["zenity", "--file-selection", "--filename=\(NSHomeDirectory())/отчёт.pdf", "--save", "--confirm-overwrite"])
        XCTAssertEqual(try open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true)).arguments, ["zenity", "--file-selection", "--directory"])
    }

    func testKDialogComesFirst() throws {
        try install("zenity", "exit 1")
        try install("kdialog", "printf '%s\\n' 'file:///tmp/a%0A/-b.png' 'file:///tmp/б.png'")
        let folder = URL(fileURLWithPath: "/tmp/x y")
        let opened = try open(PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedFileExtensions: ["png"], directoryURL: folder))
        XCTAssertEqual(opened.result, "/tmp/a\n/-b.png|/tmp/б.png")
        XCTAssertEqual(opened.arguments, ["kdialog", "--getopenurl", "/tmp/x y/", "*.[pP][nN][gG]", "--multiple", "--separate-output"])
        XCTAssertEqual(try open(PlatformOpenPanelRequest(directoryURL: folder)).arguments, ["kdialog", "--getopenfilename", "/tmp/x y/"])
        try install("kdialog", "printf '%s\\n' '/tmp/x y/-a\nb.txt'")
        let saved = try save(PlatformSavePanelRequest(nameFieldStringValue: "-a\nb.txt", allowedFileExtensions: ["txt"], directoryURL: folder))
        XCTAssertEqual(saved.arguments, ["kdialog", "--getsavefilename", "file:///tmp/x%20y/-a%0Ab.txt", "*.[tT][xX][tT]"])
        XCTAssertEqual(saved.result, "/tmp/x y/-a\nb.txt")
        XCTAssertEqual(try open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true)).arguments, ["kdialog", "--getexistingdirectory", NSHomeDirectory()])
    }

    func testPhotoFilterAndMultipleFolders() throws {
        try install("zenity", "printf '/tmp/a//\\n/tmp/b\\n'")
        try install("kdialog", "echo /tmp/a.jpg")
        let media = try open(PlatformOpenPanelRequest(allowedContentTypeIdentifiers: ["public.image", "public.movie"]))
        let globs = try XCTUnwrap(media.arguments.last)
        XCTAssertTrue(globs.contains("*.[jJ][pP][gG]"))
        XCTAssertTrue(globs.contains("*.[mM][pP]4"))
        let folders = try open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, allowsMultipleSelection: true))
        XCTAssertEqual(folders.arguments, ["zenity", "--file-selection", "--directory", "--multiple", "--separator=//\n"])
        XCTAssertEqual(folders.result, "/tmp/a|/tmp/b")
    }

    func testPortalErrorDoesNotOpenAnotherDialog() throws {
        try install("zenity", "echo /tmp/other")
        let result = try answer(reply: { bus in
            bus.reply()
            bus.respond(PortalFileChooserResponse(code: 3, uris: []))
        }) { panels, done in
            panels.open(PlatformOpenPanelRequest(), host: .modal) { done(describe($0) { _ in "chosen" }) }
        }
        XCTAssertEqual(result.result, "failed")
        XCTAssertTrue(result.arguments.isEmpty)
        let early = try answer(reply: { bus in
            bus.respond(PortalFileChooserResponse(code: 2, uris: []))
            bus.reply(handle: nil)
        }) { panels, done in
            panels.open(PlatformOpenPanelRequest(), host: .modal) { done(describe($0) { _ in "chosen" }) }
        }
        XCTAssertEqual(early.result, "cancelled")
        XCTAssertTrue(early.arguments.isEmpty)
    }

    func testCancelledFailedAndMissingPrograms() throws {
        XCTAssertEqual(try open(PlatformOpenPanelRequest()).result, "failed")
        try install("zenity", "exit 1")
        XCTAssertEqual(try open(PlatformOpenPanelRequest()).result, "cancelled")
        try install("zenity", "exit 255")
        XCTAssertEqual(try open(PlatformOpenPanelRequest()).result, "failed")
    }

    func testClosingTheSheetEndsTheProgram() throws {
        try install("zenity", "exec tail -f /dev/null")
        let ended = expectation(description: "end")
        let request = PortalFileChooserRequest(open: PlatformOpenPanelRequest(), host: .modal, token: "t")
        let cancel = try XCTUnwrap(DesktopFileDialog(folders: [folder.path]).show(request) {
            XCTAssertEqual($0, PortalFileChooserResponse(code: 2, uris: []))
            ended.fulfill()
        })
        cancel()
        wait(for: [ended], timeout: 10)
        var panel: PlatformPanel?
        let closed = try answer(reply: { bus in
            bus.reply(handle: nil)
            panel?.cancel()
        }) { panels, done in
            panel = panels.open(PlatformOpenPanelRequest(), host: .modal) { done(describe($0) { _ in "" }) }
        }
        XCTAssertEqual(closed.result, "cancelled")
    }
}

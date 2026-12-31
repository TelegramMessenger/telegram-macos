import AccountTestSupport
import FeatureNavigation
import Foundation
import InputDataUI
import PlatformServices
import XCTest

final class FilePanelsTests: XCTestCase {
    private let panels = StandInPanels(), previous = Platform.current
    private let presentToast = LoomToast.presentProvider, window = HeadlessWindow()
    private var notices: [ObjectIdentifier] = []
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        panels.others = [folder.appendingPathComponent("other.exe")]
        Platform.install(Platform.headless(filePanels: panels))
        LoomToast.presentProvider = { [unowned self] in
            notices.append(ObjectIdentifier($1))
            return nil
        }
    }

    override func tearDown() {
        Platform.install(previous)
        LoomToast.presentProvider = presentToast
        try? FileManager.default.removeItem(at: folder)
    }

    private func result<Value>(_ start: (@escaping (Value) -> Void) -> Void) -> [Value] {
        var values: [Value] = []
        let done = expectation(description: "answered")
        start { values.append($0); done.fulfill() }
        wait(for: [done], timeout: 5)
        return values
    }

    func testOnlyFilesOfTheOfferedKindsAreHandedOn() {
        panels.answer = folder.appendingPathComponent("photo.PNG")
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(with: ["png"], allowMultiple: false, for: window, appearance: .light, completion: $0) }, [[folder.appendingPathComponent("photo.PNG").path]])
        XCTAssertEqual(panels.opened.last?.allowsMultipleSelection, false)
        panels.answer = nil
        var cancelled = 0
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(for: window, appearance: .light, cancelled: { cancelled += 1 }, completion: $0) }, [nil])
        XCTAssertEqual(cancelled, 1)
    }

    func testAJFIFPictureIsOfferedWhereItGoesOutAsAPhoto() {
        let known = ["png", "jpg", "jpeg", "tiff", "tif", "heic", "bmp", "webp"], films = ["mp4", "mov", "avi", "gif", "m4v"]
        panels.answer = folder.appendingPathComponent("photo.JFIF")
        for (types, chosen) in [([:], []), (["jfif": "image/jpeg"], [folder.appendingPathComponent("photo.JFIF").path])] {
            panels.types = types
            XCTAssertEqual(FeatureFilePanelsHooks.photoExts, known + types.keys)
            XCTAssertEqual(FeatureFilePanelsHooks.mediaExts, known + types.keys + films)
            for exts in [FeatureFilePanelsHooks.photoExts, FeatureFilePanelsHooks.mediaExts] {
                XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(with: exts, for: window, appearance: .light, completion: $0) }, [chosen])
                XCTAssertEqual(panels.opened.last?.allowedFileExtensions, exts)
            }
        }
    }

    func testSavingReplacesTheChosenFileAndAFailedCopyKeepsIt() throws {
        let source = folder.appendingPathComponent("source"), chosen = folder.appendingPathComponent("chosen.txt")
        try Data("new".utf8).write(to: source)
        try Data("old".utf8).write(to: chosen)
        panels.answer = chosen
        XCTAssertEqual(result { FeatureFilePanelsHooks.savePanel(.file(folder.path + "/missing"), as: "report.txt", for: window, completion: $0) }, [nil])
        XCTAssertEqual(try Data(contentsOf: chosen), Data("old".utf8))
        XCTAssertEqual(panels.saved.last?.hasSuffix(".txt"), true)
        XCTAssertEqual(result { FeatureFilePanelsHooks.savePanel(file: source.path, named: "report.txt", for: window, completion: $0) }, [chosen.path])
        XCTAssertEqual(try Data(contentsOf: chosen), Data("new".utf8))
        XCTAssertEqual(panels.saved.last, "report.txt")
    }

    private func settle(_ seconds: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testAFolderIsHandedOnOnlyWhereFoldersCanBeChosen() throws {
        let album = folder.appendingPathComponent("album")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        panels.answer = album
        for (types, folders, offersFiles) in [(["png"], true, true), ([], true, false), (["png"], false, true), ([], false, true)] {
            XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(with: types, canChooseDirectories: folders, for: window, appearance: .light, completion: $0) }, [folders ? [album.path] : []])
            XCTAssertEqual(panels.opened.last?.canChooseFiles, offersFiles)
        }
    }

    func testPickingAFolderAsksForFoldersOnlyAndACancelReportsNothing() {
        var picked: [String] = []
        panels.answer = folder
        FeatureFilePanelsHooks.selectFolder(for: window) { picked.append($0) }
        settle()
        XCTAssertEqual(picked, [folder.path])
        XCTAssertEqual(panels.opened.last?.canChooseFiles, false)
        XCTAssertEqual(panels.opened.last?.canChooseDirectories, true)
        panels.answer = nil
        FeatureFilePanelsHooks.selectFolder(for: window) { picked.append($0) }
        settle()
        XCTAssertEqual(picked, [folder.path])
    }

    func testAPanelThatFailsIsAnnouncedOnceInItsWindowAndACancelIsNot() {
        func open() -> [[String]?] { result { FeatureFilePanelsHooks.filePanel(for: window, appearance: .light, cancelled: { XCTFail("a failure is no cancel") }, completion: $0) } }
        panels.fails = true
        XCTAssertEqual(open(), [nil])
        settle()
        XCTAssertEqual(notices, [ObjectIdentifier(window)])

        FeatureFilePanelsHooks.selectFolder(for: window) { _ in XCTFail("no folder was chosen") }
        settle()
        XCTAssertEqual(notices.count, 2)

        panels.fails = false
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(for: window, appearance: .light, completion: $0) }, [nil])
        FeatureFilePanelsHooks.selectFolder(for: window) { _ in XCTFail("no folder was chosen") }
        settle()
        panels.answer = folder
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(for: window, appearance: .light, completion: $0) }.count, 1)
        settle()
        XCTAssertEqual(notices.count, 2)
        (panels.answer, panels.fails) = (nil, true)
        XCTAssertEqual(result { FeatureFilePanelsHooks.savePanel(.file(""), as: "note.txt", for: window, completion: $0) }, [nil])
        XCTAssertEqual(notices.count, 3)
    }

    func testAPlatformWithoutAFileDialogSaysThatItFailed() {
        Platform.install(Platform.headless())
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(for: HeadlessWindow(), appearance: .light, completion: $0) }, [nil])
        settle()
        XCTAssertEqual(notices.count, 1)
    }

    func testSavingAFileOverItselfSucceedsAndACancelReportsNothing() throws {
        let file = folder.appendingPathComponent("note.txt")
        try Data("kept".utf8).write(to: file)
        var saved: [String] = []
        panels.answer = file
        FeatureFilePanelsHooks.savePanel(file: file.path, named: "note.txt", for: window) { saved.append($0) }
        settle(0.5)
        XCTAssertEqual(saved, [file.path])
        XCTAssertEqual(try Data(contentsOf: file), Data("kept".utf8))
        panels.answer = nil
        FeatureFilePanelsHooks.savePanel(file: file.path, named: "note.txt", for: window) { saved.append($0) }
        settle()
        XCTAssertEqual(saved, [file.path])
        XCTAssertEqual(notices, [])
    }

    func testOnlyASavedFileIsAnnouncedUnderTheSuggestedName() throws {
        let previous = FeatureFilePanelsHooks.showSavedPathSuccess
        defer { FeatureFilePanelsHooks.showSavedPathSuccess = previous }
        var announced: [String] = []
        FeatureFilePanelsHooks.showSavedPathSuccess = { path, owner in
            XCTAssertTrue(owner === self.window)
            announced.append(path)
        }
        let source = folder.appendingPathComponent("source"), chosen = folder.appendingPathComponent("chosen.jpg")
        try Data("picture".utf8).write(to: source)
        panels.answer = chosen
        XCTAssertEqual(result { FeatureFilePanelsHooks.savePanel(.file(folder.path + "/missing"), as: "holiday.jpg", for: window, completion: $0) }, [nil])
        settle(0.6)
        XCTAssertEqual(announced, [])
        XCTAssertEqual(result { FeatureFilePanelsHooks.savePanel(.file(source.path), as: "holiday.jpg", for: window, completion: $0) }, [chosen.path])
        XCTAssertEqual(panels.saved.last, "holiday.jpg")
        settle(0.6)
        XCTAssertEqual(announced, [chosen.path])
    }

    func testAPanelDroppedWithoutAnAnswerStillAnswers() {
        panels.isSilent = true
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(for: HeadlessWindow(), appearance: .light, completion: $0) }, [nil])
    }
}

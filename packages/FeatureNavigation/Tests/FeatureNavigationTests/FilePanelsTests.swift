import FeatureNavigation
import Foundation
import PlatformServices
import XCTest

private final class ScriptedPanels: PlatformFilePanels {
    final class Panel: PlatformPanel { func cancel() {} }
    var answer: URL?
    private(set) var opened: PlatformOpenPanelRequest?, suggestedName: String?

    func open(_ request: PlatformOpenPanelRequest, host _: PlatformPanelHost, willPresent _: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        opened = request
        completion(answer.map { .chosen([$0, $0.deletingPathExtension().appendingPathExtension("exe")]) } ?? .cancelled)
        return Panel()
    }

    func save(_ request: PlatformSavePanelRequest, host _: PlatformPanelHost, willPresent _: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        suggestedName = request.nameFieldStringValue
        completion(answer.map { .chosen($0) } ?? .cancelled)
        return Panel()
    }
}

private final class Window: PlatformWindow {
    let frame = CGRect.zero, isKeyWindow = true, canBecomeKey = true, windowNumber = 1, backingScaleFactor: CGFloat = 1
    let visibleScreenFrame: CGRect? = nil, contentHost: PlatformHost? = nil, pointerLocation = CGPoint.zero, isExposed = true
    func hasFocus(in _: PlatformHost) -> Bool { false }
    func orderFrontRegardless() {}
    func setCaptureExclusion(_: CGRect?) -> Bool { true }
    func convertToScreen(_ rect: CGRect) -> CGRect { rect }
    func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
    func host(at _: CGPoint) -> PlatformHost? { nil }
}

final class FilePanelsTests: XCTestCase {
    private let panels = ScriptedPanels(), previous = Platform.current
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Platform.install(Platform.headless(filePanels: panels))
    }

    override func tearDown() {
        Platform.install(previous)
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
        let window = Window()
        panels.answer = folder.appendingPathComponent("photo.PNG")
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(with: ["png"], allowMultiple: false, for: window, appearance: .light, completion: $0) }, [[folder.appendingPathComponent("photo.PNG").path]])
        XCTAssertEqual(panels.opened?.allowsMultipleSelection, false)
        panels.answer = nil
        var cancelled = 0
        XCTAssertEqual(result { FeatureFilePanelsHooks.filePanel(for: window, appearance: .light, cancelled: { cancelled += 1 }, completion: $0) }, [nil])
        XCTAssertEqual(cancelled, 1)
    }

    func testSavingReplacesTheChosenFileAndAFailedCopyKeepsIt() throws {
        let window = Window()
        let source = folder.appendingPathComponent("source"), chosen = folder.appendingPathComponent("chosen.txt")
        try Data("new".utf8).write(to: source)
        try Data("old".utf8).write(to: chosen)
        panels.answer = chosen
        XCTAssertEqual(result { FeatureFilePanelsHooks.savePanel(file: folder.path + "/missing", ext: "txt", for: window, completion: $0) }, [nil])
        XCTAssertEqual(try Data(contentsOf: chosen), Data("old".utf8))
        XCTAssertEqual(panels.suggestedName?.hasSuffix(".txt"), true)
        XCTAssertEqual(result { FeatureFilePanelsHooks.savePanel(file: source.path, named: "report.txt", for: window, completion: $0) }, [chosen.path])
        XCTAssertEqual(try Data(contentsOf: chosen), Data("new".utf8))
        XCTAssertEqual(panels.suggestedName, "report.txt")
    }
}

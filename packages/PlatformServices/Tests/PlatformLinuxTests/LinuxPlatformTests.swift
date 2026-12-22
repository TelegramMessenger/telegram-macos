import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxPlatformTests: XCTestCase {
    #if os(Linux)
    /// Needs a desktop session. PORTAL_SMOKE names a program that operates the dialog; it gets the step name and the folder.
    func testFilePanelsInADesktopSession() throws {
        guard let driver = ProcessInfo.processInfo.environment["PORTAL_SMOKE"] else { throw XCTSkip("PORTAL_SMOKE is not set") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("portal-" + UUID().uuidString, isDirectory: true)
        let nested = folder.appendingPathComponent("Папка", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a b.txt", "c#1%.txt", "Отчёт №1.txt"] { try Data().write(to: folder.appendingPathComponent(name)) }

        let previous = Platform.current
        defer { Platform.install(previous) }
        let connection = try DBusConnection()
        Platform.install(LinuxPlatform(base: previous, filePanels: PortalFilePanels(bus: SessionPortalBus(connection))))
        let panels = Platform.current.filePanels
        let text = ["txt"]

        func drive(_ step: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: driver)
            process.arguments = [step, folder.path]
            try process.run()
        }
        func check<Value>(_ step: String, _ expected: String, _ names: @escaping (Value) -> [String],
                          _ show: (@escaping (PlatformPanelResult<Value>) -> Void) -> PlatformPanel, act: ((PlatformPanel) -> Void)? = nil) throws {
            var results: [String] = []
            let finished = expectation(description: step)
            let panel = show { result in
                switch result {
                case let .chosen(value): results.append(names(value).joined(separator: ", "))
                case .cancelled: results.append("cancelled")
                case .failed: results.append("failed")
                }
                finished.fulfill()
            }
            try drive(step)
            if let act = act { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { act(panel) } }
            wait(for: [finished], timeout: 40)
            print("portal smoke: \(step): \(results.joined(separator: " | "))")
            XCTAssertEqual(results, [expected], step)
        }
        let names: ([URL]) -> [String] = { $0.map(\.lastPathComponent) }

        try check("open", "Отчёт №1.txt", names, { panels.open(PlatformOpenPanelRequest(allowedFileExtensions: text, directoryURL: folder), host: .modal, completion: $0) })
        try check("open-many", "a b.txt, c#1%.txt, Отчёт №1.txt", names, {
            panels.open(PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedFileExtensions: text, directoryURL: folder), host: .modal, completion: $0)
        })
        try check("folder", "Папка", names, {
            panels.open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, directoryURL: nested), host: .modal, completion: $0)
        })
        try check("save", "Отчёт 2.txt", { [$0.lastPathComponent] }, {
            panels.save(PlatformSavePanelRequest(nameFieldStringValue: "Отчёт 2", allowedFileExtensions: text, directoryURL: folder), host: .modal, completion: $0)
        })
        try check("dismiss", "cancelled", names, { panels.open(PlatformOpenPanelRequest(directoryURL: folder), host: .modal, completion: $0) })
        try check("cancel", "cancelled", names, { panels.open(PlatformOpenPanelRequest(directoryURL: folder), host: .modal, completion: $0) }, act: { $0.cancel() })
        try check("service-loss", "failed", names, { panels.open(PlatformOpenPanelRequest(directoryURL: folder), host: .modal, completion: $0) })
        XCTAssertEqual(connection.observationCount, 0)
    }
    #endif

    func testOnlyTheFilePanelsAreReplaced() {
        let base = Platform.current
        let panels = Panels()
        let platform = LinuxPlatform(base: base, filePanels: panels)
        XCTAssertTrue(platform.filePanels === panels)
        XCTAssertTrue(platform.pasteboard(named: "drag") === base.pasteboard(named: "drag"))
        XCTAssertTrue(platform.notifications === base.notifications)
    }
}

private final class Panels: PlatformFilePanels {
    private final class Panel: PlatformPanel {
        func cancel() {}
    }

    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
              completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel { Panel() }
    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
              completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel { Panel() }
}

import AppWiring
import ColorPalette
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import TelegramTheme
import XCTest

final class ThemeExportTests: XCTestCase {
    private final class Panels: PlatformFilePanels {
        let folder: URL
        var names: [String] = []

        init(_ folder: URL) { self.folder = folder }

        func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel { Panel() }

        func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
            names.append(request.nameFieldStringValue)
            completion(.chosen(folder.appendingPathComponent(request.nameFieldStringValue)))
            return Panel()
        }
    }

    private final class Panel: PlatformPanel {
        func cancel() {}
    }

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("themes-" + UUID().uuidString)
    private var usual: PlatformServicing?

    override func setUpWithError() throws {
        usual = Platform.current
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let usual { Platform.install(usual) }
        try FileManager.default.removeItem(at: folder)
    }

    private func saved(_ name: String) throws -> ColorPalette {
        let file = folder.appendingPathComponent(name), limit = Date(timeIntervalSinceNow: 10)
        while !FileManager.default.fileExists(atPath: file.path), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        return try XCTUnwrap(importPalette(file.path))
    }

    func testTheThemeOfTheAppIsSavedUnderItsOwnOrTheGivenName() throws {
        let panels = Panels(folder)
        Platform.install(Platform.headless(filePanels: panels))
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: CGSize(width: 1, height: 1)) }, icons: generateIcons(from:bubbled:), setDefaultTheme: setDefaultTheme(for:), liteMode: { .standart }, darkAppearance: { theme }))
        setDefaultTheme()
        let window = Hosts.current.documentWindow(name: "test", title: "", size: CGSize(width: 400, height: 300), minimum: CGSize(width: 200, height: 200))
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }))
        let libraries = LoomTelegramLibraries.registry(), call = LoomCall(send: { _, _ in }), own = theme.colors.name
        AppLibrary.install(libraries, walletBalance: { _ in .single(nil) })

        libraries.callAction("app.exportTheme", [], call)
        XCTAssertEqual(try saved(own + ".palette").name, own)

        libraries.callAction("app.exportTheme", ["Evening"], call)
        let evening = try saved("Evening.palette")
        XCTAssertEqual(evening.name, "Evening")
        XCTAssertEqual(evening.accent, theme.colors.accent)
        XCTAssertEqual(panels.names, [own + ".palette", "Evening.palette"])
    }
}

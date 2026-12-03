import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit
import XCTest
import LoomCompiler

final class ReportReasonReturnTests: XCTestCase {
    private final class KeyWindow: Window {
        override var isKeyWindow: Bool { true }
    }

    func testReturnSelectsDefaultReasonAndCloses() throws {
        UITestBootstrap.install()
        InputDataUIHooks.install(InputDataUIHooks(
            checkSendingAbility: { _ in false },
            mainWindow: { fatalError("Unexpected window access") },
            detectExternalURL: { _ in nil }
        ))
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = packages.appendingPathComponent("ReportUI/Sources/ReportUI/Loom/report.reason.loomb")
        let bundleRoot = FileManager.default.temporaryDirectory.appendingPathComponent("report-reason-\(UUID().uuidString)")
        let bundleURL = bundleRoot.appendingPathComponent("ReportReason.bundle")
        let resources = bundleURL.appendingPathComponent("Contents/Resources/Loom")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.loom.\(UUID().uuidString)", "CFBundlePackageType": "BNDL"], format: .xml, options: 0)
        try plist.write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
        try LoomScreenBuild.binary(at: source, profile: .telegram).write(to: resources.appendingPathComponent("report.reason.loomb"))
        let bundle = try XCTUnwrap(Bundle(url: bundleURL))
        defer { try? FileManager.default.removeItem(at: bundleRoot) }
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let libraries = LoomTelegramLibraries.registry()
        var selectedReasons: [String] = []
        libraries.implementAction("report.select") { args, _ in
            if let reason = args.first?.asString { selectedReasons.append(reason) }
        }
        libraries.implementAction("ui.done") { args, call in
            guard let origin = call.origin as? NSView else { return }
            LoomScreenController.owner(of: origin)?.finish(args.first ?? .null)
        }
        let window = KeyWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            closeAllModals(window: window)
            window.close()
        }
        let appeared = expectation(description: "Report Reason appeared")
        let closed = expectation(description: "Report Reason closed")
        let modal = try XCTUnwrap(LoomScreens.make(
            .bundled(id: "report.reason", bundle: bundle), environment: environment, account: nil,
            libraries: libraries, onClose: { closed.fulfill() }
        ) as? LoomModalController)
        modal.onAppear = { controller in
            controller.onAppear = nil
            appeared.fulfill()
        }
        showModal(with: modal, for: window, animated: false)
        wait(for: [appeared], timeout: 2)
        XCTAssertTrue(hasModals(window))
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36
        ))

        NSApp.postEvent(event, atStart: true)
        let keyDown = try XCTUnwrap(NSApp.nextEvent(matching: .keyDown, until: .distantPast, inMode: .default, dequeue: true))
        window.sendEvent(keyDown)

        wait(for: [closed], timeout: 2)
        XCTAssertEqual(selectedReasons, ["spam"])
        XCTAssertFalse(hasModals(window))
    }
}

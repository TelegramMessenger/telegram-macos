import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class SessionModalFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: Value...) {
            self.name = name
            self.args = args
        }

        init(_ name: String, args: [Value]) {
            self.name = name
            self.args = args
        }
    }

    private final class Flow {
        let runtime: LoomRuntime
        var calls: [Call] = []
        var results: [Value] = []
        var push: ((Value) -> Void)?

        init(current: Bool) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("SessionsUI/Sources/SessionsUI/Loom/sessions.session.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
            XCTAssertEqual(document.meta["presentation"], .string("modal"))
            XCTAssertEqual(document.meta["analytics"], .string("settings.devices.session"))
            XCTAssertEqual(document.meta["width"], .int(440))
            XCTAssertEqual(document.meta["height"], .int(300))
            XCTAssertEqual(document.meta["ready"], .string("details"))
            XCTAssertEqual(document.meta["buttonState"], .string("primaryButton"))
            XCTAssertNil(document.meta["returnKey"])
            XCTAssertEqual(document.meta["closeButton"], .bool(true))

            runtime = LoomRuntime(document: document, initialState: ["current": .bool(current)], libraries: libraries, trust: .app)
            libraries.implementSource("session.details") { [weak self] args, _, update in
                self?.calls.append(Call("session.details", args: args))
                self?.push = update
                return { [weak self] in
                    self?.push = nil
                    self?.calls.append(Call("cancel details"))
                }
            }
            for name in ["session.setAcceptance", "session.reload", "session.resolveLocation", "session.showLocation",
                         "session.rename", "session.terminate", "session.cancel", "session.close", "ui.confirm", "ui.info"] {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append(Call(name, args: args))
                    if name == "session.close", args.first == .bool(false) { self?.results.append(.null) }
                }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            XCTAssertTrue(runtime.handle("appear"))
            XCTAssertFalse(runtime.handle("submit"))
        }

        @discardableResult
        func publish(_ fields: [String: Value] = [:]) throws -> Value {
            let record: Value = .record([
                "device": .string("MacBook Pro"), "renamedDevice": .null,
                "sticker": .string("device_mac"), "stickerRGB": .int(0x007a1f), "stickerKeyPaths": .list([]),
                "lastSeen": .string("last seen today at 1:05 PM"), "app": .string("Telegram"), "version": .string("12.1"),
                "platform": .string(" macOS "), "system": .string(" 26.1"), "official": .bool(true),
                "ip": .string(" 192.0.2.55"), "country": .string(" Canada "), "region": .string(" Vancouver\n"),
                "firstSignedAt": .string("Nov 19, 2026 at 1:23:45 PM"), "lastActive": .string("Nov 20, 2026 at 1:05:31 PM"),
                "secret": .bool(false), "calls": .bool(true),
            ].merging(fields) { _, new in new })
            try XCTUnwrap(push)(record)
            _ = runtime.flush()
            return record
        }

        func element(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return result
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: Value...) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }

        func assertClosed(details: Value, results: [Value] = [.null], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(runtime.value(of: "details"), details, file: file, line: line)
            XCTAssertEqual(runtime.value(of: "updating"), .bool(false), file: file, line: line)
            XCTAssertEqual(runtime.value(of: "locating"), .bool(false), file: file, line: line)
            XCTAssertEqual(runtime.value(of: "terminating"), .bool(false), file: file, line: line)
            XCTAssertEqual(runtime.value(of: "closed"), .bool(true), file: file, line: line)
            XCTAssertEqual(self.results, results, file: file, line: line)
        }
    }

    private let confirmation = Call("ui.confirm", .string("terminateConfirmed"), .null, .string("RecentSessions.Confirm.Revoke"), .string("Alert.OK"), .bool(false), .string("Alert.Cancel"))

    func testCurrentDeviceRenamesFromItsTitleAndOKClosesWithoutMorphing() throws {
        let flow = try Flow(current: true)
        XCTAssertEqual(flow.runtime.value(of: "primaryButton"), .record(["title": .string("Modal.OK"), "destructive": .bool(false)]))
        try flow.publish()
        XCTAssertEqual(flow.element("device-name")?.style.text, "MacBook Pro")
        try flow.tap("device-name")
        let rename: [String: Value] = ["renamedDevice": .string("Studio Mac"), "renamedWhileOpen": .bool(true)]
        try flow.publish(rename.merging(["displayName": .string("Studio A5Z")]) { _, new in new })
        XCTAssertEqual(flow.element("device-name")?.style.text, "Studio A5Z")
        XCTAssertEqual(flow.element("device-name")?.style.accessibilityLabel, "Studio Mac")
        let renamed = try flow.publish(rename)
        XCTAssertEqual(flow.element("device-name")?.style.text, "Studio Mac")
        XCTAssertEqual(flow.results, [])
        flow.event("terminateConfirmed")
        flow.event("primary")
        flow.event("close")
        flow.runtime.stopSources()
        XCTAssertNil(flow.push)
        XCTAssertEqual(flow.calls, [
            Call("session.details"),
            Call("session.rename", .string("device-name")),
            Call("session.cancel"),
            Call("session.close", .bool(true)),
            Call("cancel details"),
        ])
        flow.assertClosed(details: renamed, results: [])
    }

    func testPreviouslyRenamedDeviceStillMorphsOnClose() throws {
        let flow = try Flow(current: true)
        let details = try flow.publish(["renamedDevice": .string("Studio Mac"), "renamedWhileOpen": .bool(false)])
        flow.event("close")
        XCTAssertEqual(flow.calls, [Call("session.details"), Call("session.cancel"), Call("session.close", .bool(false))])
        flow.assertClosed(details: details)
    }

    func testCloseBeforeDetailsLoadUsesNormalClose() throws {
        let flow = try Flow(current: true)
        flow.event("close")
        XCTAssertEqual(flow.calls, [Call("session.details"), Call("session.cancel"), Call("session.close", .bool(false))])
        flow.assertClosed(details: .null)
    }

    func testSwitchesUseLiveValuesAndRecoverFromFailedAndCancelledUpdates() throws {
        let flow = try Flow(current: false)
        try flow.publish()
        XCTAssertNil(flow.element("device-name"))
        try flow.tap("secret")
        XCTAssertEqual(flow.runtime.value(of: "updating"), .bool(true))
        for id in ["secret", "calls"] {
            let row = try XCTUnwrap(flow.element(id))
            XCTAssertFalse(row.style.disabled)
            var control: Element?
            row.forEachDescendant { if $0.kind == .toggle { control = $0 } }
            XCTAssertFalse(try XCTUnwrap(control).style.disabled)
            try flow.tap(id)
        }
        try flow.publish(["secret": .bool(true)])
        flow.event("acceptanceUpdated", .string("success"))
        try flow.tap("calls")
        flow.event("acceptanceUpdated", .string("error"))
        try flow.tap("calls")
        flow.event("acceptanceUpdated", .string("cancelled"))
        try flow.tap("secret")
        let final = try flow.publish(["secret": .bool(false), "calls": .bool(true)])
        flow.event("close")
        flow.event("acceptanceUpdated", .string("error"))
        XCTAssertEqual(flow.calls, [
            Call("session.details"),
            Call("session.setAcceptance", .string("acceptanceUpdated"), .string("secret"), .bool(true)),
            Call("session.setAcceptance", .string("acceptanceUpdated"), .string("calls"), .bool(false)),
            Call("session.reload"),
            Call("ui.info", .string("UnknownError")),
            Call("session.setAcceptance", .string("acceptanceUpdated"), .string("calls"), .bool(false)),
            Call("session.reload"),
            Call("session.setAcceptance", .string("acceptanceUpdated"), .string("secret"), .bool(false)),
            Call("session.cancel"),
            Call("session.reload"),
            Call("session.close", .bool(false)),
        ])
        flow.assertClosed(details: final)
    }

    func testLocationPreviewUsesTrimmedAddressAndHandlesMissingAndLateResults() throws {
        let flow = try Flow(current: false)
        try flow.publish()
        try flow.tap("location-preview")
        XCTAssertEqual(flow.runtime.value(of: "locating"), .bool(true))
        XCTAssertEqual(flow.element("location-preview")?.style.disabled, true)
        flow.event("location", .string("Duplicate"))
        flow.event("locationResolved", .bool(false))
        try flow.tap("location-preview")
        flow.event("locationResolved", .bool(true))
        try flow.tap("location-preview")
        let final = try flow.publish(["ip": .string(" "), "country": .string(""), "region": .string(" \n")])
        XCTAssertNil(flow.element("ip"))
        XCTAssertNil(flow.element("location-preview"))
        flow.event("close")
        flow.event("locationResolved", .bool(true))
        let lookup = Call("session.resolveLocation", .string("locationResolved"), .string("Canada Vancouver"))
        XCTAssertEqual(flow.calls, [
            Call("session.details"),
            lookup,
            Call("ui.info", .string("SessionModal.Controller.LocationNotFound")),
            lookup,
            Call("session.showLocation"),
            lookup,
            Call("session.cancel"),
            Call("session.close", .bool(false)),
        ])
        flow.assertClosed(details: final)
    }

    func testTerminationRequiresConfirmationAndOnlyClosesOnSuccess() throws {
        let flow = try Flow(current: false)
        XCTAssertEqual(flow.runtime.value(of: "primaryButton"), .record(["title": .string("SessionPreview.TerminateSession"), "destructive": .bool(true)]))
        let final = try flow.publish()
        flow.event("rename")
        flow.event("primary")
        XCTAssertEqual(flow.results, [])
        XCTAssertEqual(flow.runtime.value(of: "terminating"), .bool(false))
        flow.event("primary")
        flow.event("terminateConfirmed")
        flow.event("terminateConfirmed")
        flow.event("primary")
        flow.event("terminated", .string("freshReset"))
        XCTAssertEqual(flow.results, [])
        flow.event("primary")
        flow.event("terminateConfirmed")
        flow.event("terminated", .string("error"))
        flow.event("primary")
        flow.event("terminateConfirmed")
        flow.event("terminated", .string("cancelled"))
        XCTAssertEqual(flow.results, [])
        flow.event("primary")
        flow.event("terminateConfirmed")
        flow.event("terminated", .string("success"))
        flow.event("terminated", .string("success"))
        flow.event("primary")
        let terminate = Call("session.terminate", .string("terminated"))
        XCTAssertEqual(flow.calls, [
            Call("session.details"),
            confirmation, confirmation, terminate,
            Call("ui.info", .string("RecentSessions.Error.FreshReset")),
            confirmation, terminate,
            Call("ui.info", .string("UnknownError")),
            confirmation, terminate,
            confirmation, terminate,
            Call("session.cancel"),
            Call("session.close", .bool(false)),
        ])
        flow.assertClosed(details: final)
    }
}

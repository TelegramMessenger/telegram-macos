import Foundation
import LoomCore
import SwiftSignalKit
import XCTest
@testable import AuthUI
import LoomTelegram
import LoomCompiler

final class AuthUpdateLoomLibraryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func loadDocument() throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("Sources/AuthUI/Loom/auth.root.loomb")
        return try Document(data: try LoomScreenBuild.binary(at: file, profile: .telegram))
    }

    private static let shellState: Value = .record([
        "ready": .bool(true),
        "step": .string("phone"),
        "stepIndex": .int(2),
        "hasOtherAccounts": .bool(false),
        "proxyReady": .bool(true),
        "proxyForceHidden": .bool(true),
        "proxyHasServers": .bool(false),
        "proxyEnabled": .bool(false),
        "proxyHasActiveServer": .bool(false),
        "proxyConnection": .string("online"),
        "languageTitle": .string(""),
        "languageCode": .string(""),
        "prompt": .record([
            "id": .int(0),
            "kind": .string(""),
            "value": .string(""),
            "secondary": .string(""),
        ]),
    ])

    private func makeLibraries(context: AuthUpdateLoomLibrary.Context?, tick: @escaping ([Value], @escaping (Value) -> Void) -> Void) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.state") { _, _, update in
            update(Self.shellState)
            return {}
        }
        libraries.implementSource("time.tick") { args, _, update in
            tick(args, update)
            return {}
        }
        AuthUpdateLoomLibrary.install(on: libraries, context: context)
        return libraries
    }

    private func drainMainQueue() {
        let exp = expectation(description: "main")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    func testStoreUpdateKeepsAgeAtZeroAndDismissesOnTap() throws {
        let status = ValuePromise<AuthUpdateLoomLibrary.Phase>(.unavailable, ignoreRepeated: false)
        var installs = 0
        let context = AuthUpdateLoomLibrary.Context(status: status.get(), install: {
            installs += 1
            status.set(.unavailable)
        }, agesUpdate: false)

        var running: [Bool] = []
        let libraries = makeLibraries(context: context, tick: { args, _ in
            running.append(args.count > 3 && args[3].isTruthy)
        })
        let runtime = LoomRuntime(document: try loadDocument(),
                                  environment: DefaultEnvironment(strings: ["Update.UpdateTelegram": "Update Telegram"]),
                                  libraries: libraries, trust: .app)
        runtime.activateSources()
        drainMainQueue()
        XCTAssertNil(element("install-update", in: runtime))

        status.set(.ready)
        drainMainQueue()
        let banner = try XCTUnwrap(element("install-update", in: runtime))
        XCTAssertFalse(running.contains(true))
        XCTAssertEqual(runtime.value(of: "updateAge"), .int(0))

        runtime.perform(action: try XCTUnwrap(banner.style.onTap), on: banner)
        drainMainQueue()
        XCTAssertEqual(installs, 1)
        XCTAssertNil(element("install-update", in: runtime))
        XCTAssertEqual(runtime.value(of: "updateVisible"), .bool(false))
    }

    func testDefaultUpdateAllowsTimerAging() throws {
        let status = ValuePromise<AuthUpdateLoomLibrary.Phase>(.ready, ignoreRepeated: false)
        let context = AuthUpdateLoomLibrary.Context(status: status.get(), install: {})

        var tick: ((Value) -> Void)?
        var tickCalls = 0
        let libraries = makeLibraries(context: context, tick: { args, update in
            tickCalls += 1
            tick = args.count > 3 && args[3].isTruthy ? update : nil
        })
        let runtime = LoomRuntime(document: try loadDocument(),
                                  environment: DefaultEnvironment(strings: ["Update.UpdateTelegram": "Update Telegram"]),
                                  libraries: libraries, trust: .app)
        runtime.activateSources()
        drainMainQueue()

        let banner = try XCTUnwrap(element("install-update", in: runtime))
        let initial = banner.style.backdrop
        XCTAssertGreaterThan(tickCalls, 0)
        tick?(.int(1))
        let important = try XCTUnwrap(element("install-update", in: runtime)).style.backdrop
        XCTAssertNotEqual(important, initial)
    }

    func testMissingUpdateContextKeepsTheBannerHidden() throws {
        let libraries = makeLibraries(context: nil, tick: { _, _ in })
        let runtime = LoomRuntime(document: try loadDocument(),
                                  environment: DefaultEnvironment(strings: ["Update.UpdateTelegram": "Update Telegram"]),
                                  libraries: libraries, trust: .app)
        runtime.activateSources()
        drainMainQueue()
        XCTAssertNil(element("install-update", in: runtime))
        XCTAssertEqual(runtime.value(of: "updateVisible"), .bool(false))
    }
}

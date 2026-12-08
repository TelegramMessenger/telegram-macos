import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SettingsScreenTerminalInsetsTests: XCTestCase {
    private func runtime(_ screen: String, package: String, data: [String: Value]) throws -> LoomRuntime {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let source = packages.appendingPathComponent("\(package)/Sources/\(package)/Loom/\(screen).loom")
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(
            String(contentsOf: source, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
            modules: LoomScreenBuild.moduleFiles(root: source.deletingLastPathComponent())
        )
        return LoomRuntime(document: document, initialState: ["data": .record(data)], libraries: libraries, trust: .app)
    }

    private func layout(_ runtime: LoomRuntime, width: CGFloat) throws -> (scroll: Element, column: Element) {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 120))
        let scroll = try XCTUnwrap(runtime.root.kind == .scroll ? runtime.root : runtime.root.layoutChildren.first { $0.kind == .scroll })
        let column = try XCTUnwrap(scroll.layoutChildren.first?.layoutChildren.first)
        return (scroll, column)
    }

    private func assertEnd(_ runtime: LoomRuntime, file: StaticString = #filePath, line: UInt = #line) throws {
        for width: CGFloat in [400, 720] {
            let (scroll, column) = try layout(runtime, width: width)
            let last = try XCTUnwrap(column.layoutChildren.last { $0.kind != .spacer }, file: file, line: line)
            XCTAssertEqual(scroll.contentSize.height - last.frame.maxY, 20, accuracy: 0.5, file: file, line: line)
        }
    }

    func testDataAndStorageEndsWithOneSectionInsetWithAndWithoutExportHelp() throws {
        for info in ["", "Export your account data to HTML or JSON files."] {
            let runtime = try runtime("settings.data_storage", package: "DataUsageUI", data: [
                "ready": .bool(true), "exportTitle": .string("Export Telegram Data"), "exportInfo": .string(info)
            ])
            runtime.set("loaded", .bool(true))
            try assertEnd(runtime)
        }
    }

    func testAutomaticDownloadEndsWithOneSectionInsetForPhotosAndVideos() throws {
        for video in [false, true] {
            let runtime = try runtime("settings.auto_download", package: "DataUsageUI", data: [
                "ready": .bool(true), "fileSize": video ? .int(1_048_576) : .null,
                "isVideo": .bool(video), "sizeLimits": .list([.int(1_048_576)])
            ])
            try assertEnd(runtime)
        }
    }

    func testNetworkUsageEndsWithOneSectionInsetForLoadedAndClearedStatistics() throws {
        for incoming in [0, 42] {
            let runtime = try runtime("settings.network_usage", package: "DataUsageUI", data: [
                "ready": .bool(true), "items": .list([.record(["id": .string("messages"), "incoming": .int(incoming), "outgoing": .int(0)])])
            ])
            try assertEnd(runtime)
        }
    }

    func testNetworkUsageLoadingHasOnlyTheTwoLegacySectionInsets() throws {
        let runtime = try runtime("settings.network_usage", package: "DataUsageUI", data: ["ready": .bool(false)])
        let (scroll, column) = try layout(runtime, width: 400)
        XCTAssertTrue(column.layoutChildren.allSatisfy { $0.kind == .spacer })
        XCTAssertEqual(column.layoutChildren.map(\.frame.height), [20, 20])
        XCTAssertEqual(scroll.contentSize.height, 40)
    }

    func testPasscodeSettingsEndsWithOneSectionInsetAcrossAvailableControls() throws {
        let variants: [[String: Value]] = [
            ["hasPasscode": .bool(false)],
            ["hasPasscode": .bool(true), "biometric": .bool(true)],
            ["hasPasscode": .bool(true), "walletAvailable": .bool(true), "walletProtection": .record(["enabled": .bool(true), "biometricsEnabled": .bool(true)])]
        ]
        for settings in variants {
            let runtime = try runtime("settings.passcode_settings", package: "PasscodeUI", data: settings.merging(["ready": .bool(true)]) { $1 })
            try assertEnd(runtime)
        }
    }
}

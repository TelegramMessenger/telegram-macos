import XCTest
@testable import FeatureScreensUI

final class CrashRecoveryStateFormattingTests: XCTestCase {
    func testUpdateKindKeys() {
        XCTAssertEqual(CrashRecoveryStateFormatting.kindKey(.appStore), "appStore")
        XCTAssertEqual(CrashRecoveryStateFormatting.kindKey(.website), "website")
        XCTAssertEqual(CrashRecoveryStateFormatting.kindKey(.updater), "updater")
    }

    func testSimpleStatusesProduceOnlyKind() {
        XCTAssertEqual(
            CrashRecoveryStateFormatting.statusFields(.checking) { "\($0) B" },
            CrashRecoveryStatusFields(kind: "checking")
        )
        XCTAssertEqual(
            CrashRecoveryStateFormatting.statusFields(.installing) { "\($0) B" },
            CrashRecoveryStatusFields(kind: "installing")
        )
        XCTAssertEqual(
            CrashRecoveryStateFormatting.statusFields(.upToDate) { "\($0) B" },
            CrashRecoveryStatusFields(kind: "upToDate")
        )
        XCTAssertEqual(
            CrashRecoveryStateFormatting.statusFields(.failed) { "\($0) B" },
            CrashRecoveryStatusFields(kind: "failed")
        )
    }

    func testVersionedStatusesIncludeVersion() {
        XCTAssertEqual(
            CrashRecoveryStateFormatting.statusFields(.preparing(version: "11.2")) { "\($0) B" },
            CrashRecoveryStatusFields(kind: "preparing", version: "11.2")
        )
        XCTAssertEqual(
            CrashRecoveryStateFormatting.statusFields(.readyToInstall(version: "11.2")) { "\($0) B" },
            CrashRecoveryStatusFields(kind: "readyToInstall", version: "11.2")
        )
    }

    func testDownloadingFormatsSizesOnlyWhenTotalIsPositive() {
        var calls: [Int64] = []
        let active = CrashRecoveryStateFormatting.statusFields(.downloading(version: "11.3", current: 512, total: 1024)) {
            calls.append($0)
            return "\($0) B"
        }
        XCTAssertEqual(calls, [512, 1024])
        XCTAssertEqual(
            active,
            CrashRecoveryStatusFields(
                kind: "downloading",
                version: "11.3",
                current: 512,
                total: 1024,
                currentSize: "512 B",
                totalSize: "1024 B"
            )
        )

        calls.removeAll()
        let indeterminate = CrashRecoveryStateFormatting.statusFields(.downloading(version: "11.3", current: 512, total: 0)) {
            calls.append($0)
            return "\($0) B"
        }
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(
            indeterminate,
            CrashRecoveryStatusFields(
                kind: "downloading",
                version: "11.3",
                current: 512,
                total: 0,
                currentSize: "",
                totalSize: ""
            )
        )
    }
}

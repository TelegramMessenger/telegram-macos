import AVFoundation
import ObjectiveC
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramCallsCore

final class DefaultAudioCaptureDeviceTests: XCTestCase {
    func testDeviceScansNeverAskTheSystemToCreateTheDefaultMicrophone() throws {
        let folder = NSTemporaryDirectory() + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let accounts = AccountManager<TelegramAccountManagerTypes>(
            basePath: folder, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {})
        )

        let requested = Atomic<[AVMediaType]>(value: [])
        let record: @convention(block) (AnyObject, NSString) -> AVCaptureDevice? = { _, type in
            _ = requested.modify { $0 + [AVMediaType(rawValue: type as String)] }
            return nil
        }
        let method = try XCTUnwrap(class_getClassMethod(AVCaptureDevice.self, NSSelectorFromString("defaultDeviceWithMediaType:")))
        let original = method_setImplementation(method, imp_implementationWithBlock(record))
        defer { method_setImplementation(method, original) }

        let context = DevicesContext(accounts)
        let updated = expectation(description: "devices resolved")
        updated.assertForOverFulfill = false
        let disposable = context.updater().start(next: { _ in updated.fulfill() })
        defer { disposable.dispose() }
        wait(for: [updated], timeout: 10)

        let types = requested.with { $0 }
        XCTAssertTrue(types.contains(.video))
        XCTAssertFalse(types.contains(.audio))
    }
}

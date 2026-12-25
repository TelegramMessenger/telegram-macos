import XCTest
import Foundation
import BoundedMemory
import DocumentNative
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentNativeHelperTests: XCTestCase {
    func testImageExtensionLookup() {
        XCTAssertTrue(document_extension_is_image("png" as CFString))
        XCTAssertTrue(document_extension_is_image("JPEG" as CFString))
        XCTAssertFalse(document_extension_is_image("txt" as CFString))
        XCTAssertFalse(document_extension_is_image("" as CFString))
    }
}

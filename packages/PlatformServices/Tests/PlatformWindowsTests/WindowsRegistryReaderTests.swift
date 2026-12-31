#if os(Windows)
import Foundation
@testable import PlatformWindows
import WinSDK
import XCTest

final class WindowsRegistryReaderTests: XCTestCase {
    private let folder = #"Software\TelegramRegistryTests-"# + UUID().uuidString, entry = "Value"

    override func tearDown() { RegDeleteTreeW(HKEY_CURRENT_USER, Array(folder.utf16) + [0]) }

    private func write(_ units: [UInt16], type: DWORD) {
        XCTAssertEqual(RegSetKeyValueW(HKEY_CURRENT_USER, Array(folder.utf16) + [0], Array(entry.utf16) + [0], type, units, DWORD(units.count * 2)), ERROR_SUCCESS)
    }

    func testANumberIsReadOnlyFromANumber() {
        let registry = WindowsRegistryReader()
        write([0x41, 0x42], type: DWORD(REG_SZ))
        XCTAssertNil(registry.number(entry, at: folder))
        write([0x5678, 0x1234], type: DWORD(REG_DWORD))
        XCTAssertEqual(registry.number(entry, at: folder), 0x1234_5678)
    }
}
#endif

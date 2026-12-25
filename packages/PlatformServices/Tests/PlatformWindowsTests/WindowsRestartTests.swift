#if os(Windows)
import WinSDK
import XCTest

final class WindowsRestartTests: XCTestCase {
    func testRestartPipeClosesAfterTheParentReleasesItsWriteEnd() throws {
        var readHandle: HANDLE?
        var writeHandle: HANDLE?
        XCTAssertTrue(CreatePipe(&readHandle, &writeHandle, nil, 0))
        let readEnd = try XCTUnwrap(readHandle)
        let writeEnd = try XCTUnwrap(writeHandle)
        defer { CloseHandle(readEnd) }
        XCTAssertTrue(SetHandleInformation(writeEnd, HANDLE_FLAG_INHERIT, 0))
        var flags: DWORD = 0
        XCTAssertTrue(GetHandleInformation(writeEnd, &flags))
        XCTAssertEqual(flags & HANDLE_FLAG_INHERIT, 0)
        var available: DWORD = 0
        XCTAssertTrue(PeekNamedPipe(readEnd, nil, 0, nil, &available, nil))
        XCTAssertEqual(available, 0)
        XCTAssertTrue(CloseHandle(writeEnd))
        var byte: BYTE = 0
        var read: DWORD = 0
        XCTAssertFalse(ReadFile(readEnd, &byte, 1, &read, nil))
        XCTAssertEqual(GetLastError(), DWORD(ERROR_BROKEN_PIPE))
    }
}
#endif

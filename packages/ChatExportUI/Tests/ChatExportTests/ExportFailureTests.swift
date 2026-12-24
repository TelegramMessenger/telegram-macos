import ExportArchive
import XCTest
@testable import ChatExport

final class ExportFailureTests: XCTestCase {
    private func io(_ code: Int32, operation: String = "write") -> ExportArchiveError {
        .io(operation: operation, path: "/export", code: code)
    }

    func testArchiveErrorsNameWhatThePersonCanFix() {
        var kinds: [(ExportArchiveError, ExportFailure.Kind)] = [
            (.lowDiskSpace(available: 1), .lowDiskSpace), (.cancelled, .cancelled),
            (io(ENOSPC), .diskFull),
            (io(EACCES), .permissionDenied), (io(EPERM), .permissionDenied), (io(EROFS), .permissionDenied),
            (.notADirectory("/export"), .folderUnavailable), (io(ENOENT), .folderUnavailable),
            (io(EIO), .creation), (.invalidPassword, .creation), (.crypto(-1), .creation), (.sizeChanged("a"), .creation),
        ]
        #if !os(Windows)
        kinds.append((io(EDQUOT), .diskFull))
        #endif
        for (error, kind) in kinds {
            XCTAssertEqual(ExportFailure(archive: error), ExportFailure(kind), "\(error)")
        }
        XCTAssertEqual(ExportFailure(archive: .insufficientSpace(required: 2, available: 1)), ExportFailure(.insufficientSpace, required: 2, available: 1))
    }

    func testStagingErrorsSeparateTheDiskTheFolderAndTheFiles() {
        XCTAssertEqual(ExportFailure(staging: io(ENOSPC, operation: "mkdir")).kind, .stagingDiskFull)
        #if !os(Windows)
        XCTAssertEqual(ExportFailure(staging: io(EDQUOT)).kind, .stagingDiskFull)
        #endif
        XCTAssertEqual(ExportFailure(staging: io(EACCES, operation: "mkdir")).kind, .stagingFolder)
        XCTAssertEqual(ExportFailure(staging: io(EACCES, operation: "open")).kind, .stagingRead)
        XCTAssertEqual(ExportFailure(staging: .sizeChanged("a")).kind, .stagingRead)
    }
}

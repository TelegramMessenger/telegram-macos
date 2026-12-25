#if os(Windows)
import CRT
import Foundation
import PlatformWindows
import WinSDK
import XCTest

final class WindowsOutputTests: XCTestCase {
    private static let variable = "TELEGRAM_OUTPUT_TEST"

    func testTheProgramWithoutOutput() {
        guard ProcessInfo.processInfo.environment[Self.variable] != nil else { return }
        for (stream, name) in [(stdout, STD_OUTPUT_HANDLE), (stderr, STD_ERROR_HANDLE)] {
            fclose(stream)
            SetStdHandle(name, nil)
        }
        WindowsOutput.prepare()
        let text = Data("text".utf8)
        var files: [FileHandle] = []
        for (stream, descriptor) in [(stdout, Int32(1)), (stderr, 2)] {
            guard _fileno(stream) >= 0, fputs("text", stream) >= 0, fflush(stream) == 0 else { exit(11) }
            for number in Set([_fileno(stream), descriptor]) {
                files.append(FileHandle(fileDescriptor: number, closeOnDealloc: false))
                guard (try? files.last?.write(contentsOf: text)) != nil else { exit(12) }
            }
        }
        exit(10)
    }

    func testAProgramWithoutOutputCanWrite() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["PlatformWindowsTests.WindowsOutputTests/testTheProgramWithoutOutput"]
        process.environment = ProcessInfo.processInfo.environment.merging([Self.variable: "1"]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 10)
    }
}
#endif

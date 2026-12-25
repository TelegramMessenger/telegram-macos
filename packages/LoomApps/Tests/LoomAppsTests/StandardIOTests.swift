#if compiler(>=6.2)
import Foundation
#if canImport(Glibc)
import Glibc
#endif
import PlatformServices
import Testing

@Test func standardIOReservesTheOriginalOutputForTheChannel() async {
    await #expect(processExitsWith: .success) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let file = open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        guard file >= 3, unlink(path) == 0, dup2(file, STDIN_FILENO) >= 0, dup2(file, STDOUT_FILENO) >= 0 else { exit(1) }
        let directory = open(".", O_RDONLY | O_DIRECTORY)
        let pipe = Pipe()
        signal(SIGPIPE, SIG_DFL)
        let (saved, closed) = Platform.makeStandardIOChannel(orExitWith: 70) { input, output -> Int32? in
            guard input == STDIN_FILENO else { return nil }
            FileHandle(fileDescriptor: output).write(Data("channel".utf8))
            return output
        }
        guard directory >= 3, closed == 2,
              fcntl(file, F_GETFD) == -1, fcntl(directory, F_GETFD) == -1, fcntl(saved, F_GETFD) == -1,
              fcntl(pipe.fileHandleForWriting.fileDescriptor, F_GETFD) >= 0, fcntl(STDERR_FILENO, F_GETFD) >= 0 else { exit(1) }
        raise(SIGPIPE)
        FileHandle.standardOutput.write(Data("ordinary".utf8))
        FileHandle.standardInput.seek(toFileOffset: 0)
        guard FileHandle.standardInput.readDataToEndOfFile() == Data("channel".utf8) else { exit(1) }
    }
}

@Test func standardIOExitsWhenChannelCreationFails() async throws {
    let result = try await #require(processExitsWith: .exitCode(70), observing: [\.standardErrorContent]) {
        let null = open("/dev/null", O_RDWR)
        guard null >= 0, dup2(null, STDIN_FILENO) >= 0, dup2(null, STDOUT_FILENO) >= 0 else { exit(1) }
        if null > STDERR_FILENO { close(null) }
        _ = Platform.makeStandardIOChannel(orExitWith: 70) { _, _ -> Void? in
            FileHandle.standardError.write(Data("factory".utf8))
            return nil
        }
    }
    #expect(result.standardErrorContent == Array("factory".utf8))
}
#endif

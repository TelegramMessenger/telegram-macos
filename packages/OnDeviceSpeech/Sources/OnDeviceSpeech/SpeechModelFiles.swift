import Foundation

public final class SpeechModelFiles: @unchecked Sendable {
    private struct FileIdentity: Hashable {
        let device: dev_t
        let inode: ino_t

        init(_ file: FileHandle) throws {
            var info = stat()
            guard fstat(file.fileDescriptor, &info) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    public struct Identity: Hashable {
        private let recognizer: FileIdentity
        private let voiceDetector: FileIdentity

        fileprivate init(recognizer: FileHandle, voiceDetector: FileHandle) throws {
            self.recognizer = try FileIdentity(recognizer)
            self.voiceDetector = try FileIdentity(voiceDetector)
        }
    }

    public let recognizer: FileHandle
    public let voiceDetector: FileHandle
    public let identity: Identity

    init(recognizer: URL, voiceDetector: URL) throws {
        self.recognizer = try FileHandle(forReadingFrom: recognizer)
        self.voiceDetector = try FileHandle(forReadingFrom: voiceDetector)
        self.identity = try Identity(recognizer: self.recognizer, voiceDetector: self.voiceDetector)
    }
}

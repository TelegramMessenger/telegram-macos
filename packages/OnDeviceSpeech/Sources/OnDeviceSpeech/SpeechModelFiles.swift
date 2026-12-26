import Foundation
import PlatformServices
#if os(Windows)
import BoundedInflate
import WinSDK
#else
import SpeechNative
#endif

public final class SpeechModelFiles: @unchecked Sendable {
    private struct FileIdentity: Hashable {
        #if os(Windows)
        let volume: DWORD
        let index: UInt64

        init(_ file: FileHandle) throws {
            var info = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(file._handle, &info) else { throw CocoaError(.fileReadUnknown) }
            volume = info.dwVolumeSerialNumber
            index = UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow)
        }
        #else
        let device: dev_t
        let inode: ino_t

        init(_ file: FileHandle) throws {
            var info = stat()
            guard fstat(file.fileDescriptor, &info) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            device = info.st_dev
            inode = info.st_ino
        }
        #endif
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
        self.recognizer = try Self.open(recognizer)
        self.voiceDetector = try Self.open(voiceDetector)
        self.identity = try Identity(recognizer: self.recognizer, voiceDetector: self.voiceDetector)
    }

    private static func open(_ url: URL) throws -> FileHandle {
        guard let file = Platform.current.regularFiles.openReadOnly(url.path, maximumBytes: .max, followLinks: true) else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }

    static func unpack(_ source: URL, to destination: URL, maximumSize: Int = 256 * 1024 * 1024) -> Bool {
        #if os(Windows)
        guard let packed = try? Data(contentsOf: source, options: .mappedIfSafe), packed.count <= maximumSize,
              let model = packed.starts(with: [0x1f, 0x8b])
                ? BoundedInflate.decompress(Array(packed), in: 0 ..< packed.count, format: .gzip, maximumOutputSize: maximumSize).map({ Data($0) }) : packed,
              !model.isEmpty else { return false }
        return (try? model.write(to: destination, options: .withoutOverwriting)) != nil
        #else
        return telegram_speech_unpack(source.path, destination.path, maximumSize)
        #endif
    }
}

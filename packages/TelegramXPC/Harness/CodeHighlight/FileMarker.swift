import BoundedMemory
import Darwin
import IOSurface

final class FileMarker: CodeHighlightRequestMarker {
    static let fatalSignals: [Int32] = [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP, SIGSYS]
    static var sharedCrashHandler: (@convention(c) (Int32) -> Void)?
    static var marked: FileMarker?

    private let file: Int32
    private let word: BoardWord

    init(path: String) {
        file = open(path, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        guard file >= 0, ftruncate(file, 4096) == 0,
              let surface = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64]),
              let word = BoardWord(surface, offset: 0) else { _exit(65) }
        self.word = word
        value = 0
    }

    deinit { close(file) }

    var value: UInt32 {
        get {
            var stored: UInt32 = 0
            guard pread(file, &stored, 4, 0) == 4 else { _exit(65) }
            return stored
        }
        set {
            word.value = newValue
            var stored = newValue
            guard pwrite(file, &stored, 4, 0) == 4 else { _exit(65) }
        }
    }

    func withCrashMarker<T>(_ body: () -> T) -> T {
        let previous = FileMarker.marked
        FileMarker.marked = self
        defer { FileMarker.marked = previous }
        return word.withCrashMarker(body)
    }

    func copyWordToFile() {
        var stored = word.value
        _ = pwrite(file, &stored, 4, 0)
    }

    static func mirrorCrashesToFiles() {
        for number in fatalSignals {
            var mirror = sigaction()
            mirror.__sigaction_u = __sigaction_u(__sa_handler: { number in
                FileMarker.sharedCrashHandler?(number)
                FileMarker.marked?.copyWordToFile()
            })
            mirror.sa_flags = SA_ONSTACK
            sigemptyset(&mirror.sa_mask)
            var shared = sigaction()
            guard sigaction(number, &mirror, &shared) == 0 else { _exit(68) }
            sharedCrashHandler = shared.__sigaction_u.__sa_handler
        }
    }
}

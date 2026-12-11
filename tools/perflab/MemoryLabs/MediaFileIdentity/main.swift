import Darwin
import Foundation

let args = CommandLine.arguments
guard args.count == 4 || args.count == 5 else {
    fatalError("Usage: MediaFileIdentity encrypt PLAIN ENCRYPTED | run DIRECTORY WORKERS PASSES")
}

let files = FileManager.default
let directory = URL(fileURLWithPath: args[2])
let names = try files.contentsOfDirectory(atPath: directory.path).sorted()
precondition(!names.isEmpty)

let key = MediaBoxEncryptionKey(id: 1, key: Data(repeating: 19, count: 32))!
let encryption = MediaBoxEncryption()
encryption.keyProvider = { key }
encryption.encryptsWrites = true

func hold(_ phase: String) {
    guard let value = ProcessInfo.processInfo.environment["MEDIA_IDENTITY_HOLD"], let seconds = UInt32(value) else { return }
    print("\(phase) pid=\(getpid())")
    fflush(stdout)
    sleep(seconds)
}

if args[1] == "encrypt", args.count == 4 {
    let target = URL(fileURLWithPath: args[3])
    let cipher = encryption.writeCipher()!
    for name in names {
        let source = directory.appendingPathComponent(name)
        let destination = target.appendingPathComponent(name)
        precondition(encryption.encryptFile(from: source.path, to: destination.path, cipher: cipher))
    }
} else if args[1] == "run", args.count == 5, let workers = Int(args[3]), workers > 0, let passes = Int(args[4]), passes > 0 {
    let encrypted = directory.deletingLastPathComponent().lastPathComponent == "encrypted"
    MediaBoxEncryptionRegistry.register(basePath: directory.path, encryption: encryption)
    let inputs = names.map { name -> (path: String, size: Int64, identity: String) in
        let parts = name.split(separator: "-")
        precondition(parts.count == 3 && parts[2].count == 64)
        return (directory.appendingPathComponent(name).path, Int64(parts[1])!, "content:" + parts[2])
    }
    let first = inputs.first!
    precondition(MediaBoxContent.reader(path: first.path)?.isEncrypted == encrypted)
    let cancelled = MediaDecodeOpenCancellation()
    cancelled.cancel()
    precondition(IsolatedMediaFileInput(path: first.path, cancellation: cancelled) == nil)

    let ready = DispatchGroup()
    let start = DispatchSemaphore(value: 0)
    let finished = DispatchGroup()
    for worker in 0 ..< workers {
        ready.enter()
        finished.enter()
        Thread.detachNewThread {
            ready.leave()
            start.wait()
            for _ in 0 ..< passes {
                for index in stride(from: worker, to: inputs.count, by: workers) {
                    let item = inputs[index]
                    let input = IsolatedMediaFileInput(path: item.path)
                    if item.size == 0 {
                        precondition(input == nil)
                    } else {
                        precondition(input?.size == item.size && input?.identity == item.identity, item.path)
                    }
                }
            }
            finished.leave()
        }
    }
    ready.wait()
    hold("before")
    for _ in 0 ..< workers { start.signal() }
    finished.wait()
    hold("closed")
    print("verified \(inputs.count * passes) opens with \(workers) workers")
} else {
    fatalError("invalid mode or arguments")
}
withExtendedLifetime(encryption) {}

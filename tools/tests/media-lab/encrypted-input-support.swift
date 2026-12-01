import Foundation
import CommonCrypto

protocol MediaDecodeInputXPC: AnyObject {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void)
}

enum MediaDecodeError: Error { case unavailable, rejected }
struct MediaDecodeStream {
    let identity: String
    let data: Data
    let descriptor: Bool
}

final class MediaDecodeClient {
    func open(path: String, audio: Bool, hardware: Bool, ignoreEditList: Bool, prefetchVideo: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        precondition(!Thread.isMainThread)
        completion(.success(MediaDecodeStream(identity: path, data: try! Data(contentsOf: URL(fileURLWithPath: path)), descriptor: true)))
    }

    func open(input: MediaDecodeInputXPC, size: Int64, identity: String, audio: Bool, hardware: Bool, ignoreEditList: Bool, prefetchVideo: Bool, completion: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
        precondition(!Thread.isMainThread)
        precondition(input is IsolatedMediaFileInput && !audio && !hardware && ignoreEditList && prefetchVideo)
        input.read(-1, count: 1) { precondition($0 == nil) }
        input.read(0, count: Int32(IsolatedMediaFileInput.maximumRead + 1)) { precondition($0 == nil) }
        var bytes = Data()
        func read() {
            input.read(Int64(bytes.count), count: 32768) { data in
                precondition(!Thread.isMainThread)
                guard let data else { completion(.failure(.rejected)); return }
                if data.isEmpty {
                    precondition(Int64(bytes.count) == size)
                    completion(.success(MediaDecodeStream(identity: identity, data: bytes, descriptor: false)))
                } else {
                    bytes.append(data)
                    read()
                }
            }
        }
        read()
    }
}

func opened(_ path: URL) -> MediaDecodeStream {
    let done = DispatchSemaphore(value: 0)
    var result: Result<MediaDecodeStream, MediaDecodeError>?
    mediaLabOpenIsolatedMedia(client: MediaDecodeClient(), path: path.path, audio: false, hardware: false, ignoreEditList: true, prefetchVideo: true) {
        result = $0
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 5) == .success)
    return try! result!.get()
}

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let encrypted = MediaLabEncryption(directory: directory.appendingPathComponent("box").path)
try! FileManager.default.createDirectory(at: directory.appendingPathComponent("box"), withIntermediateDirectories: true)
let path = directory.appendingPathComponent("box/sticker.webm")
let original = Data((0 ..< IsolatedMediaFileInput.maximumRead * 2 + 43).map { UInt8($0 % 251) })
precondition(MediaBoxContent.write(original, to: path.path))
precondition(MediaBoxContent.isProtected(path: path.path) && MediaBoxContent.isEncrypted(path: path.path))
let ciphertext = try! Data(contentsOf: path)
precondition(ciphertext != original)
let first = opened(path)
precondition(first.data == original && !first.descriptor)
var digest = [UInt8](repeating: 0, count: 32)
original.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG($0.count), &digest) }
precondition(first.identity == "content:" + digest.map { String(format: "%02x", $0) }.joined())
let replacement = MediaLabEncryption(directory: directory.appendingPathComponent("other-box").path)
try! FileManager.default.createDirectory(at: directory.appendingPathComponent("other-box"), withIntermediateDirectories: true)
let downloadedAgain = directory.appendingPathComponent("other-box/new-sticker.webm")
precondition(MediaBoxContent.write(original, to: downloadedAgain.path))
precondition(try! Data(contentsOf: downloadedAgain) != ciphertext)
precondition(opened(downloadedAgain).identity == first.identity)
var changed = original
changed[changed.count / 2] ^= 1
precondition(MediaBoxContent.write(changed, to: downloadedAgain.path))
precondition(opened(downloadedAgain).identity != first.identity)
let plain = directory.appendingPathComponent("plain.webm")
try! original.write(to: plain)
let plaintext = opened(plain)
precondition(plaintext.data == original)
precondition(plaintext.identity == first.identity, "Plaintext and encrypted bytes must share the quarantine key")
let migrating = directory.appendingPathComponent("box/migrating.webm")
try! original.write(to: migrating)
let beforeMigration = opened(migrating)
func quarantineKey(_ stream: MediaDecodeStream) -> String { MediaDecodeInput.digest(Data(("resource:" + stream.identity).utf8)) }
let journal = directory.appendingPathComponent("quarantine")
var policy = MediaDecodeFailurePolicy(poisonFile: journal)
policy.record(key: quarantineKey(beforeMigration), marker: 2)
precondition(MediaBoxContent.write(original, to: migrating.path))
precondition(MediaBoxContent.isEncrypted(path: migrating.path))
precondition(opened(migrating).identity == beforeMigration.identity, "Delayed encryption must preserve terminal payload identity")
policy = MediaDecodeFailurePolicy(poisonFile: journal)
precondition(policy.contains(quarantineKey(opened(migrating))))
precondition(policy.contains(quarantineKey(plaintext)))
precondition(!policy.contains(quarantineKey(opened(downloadedAgain))))
let thumbnailPath = directory.appendingPathComponent("box/thumbnail.mp4")
precondition(MediaBoxContent.write(original, to: thumbnailPath.path))
let thumbnailInput = IsolatedMediaThumbnailInput(path: thumbnailPath.path, identity: "encrypted-resource", cancelled: { false })!
let plainThumbnailInput = IsolatedMediaThumbnailInput(path: plain.path, identity: "redownloaded-resource", cancelled: { false })!
precondition(thumbnailInput.identity == plainThumbnailInput.identity)
precondition(MediaBoxContent.write(changed, to: thumbnailPath.path))
let thumbnailRead = DispatchSemaphore(value: 0)
thumbnailInput.read(0, count: 65536) { data in
    precondition(data == original.prefix(65536))
    thumbnailRead.signal()
}
precondition(thumbnailRead.wait(timeout: .now() + 2) == .success)
let beforeGrowth = IsolatedMediaThumbnailInput(path: thumbnailPath.path, identity: "same-resource", cancelled: { false })!
precondition(MediaBoxContent.write(original + Data(repeating: 7, count: 65536), to: thumbnailPath.path))
let afterGrowth = IsolatedMediaThumbnailInput(path: thumbnailPath.path, identity: "same-resource", cancelled: { false })!
precondition(beforeGrowth.resourceIdentity == afterGrowth.resourceIdentity)
precondition(beforeGrowth.identity != afterGrowth.identity)
print("Encrypted thumbnail snapshot, bounded plaintext fingerprint, stable growth identity passed")
withExtendedLifetime((encrypted, replacement)) {}
print("Encrypted production input: full-content SHA256, new envelope, changed middle, bounded callbacks, off-main forwarding, plaintext control passed")

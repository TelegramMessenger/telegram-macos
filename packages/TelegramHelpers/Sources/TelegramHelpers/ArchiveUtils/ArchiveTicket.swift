import ContentDigest
import Foundation
import PlatformServices
import TelegramCore
import TelegramMediaResources

public final class ArchiveTicket {
    public let url: URL
    private var lease: PlatformFileLock?

    private static func digest(_ value: String) -> String { String(SHA256Digest.hexadecimal(SHA256Digest.hash(Data(value.utf8))).prefix(32)) }

    public static func owner(_ account: Account) -> String { digest("\(account.basePath)/\(account.id.int64)") }

    public static func note(_ archive: LocalFileArchiveMediaResource, owner: String, peer: EnginePeer.Id, message: EngineMessage.Id?) -> URL? {
        let folder = URL(fileURLWithPath: archive.path)
        guard peer.namespace != Namespaces.Peer.SecretChat, message == nil || message?.peerId == peer, PlatformFiles.isArchiveFolder(folder),
              archive.matchesStagingDirectory(), let stamp = archive.stagingVersion else { return nil }
        let binding = digest("\(owner)/\(peer.toInt64())/\(archive.randomId)/\(folder.path)/\(stamp)")
        let item = message.map { digest("\(binding)/\($0.peerId.toInt64())/\($0.namespace)/\($0.id)") } ?? "writing"
        return URL(fileURLWithPath: "\(folder.path).\(owner).\(binding).\(item).queued", isDirectory: false)
    }

    public init?(_ note: URL, create: Bool) {
        if create {
            do { try Data().write(to: note, options: .withoutOverwriting) } catch { return nil }
        }
        guard PlatformFiles.kind(note) == .file, let lock = try? PlatformFileLock.hold(note.path) else { return nil }
        (url, lease) = (note, lock)
    }

    public func matches(_ note: URL, transferring: Bool) -> Bool {
        let item = url.deletingPathExtension()
        return (transferring || item.pathExtension == "writing") && item.deletingPathExtension().path == note.deletingPathExtension().deletingPathExtension().path
    }

    public func discard() {
        lease = nil
        PlatformFiles.remove(url)
    }
}

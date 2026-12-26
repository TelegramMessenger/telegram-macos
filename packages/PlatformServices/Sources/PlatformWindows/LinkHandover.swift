#if os(Windows)
import Foundation
import PlatformServices

public final class LinkHandover {
    private let receiver: WindowsLinkReceiver

    public init?(folder: String, received: @escaping ([String]) -> Void, receivedFiles: (([String]) -> Void)? = nil) {
        let files = receivedFiles.map { receive in { (paths: [String]) in DispatchQueue.main.async { receive(paths) } } }
        guard let receiver = WindowsLinkReceiver(folder: folder, receive: { links in DispatchQueue.main.async { received(links) } }, receiveFiles: files) else { return nil }
        self.receiver = receiver
    }

    deinit { receiver.stop() }

    public static func send(_ links: [String], to folder: String) -> Bool { WindowsLinkSender.send(links, folder: folder) }

    public static func sendFiles(_ paths: [String], to folder: String) -> PlatformShareDelivery { WindowsLinkSender.sendFiles(paths, folder: folder) }
}
#endif

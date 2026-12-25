#if os(Windows)
import Foundation

public final class LinkHandover {
    private let receiver: WindowsLinkReceiver

    public init?(folder: String, received: @escaping ([String]) -> Void) {
        guard let receiver = WindowsLinkReceiver(folder: folder, receive: { links in DispatchQueue.main.async { received(links) } }) else { return nil }
        self.receiver = receiver
    }

    deinit { receiver.stop() }

    public static func send(_ links: [String], to folder: String) -> Bool { WindowsLinkSender.send(links, folder: folder) }
}
#endif

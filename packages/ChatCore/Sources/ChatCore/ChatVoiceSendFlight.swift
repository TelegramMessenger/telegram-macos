import Foundation
import FoundationUtils
import LoomUI

public enum ChatSendFlightIds {
    public static let voice = "chat.send.voice"
    public static let text = "chat.send.text"
    public static let media = "chat.send.media"
    public static let handOverTimeout: Double = 1.0
}

public final class ChatVoiceSendFlight {
    private weak var tableView: ChatHistoryViewport?

    public init(tableView: ChatHistoryViewport) {
        self.tableView = tableView
    }

    public func launch(from overlay: any LoomPageView) -> Bool {
        guard let window = tableView?.view.window, let source = overlay.window, let button = overlay.pageRect(id: "overlay.disc"), let blob = overlay.pageRect(id: "overlay.blob"),
              let snapshot = overlay.snapshot(id: "overlay.blob", scale: nil) else { return false }
        let frames = [button, blob].map { window.convertFromScreen(source.convertToScreen(overlay.convert($0, to: nil))) }
        return LoomFlights.launch(LoomFlightLaunch(id: ChatSendFlightIds.voice, frame: frames[0], cornerRadius: frames[0].width / 2, snapshot: snapshot, snapshotFrame: frames[1], parks: true,
                                                   timeout: ChatSendFlightIds.handOverTimeout, drop: .shrink(to: 0.1, duration: 0.3, fadeDuration: 0.18)), in: window)
    }

    public func cancel() {
        LoomFlights.cancel(ChatSendFlightIds.voice, in: tableView?.view.window, animated: true)
    }
}

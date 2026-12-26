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

    public func launch(from overlay: LoomView) -> Bool {
        guard let window = tableView?.view.window, let source = overlay.window, let button = overlay.element(id: "overlay.disc"), let blob = overlay.element(id: "overlay.blob") else { return false }
        let frames = [button, blob].map { window.convertFromScreen(source.convertToScreen(overlay.convert(overlay.rect(of: $0), to: nil))) }
        let controls = ["lock.box", "pause.box", "once.box", "transcribe.box"]
        controls.forEach { overlay.setInteractionHidden(true, id: $0) }
        defer { controls.forEach { overlay.setInteractionHidden(false, id: $0) } }
        guard let snapshot = overlay.snapshot(id: "overlay.blob") else { return false }
        return LoomFlights.launch(LoomFlightLaunch(id: ChatSendFlightIds.voice, frame: frames[0], cornerRadius: frames[0].width / 2, snapshot: snapshot, snapshotFrame: frames[1], parks: true,
                                                   timeout: ChatSendFlightIds.handOverTimeout, drop: .shrink(to: 0.1, duration: 0.3, fadeDuration: 0.18)), in: window)
    }

    public func cancel() {
        LoomFlights.cancel(ChatSendFlightIds.voice, in: tableView?.view.window, animated: true)
    }
}

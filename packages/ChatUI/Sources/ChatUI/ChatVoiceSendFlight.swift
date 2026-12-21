import Foundation
import LoomAppKit; import FoundationUtils
import LoomUI

enum ChatSendFlightIds {
    static let voice = "chat.send.voice"
    static let text = "chat.send.text"
    static let media = "chat.send.media"
    static let handOverTimeout: Double = 1.0
}

final class ChatVoiceSendFlight {
    private weak var tableView: ChatHistoryViewport?

    init(tableView: ChatHistoryViewport) {
        self.tableView = tableView
    }

    func launch(overlay flight: any ChatVoiceFlightOverlay) -> Bool {
        let overlay = flight.view
        guard let tableView = self.tableView, let window = tableView.view.window, overlay.window === window, overlay.superview != nil else {
            return false
        }
        let blob = flight.blobView
        let diameter = blob.centreDiameter
        guard diameter > 0 else { return false }
        blob.stopAnimating()
        overlay.layoutSubtreeIfNeeded()
        let centre = blob.convert(NSMakePoint(blob.bounds.midX, blob.bounds.midY), to: nil)
        let source = NSMakeRect(centre.x - diameter / 2, centre.y - diameter / 2, diameter, diameter)
        let snapshot = overlay.snapshotLayers()
        let launched = LoomFlights.launch(LoomFlightLaunch(id: ChatSendFlightIds.voice, frame: source, cornerRadius: diameter / 2, snapshot: snapshot,
                                                           snapshotFrame: overlay.convert(overlay.bounds, to: nil), parks: true,
                                                           timeout: ChatSendFlightIds.handOverTimeout, drop: .shrink(to: 0.1, duration: 0.3, fadeDuration: 0.18)), in: window)
        if launched {
            overlay.removeFromSuperview()
        }
        return launched
    }

    func cancel() {
        LoomFlights.cancel(ChatSendFlightIds.voice, in: tableView?.view.window, animated: true)
    }
}

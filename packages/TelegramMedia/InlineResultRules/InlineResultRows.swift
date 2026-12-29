import Foundation
import TelegramCore

public let inlineMediaRowHeight: CGFloat = 100

public enum InlineResultRow {
    case restricted(String)
    case switchPeer(EnginePeer.Id, ChatContextResultSwitchPeer)
    case webView(EnginePeer.Id, ChatContextResultWebView)
    case result(ChatContextResultCollection, ChatContextResult)
    case media(ChatContextResultCollection, InputMediaContextRow, index: Int)
}

public func inlineResultRows(_ collection: ChatContextResultCollection?, bot: EnginePeer, width: CGFloat, restriction: String?) -> [InlineResultRow] {
    if let restriction { return [.restricted(restriction)] }
    guard let collection else { return [] }
    var rows: [InlineResultRow] = []
    if let switchPeer = collection.switchPeer { rows.append(.switchPeer(collection.botId, switchPeer)) }
    if let webView = collection.webView { rows.append(.webView(collection.botId, webView)) }
    let hasWidgets = collection.results.contains { if case .widget = $0.message { return true }; return false }
    switch hasWidgets ? .list : collection.presentation {
    case .list:
        rows += collection.results.map { .result(collection, $0) }
    case .media:
        guard let peer = PeerReference(bot._asPeer()) else { break }
        let size = NSSize(width: width, height: inlineMediaRowHeight)
        rows += makeMediaEnties(collection.results, peer: peer, isSavedGifs: false, initialSize: size).enumerated().compactMap { $1.results.isEmpty ? nil : .media(collection, $1, index: $0) }
    }
    return rows
}

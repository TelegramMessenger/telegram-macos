import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore

public struct ShareAITarget: Equatable {
    public let id: Int32
    public let title, status: String, peer: EnginePeer, date: Int32
    public let badge: Bool
    public init(id: Int32, title: String, status: String, peer: EnginePeer, date: Int32, badge: Bool = false) {
        (self.id, self.title, self.status) = (id, title, status)
        (self.peer, self.date, self.badge) = (peer, date, badge)
    }
}

public enum ShareAIContent: Equatable {
    case messages([EngineMessage.Id])
    case text(String)
}

public enum ShareAITargets {
    public static let folderId: Int32 = 1_000_000_002
    public static var list: ((any AccountContextProtocol) -> Signal<[ShareAITarget], NoError>)?
    public static var send: ((any AccountContextProtocol, Int32, ShareAIContent, String) -> Void)?

    public static func matching(_ targets: [ShareAITarget], query: String) -> [ShareAITarget] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return targets.filter { trimmed.isEmpty || $0.title.localizedCaseInsensitiveContains(trimmed) }
    }
}

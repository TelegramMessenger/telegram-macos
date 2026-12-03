import Cocoa
import Localization
import TGUIKit
import SwiftSignalKit
import TelegramContext
import LocalAgent

enum AIAssistantSidebar {
    static let width: CGFloat = 300
    static let visibleLimit = 10
    private static let collapsedKey = "ai_assistant_sidebar_collapsed"

    static var collapsedProjects: Set<String> {
        get {
            return Set(UserDefaults.standard.stringArray(forKey: collapsedKey) ?? [])
        }
        set {
            UserDefaults.standard.set(Array(newValue).sorted(), forKey: collapsedKey)
        }
    }
    static let inset: CGFloat = 8

    static let defaultOrder = ["pinned", "projects", "groups", "recents", "agents", "automations", "tasks", "hooks"]
    private static let orderKey = "ai_assistant_sidebar_order"

    static var sectionOrder: [String] {
        get {
            let saved = (UserDefaults.standard.stringArray(forKey: orderKey) ?? []).filter { defaultOrder.contains($0) }
            var order: [String] = []
            for key in saved where !order.contains(key) {
                order.append(key)
            }
            for (position, key) in defaultOrder.enumerated() where !order.contains(key) {
                let before = defaultOrder[..<position].last { order.contains($0) }
                order.insert(key, at: before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
            }
            return order
        }
        set {
            UserDefaults.standard.set(newValue, forKey: orderKey)
        }
    }

    static func move(_ key: String, before target: String?, in order: [String]) -> [String] {
        guard key != target, order.contains(key) else {
            return order
        }
        var result = order.filter { $0 != key }
        if let target, let index = result.firstIndex(of: target) {
            result.insert(key, at: index)
        } else {
            result.append(key)
        }
        return result
    }
}

typealias AIAssistantAgentSave = (String, String, Bool, @escaping (String?) -> Void) -> Void

func AIAssistantStoreAgent(id: Int?, name: String, instructions: String, callNotes: Bool) -> Signal<LocalAgentCustomAgent, LocalAgentError> {
    return AIAssistantService.shared.perform { $0.saveAgent(id: id, name: name, instructions: instructions) }
        |> deliverOnMainQueue
        |> map { saved in
            if callNotes {
                AIAssistantCallListener.setAgent(saved)
            } else if AIAssistantCallListener.agentId == saved.id {
                AIAssistantCallListener.setAgent(nil)
            }
            return saved
        }
}

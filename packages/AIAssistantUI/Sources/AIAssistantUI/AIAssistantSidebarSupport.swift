import Foundation
import SwiftSignalKit
import LocalAgent

enum AIAssistantSidebar {
    private static let collapsedKey = "ai_assistant_sidebar_collapsed"

    static var collapsedProjects: Set<String> {
        get {
            return Set(UserDefaults.standard.stringArray(forKey: collapsedKey) ?? [])
        }
        set {
            UserDefaults.standard.set(Array(newValue).sorted(), forKey: collapsedKey)
        }
    }

    private static let orderKey = "ai_assistant_sidebar_order"

    static var savedSectionOrder: [String] {
        get {
            UserDefaults.standard.stringArray(forKey: orderKey) ?? []
        }
        set {
            UserDefaults.standard.set(newValue, forKey: orderKey)
        }
    }
}

typealias AIAssistantAgentSave = (String, String, Bool, @escaping (LocalAgentError?) -> Void) -> Void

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

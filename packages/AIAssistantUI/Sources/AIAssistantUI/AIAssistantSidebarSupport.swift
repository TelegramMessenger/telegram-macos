import Cocoa
import Localization
import TGUIKit
import SwiftSignalKit
import TelegramContext
import LocalAgent

enum AIAssistantSidebar {
    static let width: CGFloat = 300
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

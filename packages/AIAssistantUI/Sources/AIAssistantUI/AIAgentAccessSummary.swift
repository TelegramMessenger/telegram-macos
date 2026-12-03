import Localization
import LocalAgent

extension AIAgentAccess.Level {
    var title: String {
        switch self {
        case .full:
            return L.aiAssistant.safetyControllerCanAct
        case .ask:
            return L.aiAssistant.safetyControllerAskBeforeEveryChange
        case .readOnly:
            return L.aiAssistant.safetyControllerReadOnly
        }
    }
}

func accessSummary(_ access: AIAgentAccess) -> String {
    let scope = access.folders.isEmpty ? L.aiAssistant.safetyControllerAllChats : L.aiAssistant.safetyControllerFolders(access.folders.count)
    return access.level == .full ? scope : "\(access.level.title) · \(scope)"
}

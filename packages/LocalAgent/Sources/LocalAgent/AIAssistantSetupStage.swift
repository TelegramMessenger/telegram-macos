import Foundation
import Localization

public struct AIAssistantSetupStage: Equatable {
    public enum Kind: String, Equatable {
        case notRunning
        case unreachable
        case notConnected
        case waitingForApproval
        case chooseModel
        case signInAgain
        case needsSetup
        case settingUp
        case installing
        case starting
        case stopped
        case failed
        case modelNotRunning
        case modelNotLoaded
    }

    public enum Action: Equatable {
        case openHarness(section: String?)
        case connect
    }

    public let kind: Kind
    public let title: String
    public let text: String
    public let progress: Double?
    public let actionTitle: String
    public let action: Action

    public static let grace: TimeInterval = 10

    public static func kind(_ connection: AIAssistantConnection) -> Kind? {
        switch connection {
        case .notRunning:
            return .notRunning
        case .unreachable:
            return .unreachable
        case let .connected(status):
            guard status.paired else {
                return status.pairingRequested ? .waitingForApproval : .notConnected
            }
            guard status.hasKey else {
                return status.signInEnded ? .signInAgain : .chooseModel
            }
            switch status.phase {
            case .notProvisioned:
                return .needsSetup
            case .provisioning:
                return .settingUp
            case .installingPlugin:
                return .installing
            case .starting:
                return .starting
            case .ready:
                if let model = status.localModel, !model.reachable {
                    return model.isRunning ? .modelNotLoaded : .modelNotRunning
                }
                return status.ready ? nil : .starting
            case .stopped:
                return .stopped
            case .failed:
                return .failed
            }
        }
    }

    public static func waitsForGrace(_ kind: Kind) -> Bool {
        switch kind {
        case .starting, .unreachable, .installing, .notRunning, .modelNotRunning, .modelNotLoaded:
            return true
        default:
            return false
        }
    }

    public static func from(_ connection: AIAssistantConnection, since: Date, now: Date = Date()) -> AIAssistantSetupStage? {
        guard let kind = kind(connection) else {
            return nil
        }
        if waitsForGrace(kind), now.timeIntervalSince(since) < grace {
            return nil
        }
        return make(kind, status: connection.status)
    }

    static func make(_ kind: Kind, status: LocalAgentStatus?) -> AIAssistantSetupStage {
        let detail = status?.detail.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch kind {
        case .notRunning:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageNotRunning, text: L.aiAssistant.setupStageNotRunningInfo, progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: nil))
        case .unreachable:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageUnreachable, text: L.aiAssistant.setupStageUnreachableInfo, progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: nil))
        case .notConnected:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageConnectDictator, text: L.aiAssistant.setupStageConnectInfo, progress: nil, actionTitle: L.aiAssistant.setupStageConnect, action: .connect)
        case .waitingForApproval:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageApproveConnection, text: L.aiAssistant.setupStageApproveConnectionInfo, progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: nil))
        case .chooseModel:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageChooseModel, text: L.aiAssistant.setupStageChooseModelInfo, progress: nil, actionTitle: L.aiAssistant.setupStageChooseModelAction, action: .openHarness(section: "model"))
        case .signInAgain:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageSignInAgain, text: L.aiAssistant.setupStageSignInAgainInfo, progress: nil, actionTitle: L.aiAssistant.setupStageSignIn, action: .openHarness(section: "model"))
        case .needsSetup:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageSetUpComputer, text: L.aiAssistant.setupStageSetUpComputerInfo, progress: nil, actionTitle: L.aiAssistant.setupStageSetUp, action: .openHarness(section: "computer"))
        case .settingUp:
            let step = detail.isEmpty ? L.aiAssistant.setupStageFirstSetupInfo : detail + L.aiAssistant.setupStageDetailProgress
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageSettingUpComputer, text: step, progress: status?.progress, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: "computer"))
        case .installing:
            let name = detail.hasPrefix("Installing ") ? String(detail.dropFirst("Installing ".count)) : ""
            return AIAssistantSetupStage(kind: kind, title: name.isEmpty ? L.aiAssistant.setupStageInstallingPlugin : L.aiAssistant.setupStageInstallingNamedPlugin(name), text: L.aiAssistant.setupStageInstallingPluginInfo, progress: status?.progress, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: "plugins"))
        case .starting:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageStartingAgent, text: detail.isEmpty ? L.aiAssistant.setupStageStartingAgentInfo : detail + L.aiAssistant.setupStageDetailProgress, progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: nil))
        case .stopped:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageAgentStopped, text: L.aiAssistant.setupStageAgentStoppedInfo, progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: nil))
        case .failed:
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageSetupFailed, text: detail.isEmpty ? L.aiAssistant.setupStageSetupFailedInfo : detail, progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: nil))
        case .modelNotRunning:
            let name = modelName(status)
            return AIAssistantSetupStage(kind: kind, title: L.aiAssistant.setupStageModelNotRunning(name), text: status?.localModel?.problem ?? L.aiAssistant.setupStageStartModelInfo(name), progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: "model"))
        case .modelNotLoaded:
            let name = modelName(status)
            let model = status?.localModel
            let title: String
            if model?.kind == "badAddress" {
                title = L.aiAssistant.setupStageCheckModelAddress(name)
            } else if model?.gateway == true {
                title = model?.kind == "noModel" ? L.aiAssistant.setupStageNoModels(name) : L.aiAssistant.setupStageModelUnavailable(name)
            } else {
                title = L.aiAssistant.setupStageLoadModel(name)
            }
            return AIAssistantSetupStage(kind: kind, title: title, text: model?.problem ?? L.aiAssistant.setupStageModelNotLoadedInfo(name), progress: nil, actionTitle: L.aiAssistant.setupStageOpenDictator, action: .openHarness(section: "model"))
        }
    }

    static func modelName(_ status: LocalAgentStatus?) -> String {
        let name = status?.localModel?.provider.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? L.aiAssistant.setupStageLocalModel : name
    }
}

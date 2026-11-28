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
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageNotRunning, text: strings().aiAssistantSetupStageNotRunningInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: nil))
        case .unreachable:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageUnreachable, text: strings().aiAssistantSetupStageUnreachableInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: nil))
        case .notConnected:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageConnectDictator, text: strings().aiAssistantSetupStageConnectInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageConnect, action: .connect)
        case .waitingForApproval:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageApproveConnection, text: strings().aiAssistantSetupStageApproveConnectionInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: nil))
        case .chooseModel:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageChooseModel, text: strings().aiAssistantSetupStageChooseModelInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageChooseModelAction, action: .openHarness(section: "model"))
        case .signInAgain:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageSignInAgain, text: strings().aiAssistantSetupStageSignInAgainInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageSignIn, action: .openHarness(section: "model"))
        case .needsSetup:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageSetUpComputer, text: strings().aiAssistantSetupStageSetUpComputerInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageSetUp, action: .openHarness(section: "computer"))
        case .settingUp:
            let step = detail.isEmpty ? strings().aiAssistantSetupStageFirstSetupInfo : detail + strings().aiAssistantSetupStageDetailProgress
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageSettingUpComputer, text: step, progress: status?.progress, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: "computer"))
        case .installing:
            let name = detail.hasPrefix("Installing ") ? String(detail.dropFirst("Installing ".count)) : ""
            return AIAssistantSetupStage(kind: kind, title: name.isEmpty ? strings().aiAssistantSetupStageInstallingPlugin : strings().aiAssistantSetupStageInstallingNamedPlugin(name), text: strings().aiAssistantSetupStageInstallingPluginInfo, progress: status?.progress, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: "plugins"))
        case .starting:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageStartingAgent, text: detail.isEmpty ? strings().aiAssistantSetupStageStartingAgentInfo : detail + strings().aiAssistantSetupStageDetailProgress, progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: nil))
        case .stopped:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageAgentStopped, text: strings().aiAssistantSetupStageAgentStoppedInfo, progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: nil))
        case .failed:
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageSetupFailed, text: detail.isEmpty ? strings().aiAssistantSetupStageSetupFailedInfo : detail, progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: nil))
        case .modelNotRunning:
            let name = modelName(status)
            return AIAssistantSetupStage(kind: kind, title: strings().aiAssistantSetupStageModelNotRunning(name), text: status?.localModel?.problem ?? strings().aiAssistantSetupStageStartModelInfo(name), progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: "model"))
        case .modelNotLoaded:
            let name = modelName(status)
            let model = status?.localModel
            let title: String
            if model?.kind == "badAddress" {
                title = strings().aiAssistantSetupStageCheckModelAddress(name)
            } else if model?.gateway == true {
                title = model?.kind == "noModel" ? strings().aiAssistantSetupStageNoModels(name) : strings().aiAssistantSetupStageModelUnavailable(name)
            } else {
                title = strings().aiAssistantSetupStageLoadModel(name)
            }
            return AIAssistantSetupStage(kind: kind, title: title, text: model?.problem ?? strings().aiAssistantSetupStageModelNotLoadedInfo(name), progress: nil, actionTitle: strings().aiAssistantSetupStageOpenDictator, action: .openHarness(section: "model"))
        }
    }

    static func modelName(_ status: LocalAgentStatus?) -> String {
        let name = status?.localModel?.provider.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? strings().aiAssistantSetupStageLocalModel : name
    }
}

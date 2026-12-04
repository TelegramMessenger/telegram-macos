import InputDataUI
import LoomCore
import TelegramContext
import TGUIKit

func AgentPickerController(context: any AccountContextProtocol, service: any AgentService, mode: AgentPickerSession.Mode, configuration: AgentConfiguration) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "peerinfo.agentpicker", bundle: .module), environment: environment, account: context, title: mode.title, state: ["mode": .string(mode.rawValue)], libraries: AgentPickerLoomLibrary.make(service: service, mode: mode, configuration: configuration), meta: mode.loomMeta) as? ModalViewController
}

import Cocoa
import TGUIKit
import GeneralRows
import TelegramTheme
import Localization
import TelegramContext
import LocalAnimations
import TelegramCore

enum AgentProfileRow: Equatable {
    case connection(AgentConnection, selected: Bool)
    case model(String?)
    case effort(EngineAgentEffort)
    case add(hasConnections: Bool)
    case info(hasConnections: Bool)
    case loading
    case retry

    var id: String {
        switch self {
        case let .connection(connection, _): return "connection_\(connection.id)"
        case .model: return "model"
        case .effort: return "effort"
        case .add: return "add"
        case .info: return "info"
        case .loading: return "loading"
        case .retry: return "retry"
        }
    }

    static func rows(_ state: AgentConnectionsState) -> [AgentProfileRow] {
        switch state {
        case .loading: return [.loading]
        case .failed: return [.retry]
        case .unavailable: return []
        case let .loaded(connections):
            guard !connections.items.isEmpty else { return [] }
            var rows = connections.items.map { AgentProfileRow.connection($0, selected: connections.isSelected($0)) }
            if let configuration = connections.configuration {
                rows.append(.model(configuration.displayModel))
                if let effort = configuration.displayEffort {
                    rows.append(.effort(effort))
                }
            }
            if !connections.availableProviders.isEmpty {
                rows.append(.add(hasConnections: true))
            }
            rows.append(.info(hasConnections: true))
            return rows
        }
    }

    func item<Context: AccountContextProtocol>(size: NSSize, stableId: AnyHashable, viewType: GeneralViewType, arguments: UserInfoArguments<Context>, customTheme: GeneralRowItem.Theme?) -> TableRowItem {
        switch self {
        case let .connection(connection, selected):
            return AgentProviderRowItem(size, stableId: stableId, context: arguments.context, provider: connection.provider, type: .selectable(selected), viewType: viewType, action: {
                arguments.selectAgentConnection(connection)
            }, menuItems: {
                [ContextMenuItem(strings().modalDelete, handler: {
                    arguments.removeAgentConnection(connection)
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)]
            }, customTheme: customTheme)
        case let .model(name):
            return PeerInfoActionRowItem(size, stableId: stableId, name: strings().agentProfileRowModel, type: name.map(GeneralInteractedType.nextContext) ?? .next, viewType: viewType, action: { arguments.openAgentPicker(.model) }, customTheme: customTheme)
        case let .effort(effort):
            return PeerInfoActionRowItem(size, stableId: stableId, name: strings().agentProfileRowReasoningEffort, type: .nextContext(effort.agentTitle), viewType: viewType, action: { arguments.openAgentPicker(.effort) }, customTheme: customTheme)
        case let .add(hasConnections):
            return PeerInfoActionRowItem(size, stableId: stableId, name: hasConnections ? strings().agentProfileRowAddAnotherProvider : strings().agentProfileRowAddAPIKey, icon: theme.icons.chat_filter_add, nameStyle: .init(font: .normal(.title), foregroundColor: theme.colors.accent), viewType: viewType, action: arguments.addAgentProvider, customTheme: customTheme)
        case let .info(hasConnections):
            return GeneralTextRowItem(size, stableId: stableId, text: .plain(hasConnections ? strings().agentProfileRowDeleteProviderHint : strings().agentProfileRowSubscriptionRequired), viewType: .textBottomItem, customTheme: customTheme)
        case .loading:
            return PeerInfoActionRowItem(size, stableId: stableId, name: strings().agentProfileRowLoadingProviders, type: .loading, viewType: viewType, enabled: false, customTheme: customTheme)
        case .retry:
            return PeerInfoActionRowItem(size, stableId: stableId, name: strings().agentProfileRowLoadFailed, nameStyle: .init(font: .normal(.title), foregroundColor: theme.colors.accent), viewType: viewType, action: arguments.reloadAgentConnections, customTheme: customTheme)
        }
    }
}

struct AgentProfileEntryStableId: PeerInfoEntryStableId {
    let value: String

    var hashValue: Int { "agent_\(value)".hashValue }

    func isEqual(to: PeerInfoEntryStableId) -> Bool {
        (to as? AgentProfileEntryStableId)?.value == value
    }
}

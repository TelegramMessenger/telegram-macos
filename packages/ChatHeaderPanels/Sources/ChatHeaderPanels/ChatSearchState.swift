import ChatCore
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import LoomApp

struct CSearchContextState: Equatable {
    var inputQueryResult: ChatPresentationInputQueryResult?
    private(set) var tokenState: TokenSearchState = .none
    var peerId: EnginePeer.Id?
    var messages: ([EngineRawMessage], SearchMessagesState?) = ([], nil)
    var totalCount = 0
    var selectedIndex = -1
    var searchState = SearchState(state: .None, request: "")

    mutating func setToken(_ token: TokenSearchState) {
        tokenState = token
        if case .from(_, true) = token { return }
        peerId = nil
    }

    mutating func clearResults() {
        messages = ([], nil)
        totalCount = 0
        selectedIndex = -1
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.messages.0.count == rhs.messages.0.count &&
            lhs.messages.0.elementsEqual(rhs.messages.0, by: isEqualMessages) &&
            lhs.inputQueryResult == rhs.inputQueryResult && lhs.tokenState == rhs.tokenState &&
            lhs.peerId == rhs.peerId && lhs.selectedIndex == rhs.selectedIndex && lhs.totalCount == rhs.totalCount &&
            lhs.searchState == rhs.searchState && lhs.messages.1 == rhs.messages.1
    }
}

final class CSearchInteraction {
    let updates = ValuePipe<(CSearchContextState, ChatPresentationInputQueryResult?, Bool)>()
    private(set) var state: CSearchContextState = CSearchContextState()
    
    func update(animated: Bool = true, _ change: (inout CSearchContextState) -> Void) {
        let oldValue = state
        var updated = oldValue
        change(&updated)
        state = updated
        if oldValue != updated {
            updates.putNext((updated, oldValue.inputQueryResult, animated))
        }
    }

    func reset() {
        update {
            $0.setToken(.none)
            $0.clearResults()
            $0.searchState = SearchState(state: .None, request: "")
        }
    }
    
    var currentMessage: EngineMessage? {
        guard state.messages.0.indices.contains(state.selectedIndex) else { return nil }
        return EngineMessage(state.messages.0[state.selectedIndex])
    }
}

struct SearchStateQuery : Equatable {
    let query: String?
    let state: SearchMessagesState?
}

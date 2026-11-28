import Foundation
import ChatHistoryModel

func composerAfterTopicSwitch(current: ChatInterfaceState, stored: ChatInterfaceState?, carriesComposer: Bool) -> ChatInterfaceState {
    if carriesComposer {
        return current
    }
    return (stored ?? ChatInterfaceState()).withoutEditMessage()
}

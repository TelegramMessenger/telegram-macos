import ChatHistoryModel

func composerAfterTopicSwitch(current: ChatInterfaceState, stored: ChatInterfaceState?, carriesComposer: Bool) -> ChatInterfaceState {
    carriesComposer ? current : stored ?? ChatInterfaceState()
}

func peerCallState(_ state: PeerCallState, applying external: ExternalPeerCallState) -> PeerCallState {
    var state = state
    state.externalState = external
    state.hasExternalState = true
    return state
}

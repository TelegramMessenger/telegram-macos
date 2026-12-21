import SwiftSignalKit

struct PeerCallVideoRequests {
    private var pending: [Bool: Int] = [:]
    private var next: Int = 0
    
    mutating func begin(isIncoming: Bool) -> Int? {
        if self.pending[isIncoming] != nil {
            return nil
        }
        let token = self.next
        self.next += 1
        self.pending[isIncoming] = token
        return token
    }
    
    mutating func complete(isIncoming: Bool, token: Int) -> Bool {
        guard self.pending[isIncoming] == token else {
            return false
        }
        self.pending[isIncoming] = nil
        return true
    }
    
    mutating func cancel(isIncoming: Bool) {
        self.pending[isIncoming] = nil
    }
}

func peerCallState(_ state: PeerCallState, applying external: ExternalPeerCallState) -> PeerCallState {
    var state = state
    state.externalState = external
    state.hasExternalState = true
    return state
}

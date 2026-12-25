import AppWiring
import PeerMediaUI

func installPeerMediaUIHooks() {
    var hooks = peerMediaHooks()
    hooks.profileColors = peerMediaProfileColors
    PeerMediaUIHooks.install(hooks)
}

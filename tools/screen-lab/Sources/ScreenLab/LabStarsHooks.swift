import AppKit
import StarsUI

enum LabStarsHooks {
    static func install() {
        StarsHooks.install(StarsHooks())
    }
}

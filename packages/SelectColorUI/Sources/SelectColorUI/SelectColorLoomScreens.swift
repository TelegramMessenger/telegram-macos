import InputDataUI
import Postbox

public enum SelectColorLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("settings.selectcolor.parent", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context,
                  let peer = arguments.native("peer", as: Peer.self) else {
                return nil
            }
            let callback = arguments.native("callback", as: SelectColorCallback.self)
            let parent = SelectColorParentLoomLibrary.make(context: context, peer: peer, callback: callback)
            return LoomScreenConfiguration(
                libraries: parent.libraries,
                configure: { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    screen.sectionControllers = parent.controllers
                    screen.sectionsBarFactory = parent.bar
                }
            )
        }
    }
}

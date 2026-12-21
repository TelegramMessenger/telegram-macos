import InputDataUI
import Postbox

public enum SelectColorLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("settings.selectcolor", bundle: .module, requiresAccount: true) { environment, arguments in
            if let session = arguments.native("session", as: SelectColorSession.self) {
                return session.makeScreen(environment: environment)
            }
            guard let context = arguments.context, let peer = arguments.native("peer", as: Peer.self) ?? context.myPeer else { return nil }
            return SelectColorSession(context: context, source: SelectColorSource(peer: peer), destination: .profile).makeScreen(environment: environment)
        }
        LoomScreenRegistry.registerScreen("settings.selectcolor.parent", bundle: .module, requiresAccount: true) { environment, arguments in
            guard let context = arguments.context,
                  let peer = arguments.native("peer", as: Peer.self) else {
                return nil
            }
            let source = SelectColorSource(peer: peer)
            let profile = SelectColorSession(context: context, source: source, destination: .profile)
            let name = SelectColorSession(context: context, source: source, destination: .name, profile: profile)
            guard let profilePage = LoomScreens.controller("settings.selectcolor", environment: environment, account: context, native: ["session": profile]) as? LoomScreenController,
                  let namePage = LoomScreens.controller("settings.selectcolor", environment: environment, account: context, native: ["session": name]) as? LoomScreenController else { return nil }
            return LoomScreenConfiguration(
                layers: namePage.layers,
                images: namePage.images,
                configure: { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    _ = screen.hostObject("profile.colors") { name }
                    screen.sectionControllers = [profilePage, namePage]
                    screen.sectionsBarFactory = {
                        $0.makeSectionsBar(source: .bundled(id: "settings.selectcolor.tabs", bundle: .module))
                    }
                }
            )
        }
    }
}

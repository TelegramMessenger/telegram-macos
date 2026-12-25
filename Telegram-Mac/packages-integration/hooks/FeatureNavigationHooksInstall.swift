import AppWiring
import FeatureNavigation
import FeatureScreensUI
import LoomUI

func installFeatureNavigationHooks() {
    var hooks = featureNavigationHooks()
    hooks.isEmptyChatController = isEmptyChatPane
    hooks.emptyChatTakesTyping = { PluginMount.emptyPane($0)?.page?.takeTyping() ?? false }
    hooks.requestUserLocation = LocationNavigation.requestLocation
    FeatureNavigationHooks.install(hooks)
}

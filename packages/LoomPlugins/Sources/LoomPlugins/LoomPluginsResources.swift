import Foundation

enum LoomPluginsResources {
    static let bundle: Bundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("LoomPlugins_LoomPlugins.bundle")) } ?? Bundle.module
}

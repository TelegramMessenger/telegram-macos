#if !APP_STORE
import Foundation
import LoomDeveloperBridge
import LoomPlugins
@_spi(LoomTools) import LoomUI

public enum LoomDeveloperInspection {
    public static func preview(_ package: LoomPluginPackage, screenshot: Bool, params: [String: String] = [:]) throws -> [String: Any] {
        let sandbox = try StudioSandbox(package: package)
        let rendering = try sandbox.render(entryID: nil, dark: false, size: CGSize(width: 360, height: 480))
        defer { rendering.session.cancel() }
        if screenshot {
            guard let png = LoomPlatformView.withSoftwareSnapshot({ rendering.view.snapshotPNG(scale: 2) }), png.count <= DeveloperWire.fileLimit else {
                throw StudioError("The preview could not be captured within 4 MiB")
            }
            return ["mimeType": "image/png", "base64": png.base64EncodedString()]
        }
        let rows = rendering.view.agentTree(limit: 400, details: true, element: params["element"], question: params["question"], tokens: params["tokens"].flatMap(Int.init) ?? 8000)
        return ["elements": rows]
    }
}
#endif

import Foundation
import LoomCore
import LoomUI

let aiAssistantLoomModules: LoomModuleResolver = {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<4 { root.deleteLastPathComponent() }
    return LoomModules.fileResolver(root: root.appendingPathComponent("AIAssistantUI/Sources/AIAssistantUI/Loom"))
}()

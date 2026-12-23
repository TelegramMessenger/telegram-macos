import Foundation
import LoomCore
import PlatformServices
import FoundationUtils
import ObjcUtils

public extension CGImage {
    func saveToFile(_ path:String) -> Bool {
        guard let data = Platform.current.pngData(self) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
    
    var blurred: CGImage {
        blurredMediaImage(self, size: size.multipliedByScreenScale().aspectFitted(CGSize(width: 50, height: 50)), strong: true)!
    }
}

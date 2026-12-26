import Foundation
import LoomCore
import PlatformServices
import FoundationUtils

public extension LoomPixelImage {
    func saveToFile(_ path:String) -> Bool {
        guard let data = Platform.current.pngData(self) else { return false }
        return (try? PlatformFiles.store(data, to: URL(fileURLWithPath: path))) != nil
    }
    
    var blurred: LoomPixelImage {
        blurredMediaImage(self, size: size.multipliedByScreenScale().aspectFitted(CGSize(width: 50, height: 50)), strong: true)!
    }
}

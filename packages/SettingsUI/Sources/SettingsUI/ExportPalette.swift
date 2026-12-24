import InputDataUI; import FeatureNavigation
import Foundation
import LoomCore; import LoomUI; import PlatformServices
import ColorPalette

public func exportPalette(palette: ColorPalette, completion:((String?)->Void)? = nil) -> Void {
    let string = palette.toString
    let temp = NSTemporaryDirectory() + "tmac.palette"
    try? string.write(to: URL(fileURLWithPath: temp), atomically: true, encoding: .utf8)
    FeatureFilePanelsHooks.savePanel(file: temp, ext: "palette", for: InputDataUIHooks.shared.mainWindow(), defaultName: "\(palette.name).palette", completion: completion)
}

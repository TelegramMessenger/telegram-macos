import Cocoa
import TGUIKit
import ColorPalette

public func exportPalette(palette: ColorPalette, completion:((String?)->Void)? = nil) -> Void {
    let string = palette.toString
    let temp = NSTemporaryDirectory() + "tmac.palette"
    try? string.write(to: URL(fileURLWithPath: temp), atomically: true, encoding: .utf8)
    SettingsHooks.shared.saveFilePanel(temp, "palette", mainWindow, "\(palette.name).palette", completion)
}

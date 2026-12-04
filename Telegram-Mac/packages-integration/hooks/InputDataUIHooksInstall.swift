import Cocoa
import InputDataUI
import InputTextView
import TGUIKit
import InAppSettings
import AlertsUI

func installTooltipBodyHooks() {
    TooltipBodyDefaults.make = LoomPlainTooltip.makeDefaultBody
}

func installInputDataUIHooks() {
    installProgressModalLoom()
    InputDataUIHooks.install(InputDataUIHooks(
        checkSendingAbility: { FastSettings.checkSendingAbility(for: $0) },
        mainWindow: { mainWindow },
        detectExternalURL: { candidate in
            let attributed = NSMutableAttributedString(string: candidate)
            attributed.detectLinks(type: [.Links])
            var url: String?
            attributed.enumerateAttribute(.link, in: attributed.range, options: [], using: { value, range, stop in
                if range == attributed.range, let value = value as? inAppLink, case let .external(link, _) = value {
                    url = link
                }
                stop.pointee = ObjCBool(url != nil)
            })
            return url
        },
        loomEnvironment: { telegramLoomEnvironment($0) },
        globalLinkExecutor: { globalLinkExecutor },
        hostingInputSuffixText: { LoomInputControl.hostingSuffixText(in: $0, fieldID: $1) }
    ))
}

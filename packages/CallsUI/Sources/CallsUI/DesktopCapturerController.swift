import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TGUIKit

func DesktopCapturerController(
    environment: LoomUIEnvironment,
    account: (any AccountContextProtocol)?,
    initialState: [String: Value],
    libraries: LoomLibraries,
    media: LoomNativeControlFactory?,
    onResult: ((Value) -> Void)? = nil
) -> ViewController? {
    LoomScreens.make(.bundled(id: "calls.desktopcapturer", bundle: .module), environment: environment, account: account, state: initialState, libraries: libraries, media: media, onResult: onResult)
}

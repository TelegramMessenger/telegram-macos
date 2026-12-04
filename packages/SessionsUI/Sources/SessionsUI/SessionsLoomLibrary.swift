import Cocoa
import ApiCredentials
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomCore

let renamedDeviceModel = ValuePromise<String?>(nil, ignoreRepeated: true)

public enum SessionsLoomLibrary {
    static func renameDeviceState() -> [String: Value] {
        var state: [String: Value] = ["limit": .int(ApiEnvironment.deviceModelMaxLength)]
        state["name"] = ApiEnvironment.customDeviceModel.map(Value.string)
        return state
    }

    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("device.systemName") { _, _, update in
            update(.string(ApiEnvironment.systemDeviceModel ?? ""))
            return {}
        }
        libraries.implementAction("device.rename") { args, call in
            ApiEnvironment.customDeviceModel = args.first?.text
            guard let saved = ApiEnvironment.customDeviceModel ?? ApiEnvironment.systemDeviceModel, let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else {
                return
            }
            weak var context = screen.account as? AccountContextProtocol
            screen.afterDisappear = {
                renamedDeviceModel.set(saved)
                context?.activeSessionsContext.loadMore()
            }
        }
    }
}

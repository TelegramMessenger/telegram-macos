import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public protocol AppAccountContext: AccountContextProtocol, LoomUIContextProviding {
    var loomAppData: LoomAppDataAccountBackend { get }
    var mediaContentSettings: ValuePromise<ContentSettingsConfiguration> { get }
    func updateGlobalPeer()
}

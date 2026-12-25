import ChatMessageContent
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public protocol AppAccountContext: AccountContextProtocol, DiceCacheContextProviding, LoomUIContextProviding {
    var loomAppData: LoomAppDataAccountBackend { get }
    var mediaContentSettings: ValuePromise<ContentSettingsConfiguration> { get }
    func updateGlobalPeer()
}

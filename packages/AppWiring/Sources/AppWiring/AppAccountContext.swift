import ChatMessageContent
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

public protocol AppAccountContext: AccountContextProtocol, DiceCacheContextProviding, LoomUIContextProviding, LoomAppDataAccountProviding {
    var mediaContentSettings: ValuePromise<ContentSettingsConfiguration> { get }
    func updateGlobalPeer()
}

import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import LoomUI; import PlatformServices

public struct TelegramUtilsHooks {
    public let isLite: (LiteModeKey) -> Bool
    public let topicFile: ((String, Int32, Bool) -> TelegramMediaFile)?
    public let topicImage: ((String, Int32) -> Signal<ImageDataTransformation, NoError>)?
    public let generalTopicImage: ((LocalBundleResource, CGFloat) -> Signal<ImageDataTransformation, NoError>)?

    public init(isLite: @escaping (LiteModeKey) -> Bool, topicFile: ((String, Int32, Bool) -> TelegramMediaFile)? = nil, topicImage: ((String, Int32) -> Signal<ImageDataTransformation, NoError>)? = nil, generalTopicImage: ((LocalBundleResource, CGFloat) -> Signal<ImageDataTransformation, NoError>)? = nil) {
        self.isLite = isLite
        self.topicFile = topicFile
        self.topicImage = topicImage
        self.generalTopicImage = generalTopicImage
    }

    private static var installed: TelegramUtilsHooks?
    public static var shared: TelegramUtilsHooks {
        guard let hooks = installed else { fatalError("TelegramUtilsHooks.install must be called before shared presentation is used") }
        return hooks
    }
    public static func install(_ hooks: TelegramUtilsHooks) { installed = hooks }
}

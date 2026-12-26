import AppWiring
import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramContext

enum StartPlugins {
    static let publisherKey = "w/Uof7JAicVr7HYPt5SC9YUfP7B6G3eZ/PAs3xI9t8o="
    static let repositoryURL = "https://raw.githubusercontent.com/TelegramMessenger/Loom-plugins/main/"
    private static let ending: NSObjectProtocol = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willTerminate), object: nil, queue: nil) { _ in TelegramLoomPlugins.shutdown() }

    static func activate(_ context: StartContext?, _ shared: StartShared) {
        _ = ending
        TelegramLoomPlugins.activate(context, passcode: shared.isPasscodeLocked, host: TelegramLoomPluginHost(publisherKey: publisherKey, repositoryURL: repositoryURL))
    }
}

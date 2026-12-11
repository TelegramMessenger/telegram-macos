import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public extension AppAction where Input == (PeerId, MessageHistoryAnchorIndex, Int, Atomic<ChatLocationContextHolder?>, ChatLocationInput), Output == Signal<MessageHistoryView, NoError> {
    static var chatExportLoadHistoryPage: Self { .init("chatExport.loadHistoryPage") }
}

public extension AppAction where Input == Message, Output == (String, [MessageTextEntity]) {
    static var chatExportServiceMessageText: Self { .init("chatExport.serviceMessageText") }
}

public extension AppAction where Input == (Message, TelegramMediaFile), Output == Signal<MediaResourceStatus, NoError> {
    static var chatExportFileStatus: Self { .init("chatExport.fileStatus") }
}

public enum ChatExportLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("chat.export", bundle: .module) { context, arguments in
            guard let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            let peerTitle = arguments.native("peerTitle", as: String.self)
                ?? arguments.state["peerTitle"]?.asString
                ?? ""
            return ChatExportLoomLibrary.make(context: context, peerId: peerId, peerTitle: peerTitle)
        }
        LoomScreenRegistry.register("export.account", bundle: .module) { context, _ in
            FullExportLoomLibrary.make(context: context)
        }
    }
}

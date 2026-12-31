import ChatExport
import Foundation
import InputDataUI
import LoomApp
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum ChatExportLoomScreens {
    static var initialState: [String: Value] {
        ["folder": .record(["path": .string(Platform.current.workspace.defaultDownloadDirectory)])]
    }

    static func exportAccount(_ context: any AccountContextProtocol, _ value: Value, chatList: Signal<[EnginePeer]?, NoError>) {
        guard case let .record(result) = value, let options = settings(result), let sections = result["sections"]?.asInt.flatMap(Int32.init(exactly:)),
              let format = result["format"]?.asInt.flatMap(Int32.init(exactly:)).flatMap(ExportFormat.init(rawValue:)) else { return }
        let settings = FullExportSettings(sections: FullExportSections(rawValue: sections), mediaTypes: options.mediaTypes, sizeLimit: options.sizeLimit, path: options.path, format: format, encrypted: options.encrypted, chatList: chatList)
        beginFullExport(context: context, settings: settings)
    }

    static func settings(_ result: LoomRecord) -> ChatExportSettings? {
        guard let media = result["media"]?.asInt.flatMap(Int32.init(exactly:)), let size = result["size"]?.asInt.flatMap(Int32.init(exactly:)),
              let path = result["path"]?.asString, !path.isEmpty else { return nil }
        return ChatExportSettings(
            mediaTypes: ChatExportMediaTypes(rawValue: media),
            sizeLimit: sizeLimitBytes(size), path: path,
            fromTimestamp: result["from"]?.asInt.map { Int32(clamping: $0) },
            untilTimestamp: result["until"]?.asInt.map { Int32(clamping: $0) },
            encrypted: result["encrypted"]?.isTruthy == true
        )
    }
}

public final class ChatExportScreen: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    private let peer: EnginePeer

    public init?(_ arguments: LoomScreenArguments) {
        guard !presentRunningExport(), let context = arguments.context, let peer: EnginePeer = arguments.native("peer") else { return nil }
        (self.context, self.peer) = (context, peer)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state.merge(ChatExportLoomScreens.initialState) { $1 }
    }

    public func finish(_ result: Value) {
        guard case let .record(result) = result, let settings = ChatExportLoomScreens.settings(result) else { return }
        startChatExport(context: context, peerId: peer.id, peerTitle: peer._asPeer().chatTitle(for: context.peerId), settings: settings)
    }
}

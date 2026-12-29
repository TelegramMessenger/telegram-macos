import ChatExport
import Foundation
import InputDataUI
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum ChatExportLoomScreens {
    private static let sectionsById: [String: FullExportSections] = [
        "personal": .personalInfo,
        "contacts": .contacts,
        "stories": .stories,
        "personal_chats": .personalChats,
        "bot_chats": .botChats,
        "private_groups": .privateGroups,
        "private_channels": .privateChannels,
        "public_groups": .publicGroups,
        "public_channels": .publicChannels,
        "sessions": .sessions,
        "other": .otherData,
    ]
    private static let mediaById: [String: ChatExportMediaTypes] = [
        "_id_export_photos": .photos,
        "_id_export_video_files": .videoFiles,
        "_id_export_voice": .voiceMessages,
        "_id_export_video_messages": .videoMessages,
        "_id_export_stickers": .stickers,
        "_id_export_gifs": .gifs,
        "_id_export_files": .files,
    ]

    static var initialState: [String: Value] {
        ["folder": .record(["path": .string(Platform.current.workspace.defaultDownloadDirectory)])]
    }

    static func exportAccount(_ context: any AccountContextProtocol, _ value: Value, chatList: Signal<[EnginePeer]?, NoError>) {
        guard case let .record(result) = value, let options = settings(result), let sections = result["sections"]?.asList,
              let format = result["format"]?.asInt.flatMap(Int32.init(exactly:)).flatMap(ExportFormat.init(rawValue:)) else { return }
        let settings = FullExportSettings(sections: FullExportSections(sections.compactMap { sectionsById[$0.text] }), mediaTypes: options.mediaTypes, sizeLimit: options.sizeLimit, path: options.path, format: format, encrypted: options.encrypted, chatList: chatList)
        beginFullExport(context: context, settings: settings)
    }

    static func settings(_ result: LoomRecord) -> ChatExportSettings? {
        guard let media = result["media"]?.asList, let size = result["size"]?.asInt.flatMap(Int32.init(exactly:)),
              let path = result["path"]?.asString, !path.isEmpty else { return nil }
        return ChatExportSettings(
            mediaTypes: ChatExportMediaTypes(media.compactMap { mediaById[$0.text] }),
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

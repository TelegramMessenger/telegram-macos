import Foundation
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
        guard let path = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path else { return [:] }
        return ["folder": .record(["path": .string(path)])]
    }

    public static func register() {
        LoomScreenRegistry.registerScreen("chat.export", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context, let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            let peerTitle = arguments.native("peerTitle", as: String.self)
                ?? arguments.state["peerTitle"]?.asString
                ?? ""
            return LoomScreenConfiguration(onResult: { value in
                guard case let .record(result) = value, let settings = settings(result) else { return }
                startChatExport(context: context, peerId: peerId, peerTitle: peerTitle, settings: settings)
            })
        }
        LoomScreenRegistry.registerScreen("export.account", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(onResult: { value in
                guard case let .record(result) = value, let options = settings(result),
                      let sections = result["sections"]?.asList,
                      let format = result["format"]?.asInt.flatMap(Int32.init(exactly:)).flatMap(ExportFormat.init(rawValue:)) else { return }
                let settings = FullExportSettings(sections: FullExportSections(sections.compactMap { sectionsById[$0.text] }), mediaTypes: options.mediaTypes, sizeLimit: options.sizeLimit, path: options.path, format: format, encrypted: options.encrypted)
                beginFullExport(context: context, settings: settings)
            })
        }
    }

    private static func settings(_ result: LoomRecord) -> ChatExportSettings? {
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

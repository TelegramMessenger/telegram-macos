import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import TGUIKit
import TelegramContext

enum FullExportLoomLibrary {
    static let sectionIds: [(String, FullExportSections)] = [
        ("personal", .personalInfo),
        ("contacts", .contacts),
        ("stories", .stories),
        ("personal_chats", .personalChats),
        ("bot_chats", .botChats),
        ("private_groups", .privateGroups),
        ("private_channels", .privateChannels),
        ("public_groups", .publicGroups),
        ("public_channels", .publicChannels),
        ("sessions", .sessions),
        ("other", .otherData),
    ]

    static func initialState() -> [String: Value] {
        var state = ChatExportLoomLibrary.initialState()
        state["sections"] = .list(sectionIds.filter { FullExportSections.defaultSections.contains($0.1) }.map { .string($0.0) })
        return state
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        ChatExportLoomLibrary.implementSettings(libraries, context: context)
        libraries.implementAction("fullExport.start") { args, call in
            guard args.count == 6, let sectionList = args[0].asList, let mediaList = args[1].asList,
                  let size = args[2].asInt.flatMap(Int32.init(exactly:)), let path = args[3].asString, !path.isEmpty,
                  let format = args[4].asInt.flatMap(Int32.init(exactly:)).flatMap(ExportFormat.init(rawValue:)) else { return }
            let selectedSections = Set(sectionList.map(\.text))
            var sections: FullExportSections = []
            for (id, section) in sectionIds where selectedSections.contains(id) {
                sections.insert(section)
            }
            let selectedMedia = Set(mediaList.map(\.text))
            let media = mediaTypeDescriptors.filter { selectedMedia.contains($0.identifier) }.map(\.option)
            let settings = FullExportSettings(sections: sections, mediaTypes: ChatExportMediaTypes(media), sizeLimit: sizeLimitBytes(size), path: path, format: format, encrypted: args[5].isTruthy)
            beginFullExport(context: context, settings: settings, closeSettings: {
                call.send("started", [])
            })
        }
        return libraries
    }
}

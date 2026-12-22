import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public struct LaunchSettings: Codable, Equatable {
    public private(set) var navigation: LaunchNavigation? = nil
    public fileprivate(set) var applyText: String?
    public fileprivate(set) var previousText: String?

    public init(applyText: String?, previousText: String?, navigation: LaunchNavigation?) {
        self.applyText = applyText
        self.navigation = navigation
        self.previousText = previousText
    }

    private enum CodingKeys: String, CodingKey {
        case applyText = "at"
        case previousText = "pt"
    }

    public static var defaultSettings: LaunchSettings {
        LaunchSettings(applyText: nil, previousText: nil, navigation: nil)
    }
}

public enum AppUpdateMessage {
    public static let entityType: MessageTextEntityType.CustomEntityType = 2

    public static func text(of message: Message) -> String? {
        guard message.id.peerId == servicePeerId, message.id.namespace == Namespaces.Message.Local, message.media.isEmpty,
              let newline = message.text.firstIndex(of: "\n") else { return nil }
        let entities = message.textEntitiesAttribute?.entities ?? []
        if entities.contains(where: { $0.type == .Custom(type: entityType) }) { return message.text }
        let header = message.text[..<newline]
        guard entities.contains(where: { $0.type == .Bold && $0.range == 0 ..< header.utf16.count }),
              header.range(of: "[0-9]+(\\.[0-9]+)+ \\([0-9]+\\)", options: .regularExpression) != nil else { return nil }
        return message.text
    }
}

public func addAppUpdateText(_ postbox: Postbox, applyText: String?) -> Signal<Never, NoError> {
    postbox.transaction { transaction in
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings) { entry in
            var settings = entry?.get(LaunchSettings.self) ?? .defaultSettings
            settings.applyText = applyText
            return PreferencesEntry(settings)
        }
    } |> ignoreValues
}

func appUpdateHeaderRange(_ text: String) -> Range<Int>? {
    text.firstIndex(of: "\n").map { 0 ..< text[..<$0].utf16.count }
}

public func applyUpdateTextIfNeeded(_ postbox: Postbox) -> Signal<Never, NoError> {
    postbox.transaction { transaction in
        var applyText: String?
        var previousText: String?
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings) { pref in
            guard var settings = pref?.get(LaunchSettings.self) else { return nil }
            applyText = settings.applyText
            previousText = settings.previousText
            settings.applyText = nil
            return PreferencesEntry(settings)
        }
        guard let applyText else { return }
        var attributes: [MessageAttribute] = []
        if let index = applyText.firstIndex(of: "\n"), let range = appUpdateHeaderRange(applyText) {
            attributes.append(TextEntitiesMessageAttribute(entities: [
                MessageTextEntity(range: range, type: .Bold),
                MessageTextEntity(range: range, type: .Custom(type: AppUpdateMessage.entityType)),
            ]))
            if let previousText, let prevIndex = previousText.firstIndex(of: "\n"), applyText[index...] == previousText[prevIndex...] {
                return
            }
        }
        let message = StoreMessage(peerId: servicePeerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970), flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: servicePeerId, text: applyText, attributes: attributes, media: [])
        _ = transaction.addMessages([message], location: .UpperHistoryBlock)
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings) { pref in
            guard var settings = pref?.get(LaunchSettings.self) else { return nil }
            settings.previousText = applyText
            return PreferencesEntry(settings)
        }
    } |> ignoreValues
}

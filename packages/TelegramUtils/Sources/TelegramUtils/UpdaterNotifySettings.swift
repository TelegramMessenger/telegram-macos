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

    public static func storeMessage(text: String, timestamp: Int32 = Int32(Date().timeIntervalSince1970)) -> StoreMessage {
        let attributes: [MessageAttribute] = appUpdateHeaderRange(text).map { range in
            [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range, type: .Bold), MessageTextEntity(range: range, type: .Custom(type: entityType))])]
        } ?? []
        return StoreMessage(peerId: servicePeerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: servicePeerId, text: text, attributes: attributes, media: [])
    }
}

public extension SharedAccountContextProtocol {
    var activeAccountPostboxes: Signal<[Postbox], NoError> { activeAccounts |> map { $0.accounts.map(\.1.postbox) } }
}

public func addAppUpdateText(_ postbox: Postbox, applyText: String?) -> Signal<Never, NoError> {
    postbox.updateSetting(ApplicationSpecificPreferencesKeys.launchSettings, default: .defaultSettings) { (current: LaunchSettings) in
        LaunchSettings(applyText: applyText, previousText: current.previousText, navigation: current.navigation)
    } |> ignoreValues
}

public func installAppUpdate(version: String, notes: String, withNotes: Bool = true, accounts: Signal<[Postbox], NoError>, timeout: Double = 2.0, install: @escaping () -> Void) {
    guard withNotes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return install() }
    let text = L.appUpdate.updatedTo(version.lowercased()) + "\n\n" + notes
    let save = accounts |> take(1) |> mapToSignal { postboxes -> Signal<Never, NoError> in
        combineLatest(postboxes.map { addAppUpdateText($0, applyText: text) }) |> ignoreValues
    }
    _ = (save |> SwiftSignalKit.timeout(timeout, queue: .mainQueue(), alternate: .complete()) |> deliverOnMainQueue).start(completed: install)
}

func appUpdateHeaderRange(_ text: String) -> Range<Int>? {
    text.firstIndex(of: "\n").map { 0 ..< text[..<$0].utf16.count }
}

public func applyUpdateTextIfNeeded(_ postbox: Postbox) -> Signal<Never, NoError> {
    postbox.transaction { transaction in
        guard var settings = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings)?.get(LaunchSettings.self),
              let applyText = settings.applyText else { return }
        settings.applyText = nil
        defer { transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings, value: PreferencesEntry(settings)) }
        if let index = applyText.firstIndex(of: "\n"), let previous = settings.previousText, let prevIndex = previous.firstIndex(of: "\n"), applyText[index...] == previous[prevIndex...] { return }
        _ = transaction.addMessages([AppUpdateMessage.storeMessage(text: applyText)], location: .UpperHistoryBlock)
        settings.previousText = applyText
    } |> ignoreValues
}

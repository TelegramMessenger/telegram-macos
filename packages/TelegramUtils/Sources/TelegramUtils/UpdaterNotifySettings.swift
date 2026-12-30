import Foundation
import InAppSettings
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

    public static func text(of message: EngineRawMessage) -> String? {
        guard message.id.peerId == servicePeerId, message.id.namespace == Namespaces.Message.Local, message.media.isEmpty,
              let newline = message.text.firstIndex(of: "\n") else { return nil }
        let entities = message.textEntitiesAttribute?.entities ?? []
        if entities.contains(where: { $0.type == .Custom(type: entityType) }) { return message.text }
        let header = message.text[..<newline]
        guard entities.contains(where: { $0.type == .Bold && $0.range == 0 ..< header.utf16.count }),
              header.range(of: "[0-9]+(\\.[0-9]+)+ \\([0-9]+\\)", options: .regularExpression) != nil else { return nil }
        return message.text
    }

    public static func localMessage(text: String, timestamp: Int32 = Int32(Date().timeIntervalSince1970)) -> EngineLocalMessage {
        let attributes: [EngineMessage.Attribute] = appUpdateHeaderRange(text).map { range in
            [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range, type: .Bold), MessageTextEntity(range: range, type: .Custom(type: entityType))])]
        } ?? []
        return EngineLocalMessage(peerId: servicePeerId, timestamp: timestamp, authorId: servicePeerId, flags: [.Incoming], text: text, attributes: attributes)
    }
}

public extension SharedAccountContextProtocol {
    var activeAccountEngines: Signal<[TelegramEngine], NoError> { activeAccounts |> map { $0.accounts.map { TelegramEngine(account: $0.1) } } }
}

public func addAppUpdateText(_ engine: TelegramEngine, applyText: String?) -> Signal<Never, NoError> {
    engine.updateSetting(ApplicationSpecificPreferencesKeys.launchSettings, default: .defaultSettings) { (current: LaunchSettings) in
        LaunchSettings(applyText: applyText, previousText: current.previousText, navigation: current.navigation)
    } |> ignoreValues
}

public func installAppUpdate(version: String, notes: String, withNotes: Bool = true, accounts: Signal<[TelegramEngine], NoError>, timeout: Double = 2.0, install: @escaping () -> Void) {
    guard withNotes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return install() }
    let text = L.appUpdate.updatedTo(version.lowercased()) + "\n\n" + notes
    let save = accounts |> take(1) |> mapToSignal { engines -> Signal<Never, NoError> in
        combineLatest(engines.map { addAppUpdateText($0, applyText: text) }) |> ignoreValues
    }
    _ = (save |> SwiftSignalKit.timeout(timeout, queue: .mainQueue(), alternate: .complete()) |> deliverOnMainQueue).start(completed: install)
}

func appUpdateHeaderRange(_ text: String) -> Range<Int>? {
    text.firstIndex(of: "\n").map { 0 ..< text[..<$0].utf16.count }
}

public func applyUpdateTextIfNeeded(_ engine: TelegramEngine) -> Signal<Never, NoError> {
    engine.messages.insertLocalMessages(updatingPreference: ApplicationSpecificPreferencesKeys.launchSettings) { entry in
        guard var settings = entry?.get(LaunchSettings.self), let applyText = settings.applyText else { return nil }
        settings.applyText = nil
        if let index = applyText.firstIndex(of: "\n"), let previous = settings.previousText, let prevIndex = previous.firstIndex(of: "\n"), applyText[index...] == previous[prevIndex...] {
            return ([], EnginePreferencesEntry(settings))
        }
        settings.previousText = applyText
        return ([AppUpdateMessage.localMessage(text: applyText)], EnginePreferencesEntry(settings))
    }
}

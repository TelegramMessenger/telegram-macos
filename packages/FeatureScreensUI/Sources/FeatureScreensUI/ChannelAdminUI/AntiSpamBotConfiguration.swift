import TelegramCore

public struct AntiSpamBotConfiguration {
    public static let defaultValue = AntiSpamBotConfiguration(antiSpamBotId: nil)
    public let antiSpamBotId: EnginePeer.Id?

    public static func with(appConfiguration: AppConfiguration) -> AntiSpamBotConfiguration {
        guard let data = appConfiguration.data, let string = data["telegram_antispam_user_id"] as? String, let value = Int64(string) else { return .defaultValue }
        return AntiSpamBotConfiguration(antiSpamBotId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(value)))
    }
}

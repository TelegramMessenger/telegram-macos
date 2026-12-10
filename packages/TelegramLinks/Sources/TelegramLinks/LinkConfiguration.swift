import TelegramCore

public func linkAuthenticationDomains(in configuration: AppConfiguration) -> [String] {
    guard let data = configuration.data,
          data["autologin_token"] as? String != nil,
          data["autologin_domains"] as? [String] != nil else {
        return []
    }
    return data["url_auth_domains"] as? [String] ?? []
}

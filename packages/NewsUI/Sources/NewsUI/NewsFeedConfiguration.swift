import TelegramCore

private func isDevAccount(appConfiguration: AppConfiguration) -> Bool {
    guard let data = appConfiguration.data, let isDev = data["dev"] as? Double else {
        return false
    }
    return isDev == 1.0
}

private func newsFeedSwitch(appConfiguration: AppConfiguration) -> Bool? {
    guard let data = appConfiguration.data, let value = data["news_feed_enabled"] else {
        return nil
    }
    if let value = value as? Bool {
        return value
    }
    if let value = value as? Double {
        return value != 0
    }
    return nil
}

func isNewsFeedServerAvailable(appConfiguration: AppConfiguration, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    return apiIsAvailable && isDevAccount(appConfiguration: appConfiguration) && newsFeedSwitch(appConfiguration: appConfiguration) != false
}

public func isNewsFeedEnabled(appConfiguration: AppConfiguration, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    return apiIsAvailable && (isDevAccount(appConfiguration: appConfiguration) || newsFeedSwitch(appConfiguration: appConfiguration) == true)
}
